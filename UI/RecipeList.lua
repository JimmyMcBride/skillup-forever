---@type string, SkillUpNamespace
local _, ns = ...

if ns.broken then
	return
end
local L = ns.L
---@type SkillUpRecipeList
local recipeList
---@type Button
local options
---@type Frame
local rankBar

---@type fun(row: SkillUpRecipeRow, data?: SkillUpRecipeNodeData)
local bindPreview

---@param recipeID integer
---@return integer
local function CraftableCount(recipeID)
	return ns.Readable(C_TradeSkillUI.GetCraftableCount(recipeID)) or 0
end

-- The native count starts where the label ends. Fit both before offering the remaining space to our text.
---@param row SkillUpRecipeRow
---@param text FontString
---@param detail SkillUpDescription?
local function FitLabel(row, text, detail)
	local locked = row.LockedIcon:IsShown()
	---@type Region
	local anchor = row
	local inset, right = 4, row:GetRight()
	if locked then
		anchor, inset, right = row.LockedIcon, 2, row.LockedIcon:GetLeft()
	end
	local left = row.Label:GetLeft()
	if not (left and right) then
		text:Hide()
		return
	end
	local count = row.Count:IsShown() and row.Count:GetStringWidth() or 0
	local available = right - inset - left - count
	local nameWidth = math.max(1, math.min(row.Label:GetUnboundedStringWidth(), available))
	if row.Label:GetWidth() ~= nameWidth then
		row.Label:SetWidth(nameWidth)
	end
	local remaining = available - nameWidth - 4
	if not detail or remaining <= 0 then
		text:Hide()
		return
	end
	text:SetText(ns.FormatRow(detail))
	-- Measure the natural text every time, including when the row is recycled (#979).
	local width = text:GetUnboundedStringWidth()
	if width > remaining and detail.chance then
		text:SetText(ns.FormatRow(detail, true))
		width = text:GetUnboundedStringWidth()
	end
	if width > remaining then
		text:Hide()
		return
	end
	text:ClearAllPoints()
	text:SetPoint("RIGHT", anchor, locked and "LEFT" or "RIGHT", -inset, 0)
	text:SetTextColor(ns.RowColor(detail):GetRGB())
	text:Show()
end

-- Our row text, keyed by the client's row rather than stored on it: a field an addon writes into a Blizzard
-- frame is a taint risk on that frame's own click path (#350), and the recipe row is the frame the player
-- clicks. A weak key lets a released row be collected.
---@type table<SkillUpRecipeRow, FontString>
local rowTexts = setmetatable({}, { __mode = "k" })
local tooltipWired = setmetatable({}, { __mode = "k" })

---@param row SkillUpRecipeRow
---@param elementData SkillUpTreeNode
local function DecorateRow(row, elementData)
	local data = elementData and elementData:GetData()
	bindPreview(row, data)
	if not data then
		return
	end
	local info = data.recipeInfo
	if not info then
		return
	end
	if not tooltipWired[row] then
		row:HookScript("OnLeave", ns.HideOwnedTooltip)
		row:HookScript("OnHide", ns.HideOwnedTooltip)
		tooltipWired[row] = true
	end

	local recipeInfo = Professions.GetHighestLearnedRecipe(info) or info

	-- The client's own count says how many the bags can make; give it the parentheses the list reads better
	-- with, and keep it whether or not our row text is on.
	local count = CraftableCount(recipeInfo.recipeID)
	if count > 0 then
		row.Count:SetFormattedText(" (%d) ", count)
		row.Count:Show()
	else
		row.Count:Hide()
	end

	local text = rowTexts[row]
	if not text then
		text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight_NoShadow")
		text:SetJustifyH("RIGHT")
		rowTexts[row] = text
	end
	FitLabel(row, text, ns.db.showRowText and ns.Describe(recipeInfo, ns.SkillContext()) or nil)
end

-- Redraws the rows on screen from what they hold. A settings, price or profession change used to rebuild
-- the list through the crafting page's Init, which wrote Blizzard's recipe selection and schematic from
-- addon code: the craft path reads that state, so a potion or conversion could be refused until /reload
-- (#350). Nothing here changes the client's selection.
local function Redecorate()
	if not (recipeList and recipeList.ScrollBox and recipeList.ScrollBox.ForEachFrame) then
		return
	end
	recipeList.ScrollBox:ForEachFrame(function(row, elementData)
		if elementData and elementData.GetData then
			DecorateRow(row, elementData)
		end
	end)
end

---@type table<string, SkillUpSortKey>
local SORT_KEYS = {
	skill = function(recipeInfo, ctx)
		local t = ns.RangeThresholds(ctx, recipeInfo.recipeID)
		return t and t[1] or math.huge
	end,
	-- Trainers teach recipes in the order of the skill they need, so the highest range start is the one
	-- learned most recently (#486). The start is where a recipe can first be learned, not the client's
	-- placeholder first threshold (#519).
	newest = function(recipeInfo, ctx)
		local t = ns.RangeThresholds(ctx, recipeInfo.recipeID)
		return t and -t[1] or math.huge
	end,
	chance = function(recipeInfo, ctx)
		local chance = ns.Describe(recipeInfo, ctx).chance
		return chance and -chance or math.huge
	end,
	profit = function(recipeInfo)
		return ns.NetCost(recipeInfo.recipeID) or math.huge
	end,
	cost = function(recipeInfo, ctx)
		return ns.Describe(recipeInfo, ctx).perSkillUp or math.huge
	end,
}

-- The buff filter's default order: highest required level first.
---@param recipeInfo TradeSkillRecipeInfo
---@return number
local function BuffLevelKey(recipeInfo)
	return -(ns.BuffLevel(recipeInfo.recipeID) or 0)
end

-- The sorted, buff-filtered or extended list is SkillUp's own frame over the client's recipe rows. It never
-- writes the client's list: replacing its data provider made Professions refresh its item context from addon
-- code, and the bank and bag item buttons then read that tainted state and were blocked (#1061, #1062). The
-- client's list stays underneath, still the one a recipe is selected in.
---@type Frame?
local overlay
---@type SkillUpList
local overlayList
-- The client's data provider the overlay last read, and whether something it draws has changed since.
---@type SkillUpTreeProvider?
local readProvider
local dirty = true
-- Whether the last build succeeded: a failed one leaves the client's own list uncovered until a change builds again.
local built = false
-- The recipe name ns.ShowRecipe typed into the client's search box, and the recipe it is finding. The client
-- keeps its old selection when a search hides it, so the player selects the one row the search leaves: the
-- overlay steps aside until they have, and keeps the list it drew before the search narrowed the client's.
---@type string?
local findName
---@type integer?
local findRecipe
-- What the search box held before, put back once the found row is selected.
---@type string?
local priorSearch
local shownRecipe
---@type integer?
local nativeTarget
---@type string?
local nativeSearch
---@type Texture?
local nativeHighlight
---@type SkillUpRecipeRow?
local highlightedRow
-- The client's rows are still under the pointer when the overlay steps aside, and its order is not the sorted
-- list's: the player's reflex second click would select whatever row happens to be there (#1120). These three
-- addon frames cover the header and every row but the requested one, so only it can be clicked.
---@type Frame?
local shieldAbove
---@type Frame?
local shieldBelow
---@type Frame?
local shieldHeader
-- The row the shields are anchored around; false until they are anchored at all, so a first offscreen reveal anchors.
---@type SkillUpRecipeRow|false?
local shieldRow = false
-- The cue that explains the two clicks, in the list's header band above the rows.
---@type FontString?
local nativeCue
---@type string?
local cueText
-- The client's own node for the requested recipe and the data provider it was found in: a collapsed category hides
-- its row, and only that category's header can be uncovered for the player to open.
local targetNode
local targetProvider
local warned = false
---@type table<integer, true>
local pendingLevels = {}

local function ClearNativeTarget()
	nativeTarget, nativeSearch, highlightedRow, shieldRow, targetNode, targetProvider = nil, nil, nil, false, nil, nil
	if nativeHighlight then
		nativeHighlight:Hide()
	end
	if shieldAbove and shieldBelow and shieldHeader then
		shieldAbove:Hide()
		shieldBelow:Hide()
		shieldHeader:Hide()
	end
	if nativeCue then
		nativeCue:Hide()
	end
end

-- Sorted rows can cover an unrelated native row, and the requested row may be offscreen. Reveal the
-- native list and mark the requested row when it is drawn. The player's next click does the selection.
---@param recipeID integer
local function RevealNativeRecipe(recipeID)
	ns.CloseRecipePreview()
	local shown = ns.ShownRecipeID()
	if shown ~= shownRecipe then
		shownRecipe, dirty = shown, true
	end
	if recipeID ~= shownRecipe then
		nativeTarget, nativeSearch = recipeID, recipeList.SearchBox:GetText()
	end
end

-- A plain addon frame over the client's rows, never a Blizzard frame: dimming is the whole of what a shield does,
-- and the only click it takes is the one that gives up the reveal.
---@return Frame
local function CreateShield()
	local frame = CreateFrame("Frame", nil, recipeList)
	-- Above every row, below the highlight that marks the one row left uncovered.
	frame:SetFrameLevel(recipeList.ScrollBox:GetFrameLevel() + 7)
	frame:EnableMouse(true)
	-- The wheel stays with the client's list underneath, so an offscreen row can still be scrolled to.
	frame:EnableMouseWheel(false)
	frame:SetScript("OnMouseDown", ClearNativeTarget)
	local dim = frame:CreateTexture(nil, "BACKGROUND")
	dim:SetAllPoints(frame)
	dim:SetColorTexture(0, 0, 0, 0.55)
	return frame
end

-- Leaves the marked row's band uncovered, or the whole viewport while that row is offscreen. The header shield is
-- the full width above the ScrollBox and carries the cue, so it never covers a row or the ScrollBar. The above and
-- below shields are anchored to the row, so they follow it as the list scrolls; re-anchor only when the row changes.
---@param row SkillUpRecipeRow?
---@param text string what the cue asks for
local function ShieldNativeTarget(row, text)
	if not shieldAbove then
		shieldAbove, shieldBelow, shieldHeader = CreateShield(), CreateShield(), CreateShield()
		shieldHeader:SetPoint("TOPLEFT", recipeList, "TOPLEFT", 0, 0)
		shieldHeader:SetPoint("TOPRIGHT", recipeList, "TOPRIGHT", 0, 0)
		shieldHeader:SetPoint("BOTTOM", recipeList.ScrollBox, "TOP", 0, 0)
		-- Darker than the row dims, so the search box and filter button underneath do not show through the cue.
		local headerDim = shieldHeader:CreateTexture(nil, "BACKGROUND")
		headerDim:SetAllPoints(shieldHeader)
		headerDim:SetColorTexture(0, 0, 0, 0.85)
		nativeCue = shieldHeader:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		nativeCue:SetJustifyH("CENTER")
		nativeCue:SetWordWrap(true)
		nativeCue:SetPoint("LEFT", shieldHeader, "LEFT", 8, 0)
		nativeCue:SetPoint("RIGHT", shieldHeader, "RIGHT", -8, 0)
		nativeCue:SetPoint("TOP", shieldHeader, "TOP", 0, 0)
		nativeCue:SetPoint("BOTTOM", shieldHeader, "BOTTOM", 0, 0)
	end
	local below = shieldBelow --[[@as Frame]]
	local header = shieldHeader --[[@as Frame]]
	local scrollBox = recipeList.ScrollBox
	local rowChanged = shieldRow ~= row
	if rowChanged then
		shieldRow = row
		shieldAbove:ClearAllPoints()
		below:ClearAllPoints()
		if row then
			shieldAbove:SetPoint("TOPLEFT", scrollBox, "TOPLEFT", 0, 0)
			shieldAbove:SetPoint("TOPRIGHT", scrollBox, "TOPRIGHT", 0, 0)
			shieldAbove:SetPoint("BOTTOM", row, "TOP", 0, 0)
			below:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMLEFT", 0, 0)
			below:SetPoint("BOTTOMRIGHT", scrollBox, "BOTTOMRIGHT", 0, 0)
			below:SetPoint("TOP", row, "BOTTOM", 0, 0)
		else
			shieldAbove:SetAllPoints(scrollBox)
		end
	end
	local cue = nativeCue --[[@as FontString]]
	if text ~= cueText then
		cueText = text
		cue:SetText(text)
	end
	cue:Show()
	shieldAbove:Show()
	header:Show()
	below:SetShown(row ~= nil)
end

-- A row clipped by the ScrollBox's top or bottom edge cannot be marked whole: its band would run into the header or
-- past the viewport. Treat it as offscreen until the list draws it whole. A row flush with an edge comes out of a
-- different anchor chain than the ScrollBox, so its edge can miss by float error: under a pixel is still inside.
---@param row SkillUpRecipeRow
---@param scrollBox Frame
---@return boolean
local function FullyInside(row, scrollBox)
	local top, bottom = row:GetTop(), row:GetBottom()
	local boxTop, boxBottom = scrollBox:GetTop(), scrollBox:GetBottom()
	return top ~= nil and boxTop ~= nil and top <= boxTop + 0.5 and bottom >= boxBottom - 0.5
end

-- The requested recipe's own node under its category, not the Favorites copy.
---@param node SkillUpTreeNode
---@return SkillUpTreeNode?
local function FindRecipeNode(node)
	for _, child in ipairs(node:GetNodes()) do
		local info = child:GetData().recipeInfo
		if info then
			if info.recipeID == nativeTarget and not info.favoritesInstance then
				return child
			end
		else
			local found = FindRecipeNode(child)
			if found then
				return found
			end
		end
	end
end

-- The outermost collapsed category holding the requested recipe: its header is the row the client draws, and
-- the player's own click on it opens the category. Collapse state is read, never written.
---@return SkillUpTreeNode?
local function CollapsedHeader()
	local provider = recipeList.ScrollBox:GetDataProvider()
	if provider ~= targetProvider then
		targetProvider = provider
		targetNode = provider and provider.GetRootNode and FindRecipeNode(provider:GetRootNode()) or nil
	end
	local header
	local node = targetNode and targetNode:GetParent()
	while node do
		if node:IsCollapsed() then
			header = node
		end
		node = node:GetParent()
	end
	return header
end

local function HighlightNativeTarget()
	if not nativeHighlight then
		local scrollBox = recipeList.ScrollBox
		local frame = CreateFrame("Frame", nil, recipeList)
		frame:SetAllPoints(scrollBox)
		frame:SetFrameLevel(scrollBox:GetFrameLevel() + 8)
		frame:EnableMouse(false)
		frame:SetClipsChildren(true)
		nativeHighlight = frame:CreateTexture(nil, "OVERLAY")
		nativeHighlight:SetColorTexture(1, 0.82, 0, 0.25)
	end
	local target = nativeHighlight
	local scrollBox = recipeList.ScrollBox
	local header = CollapsedHeader()
	local row, rowIsHeader
	-- A favourite is drawn twice; either whole copy will do.
	scrollBox:ForEachFrame(function(frame, elementData)
		local info = elementData:GetData().recipeInfo
		local isHeader = header ~= nil and elementData == header
		if
			((info and info.recipeID == nativeTarget) or isHeader)
			and frame:IsVisible()
			and FullyInside(frame, scrollBox)
		then
			row, rowIsHeader = frame, isHeader
		end
	end)
	if row and row ~= highlightedRow then
		target:SetAllPoints(row)
	end
	highlightedRow = row
	target:SetShown(row ~= nil)
	local text
	if rowIsHeader then
		text = L["Open the highlighted category, then click the recipe."]
	elseif row then
		text = L["Click the highlighted recipe to select it."]
	else
		text = L["Scroll to the highlighted recipe, then click it."]
	end
	ShieldNativeTarget(row, text)
end

-- A linked or guild window lists someone else's recipes. Gamepad navigation focuses every visible button, the
-- client's rows under the overlay included, and keeping them out would write the client's frames (#1083).
---@return boolean
local function OwnList()
	return not (C_TradeSkillUI.IsTradeSkillLinked() or C_TradeSkillUI.IsTradeSkillGuild() or ns.GamepadUI())
end

-- The client's data provider the buff filter last answered for, and that answer: Sync asks every frame, and
-- GetBaseProfessionInfo allocates a table, so the provider (new on each profession switch) is the cache key.
---@type SkillUpTreeProvider?
local buffProvider
local buffApplies = false

-- Whether the buff filter narrows the open list. Only a profession with buff recipes is narrowed: one with
-- none keeps its full list, and with no other list option on the client's own list stays uncovered (#1118).
---@return boolean
local function BuffFilter()
	local db = ns.db
	if not db.buffsOnly then
		return false
	end
	local provider = recipeList.ScrollBox:GetDataProvider()
	if provider == buffProvider then
		return buffApplies
	end
	local base = C_TradeSkillUI.GetBaseProfessionInfo()
	buffProvider = provider
	buffApplies = base ~= nil
		and ns.BuffProfessionLines()[ns.ProfessionSkillLine(base.professionName, base.professionID)] == true
	return buffApplies
end

---@return boolean
local function OverlayWanted()
	local db = ns.db
	return (db.sortMode ~= "blizzard" or BuffFilter() or db.showUnlearned) and OwnList()
end

-- The client's recipe search is a case-insensitive name filter it applies to its own rows. A bundled recipe the
-- client does not list never reaches that filter, so it passes the same test here.
---@param name string
---@param search string?
---@return boolean
local function MatchesSearch(name, search)
	if not search or search == "" then
		return true
	end
	return strfind(strlower(name), strlower(search), 1, true) ~= nil
end

-- Read the output, not the scroll that teaches the recipe. An active level range needs a known output level:
-- an uncached item cannot match yet, and ITEM_DATA_LOAD_RESULT redraws the list when the client has it.
---@param recipeID integer
---@param minimum number
---@param maximum number
---@return boolean
local function MatchesItemLevel(recipeID, minimum, maximum)
	if minimum == 0 and maximum == 0 then
		return true
	end
	local recipe = ns.RecipeData[recipeID]
	local output = recipe and recipe.output
	local level
	if output then
		local _, _, _, itemLevel = C_Item.GetItemInfo(output.itemID)
		level = itemLevel
		if not level then
			pendingLevels[output.itemID] = true
			ns.RequestItemData(output.itemID)
		end
	end
	return level ~= nil and level >= minimum and level <= maximum
end

---@param entry SkillUpUnlearnedRecipe
---@param ctx SkillUpContext
---@return boolean
local function CanGainSkill(entry, ctx)
	if ctx.capped then
		return false
	end
	local thresholds = ns.RangeThresholds(ctx, entry.recipeID, entry.thresholds)
	local chance = ns.Model.Chance(thresholds, ctx.skill)
	return chance ~= nil and chance > 0
end

-- The row data for one recipe the bundle knows this character has not learned.
---@param entry SkillUpUnlearnedRecipe
---@return TradeSkillRecipeInfo
local function UnlearnedInfo(entry)
	-- The overlay and tooltip read only these fields; the client's full record needs data this recipe has
	-- never loaded.
	---@diagnostic disable-next-line: missing-fields
	return {
		recipeID = entry.recipeID,
		name = entry.name,
		learned = false,
		canSkillUp = false,
		skillUpUnlearned = entry,
	} --[[@as TradeSkillRecipeInfo]]
end

-- The bundled recipes missing from the client's list that pass the client's own filters.
---@param seen table<integer, boolean>
---@param ctx SkillUpContext
---@param search string?
---@return TradeSkillRecipeInfo[]
local function UnlearnedMissing(seen, ctx, search)
	local missing = {}
	local getOnlySkillUps = C_TradeSkillUI.GetOnlyShowSkillUpRecipes
	local onlySkillUps = getOnlySkillUps and ns.Readable(getOnlySkillUps())
	local minimum, maximum = 0, 0
	if C_TradeSkillUI.GetRecipeItemLevelFilter then
		local low, high = C_TradeSkillUI.GetRecipeItemLevelFilter()
		minimum, maximum = low or 0, high or 0
	end
	for _, entry in ipairs(ns.UnlearnedRecipes(ctx)) do
		if
			not seen[entry.recipeID]
			and MatchesSearch(entry.name, search)
			and (not onlySkillUps or CanGainSkill(entry, ctx))
			and MatchesItemLevel(entry.recipeID, minimum, maximum)
		then
			seen[entry.recipeID] = true
			missing[#missing + 1] = UnlearnedInfo(entry)
		end
	end
	return missing
end

---@param list TradeSkillRecipeInfo[]
---@param key SkillUpSortKey
---@param ctx SkillUpContext?
local function SortRecipes(list, key, ctx)
	local keys = {}
	for _, info in ipairs(list) do
		keys[info] = key(info, ctx)
	end
	table.sort(list, function(a, b)
		if keys[a] ~= keys[b] then
			return keys[a] < keys[b]
		end
		local order = strcmputf8i(a.name, b.name)
		return order < 0 or (order == 0 and a.recipeID < b.recipeID)
	end)
end

---@param recipeInfo TradeSkillRecipeInfo
---@return fileID|string
local function RecipeIcon(recipeInfo)
	if recipeInfo.icon then
		return recipeInfo.icon
	end
	local recipe = ns.RecipeData[recipeInfo.recipeID]
	local output = recipe and recipe.output
	return output and C_Item.GetItemIconByID(output.itemID) or 134400
end

---@param recipeInfo TradeSkillRecipeInfo
---@param ctx SkillUpContext?
---@param selected integer?
---@return SkillUpListEntry
local function Entry(recipeInfo, ctx, selected)
	local info = recipeInfo.learned and Professions.GetHighestLearnedRecipe(recipeInfo) or recipeInfo
	local unlearned = recipeInfo.skillUpUnlearned
		or (not recipeInfo.learned and ctx and ns.LearnSource(ctx, recipeInfo.recipeID))
	---@type SkillUpListEntry
	local entry = {
		text = recipeInfo.name,
		icon = RecipeIcon(recipeInfo),
		current = recipeInfo.recipeID == selected,
		enter = function(line)
			ns.ShowRecipeTooltip(ns, line --[[@as SkillUpRecipeRow]], { recipeInfo = recipeInfo })
		end,
		click = function()
			if IsModifiedClick() then
				ns.HandleRecipeShortcut(recipeInfo)
			elseif recipeInfo.learned then
				RevealNativeRecipe(recipeInfo.recipeID)
			else
				ns.ShowRecipe(recipeInfo.recipeID, true)
			end
		end,
	}
	if not recipeInfo.learned then
		entry.color = GRAY_FONT_COLOR
		if unlearned then
			entry.detail = ns.LearnSourceText(unlearned)
		end
		return entry
	end
	-- The client's own right-click on a learned row: favourite or unfavourite it.
	entry.menu = function(_, root)
		local favorite = C_TradeSkillUI.IsRecipeFavorite(recipeInfo.recipeID)
		root:CreateButton(favorite and BATTLE_PET_UNFAVORITE or BATTLE_PET_FAVORITE, function()
			C_TradeSkillUI.SetRecipeFavorite(recipeInfo.recipeID, not favorite)
		end)
	end
	local count = CraftableCount(info.recipeID)
	if count > 0 then
		entry.text = string.format("%s (%d)", recipeInfo.name, count)
	end
	local d = ns.Describe(info, ctx)
	entry.color = ns.COLORS[d.color] or HIGHLIGHT_FONT_COLOR
	if ns.db.showRowText then
		entry.detail = ns.FormatRow(d)
		entry.detailColor = ns.RowColor(d)
		entry.detailBelow = true
	end
	return entry
end

-- The client's recipes in its own order, by category, then learned and unlearned apart. A favourite is listed
-- once, in its own category.
---@param node SkillUpTreeNode
---@param out { heading?: string, info?: TradeSkillRecipeInfo }[]
---@param seen table<integer, boolean>
local function Collect(node, out, seen)
	for _, child in ipairs(node:GetNodes()) do
		local data = child:GetData()
		local info = data.recipeInfo
		if info then
			if not info.favoritesInstance and not seen[info.recipeID] then
				seen[info.recipeID] = true
				out[#out + 1] = { info = info }
			end
		else
			if data.categoryInfo and data.categoryInfo.name then
				out[#out + 1] = { heading = data.categoryInfo.name }
			end
			Collect(child, out, seen)
		end
	end
end

-- Fills the overlay from the client's own rows, so every filter the client applies (search, learned,
-- unlearned, makeable, skill-up, categories) applies here too.
---@param provider SkillUpTreeProvider
---@param search string?
local function Build(provider, search)
	pendingLevels = {}
	local ctx = ns.SkillContext()
	local selected = shownRecipe
	local level = UnitLevel("player") or 0
	local buffs = BuffFilter()
	local items, seen = {}, {}
	Collect(provider:GetRootNode(), items, seen)
	local learned, unlearned = {}, {}
	for _, item in ipairs(items) do
		local info = item.info
		if info and (not buffs or ns.UsableBuff(info.recipeID, level)) then
			local list = info.learned and learned or unlearned
			list[#list + 1] = info
		end
	end
	if ns.db.showUnlearned and ctx then
		for _, info in ipairs(UnlearnedMissing(seen, ctx, search)) do
			if not buffs or ns.UsableBuff(info.recipeID, level) then
				unlearned[#unlearned + 1] = info
			end
		end
	end
	local key = SORT_KEYS[ns.db.sortMode] or (buffs and BuffLevelKey or nil)
	local unlearnedKey = SORT_KEYS[ns.db.unlearnedSortMode] or SORT_KEYS.skill
	overlayList:Begin()
	if key then
		SortRecipes(learned, key, ctx)
		for _, info in ipairs(learned) do
			overlayList:Line(Entry(info, ctx, selected))
		end
	else
		-- Default order: the client's categories as it draws them, each heading once it holds a recipe.
		local heading
		for _, item in ipairs(items) do
			if item.heading then
				heading = item.heading
			elseif item.info.learned and (not buffs or ns.UsableBuff(item.info.recipeID, level)) then
				if heading then
					overlayList:Heading(heading)
					heading = nil
				end
				overlayList:Line(Entry(item.info, ctx, selected))
			end
		end
	end
	if #unlearned > 0 then
		SortRecipes(unlearned, unlearnedKey, ctx)
		overlayList:Heading(PROFESSIONS_CATEGORY_UNLEARNED)
		for _, info in ipairs(unlearned) do
			overlayList:Line(Entry(info, ctx, selected))
		end
	end
	overlayList:Finish()
end

-- Over the client's rows and scroll bar, under its search box and filter. Its background is the client's own list
-- art at the list's full size, clipped to the overlay, so it lines up with what it covers. Built the first time it
-- is wanted.
---@return Frame
local function CreateOverlay()
	local frame = CreateFrame("Frame", nil, recipeList)
	frame:SetPoint("TOPLEFT", recipeList.ScrollBox, "TOPLEFT", -4, 0)
	frame:SetPoint("BOTTOMRIGHT", recipeList, "BOTTOMRIGHT", -6, 4)
	-- Over the client's scroll box, its scroll target, rows and their children, each a level above the last.
	frame:SetFrameLevel(recipeList:GetFrameLevel() + 10)
	frame:SetClipsChildren(true)
	frame:EnableMouse(true)
	local background = frame:CreateTexture(nil, "BACKGROUND")
	background:SetAtlas("Professions-background-summarylist") -- art-ok: the list's own art at the list's own size
	background:SetAllPoints(recipeList)
	overlayList = ns.CreateList(frame)
	return frame
end

---@param err unknown
local function ReportBuildFailure(err)
	if ns.db.sortMode ~= "blizzard" then
		ns.SetOption("sortMode", "blizzard")
		ns.Print(string.format(L["sorting failed and has been turned off: %s"], tostring(err)))
	elseif not warned then
		warned = true
		ns.Print(string.format(L["listing unlearned recipes failed: %s"], tostring(err)))
	end
end

-- The recipe list options, each written through its setting so the options panel shows the same values.
---@param _ Region
---@param root ForeverMenuDescription
local function OptionsMenu(_, root)
	root:CreateTitle(ns.TITLE)
	if nativeTarget then
		local info = C_TradeSkillUI.GetRecipeInfo(nativeTarget)
		if info then
			root:CreateTitle(string.format(L["Select %s in the recipe list first."], info.name))
		end
		root:CreateButton(L["Go back"], ClearNativeTarget)
	end
	for _, toggle in ipairs({
		{ "showUnlearned", L["List unlearned recipes"] },
		{ "buffsOnly", L["Only buffs for your level"] },
	}) do
		local key = toggle[1]
		root:CreateCheckbox(toggle[2], function()
			return ns.db[key] == true
		end, function()
			ns.SetOption(key, not ns.db[key])
		end)
	end
	for _, choice in ipairs({
		{ "sortMode", L["Sort recipes"], ns.SORT_OPTIONS },
		{ "unlearnedSortMode", L["Unlearned recipe order"], ns.UNLEARNED_SORT_OPTIONS },
	}) do
		local key = choice[1]
		local submenu = root:CreateButton(choice[2])
		for _, option in ipairs(choice[3]) do -- menu-scroll-ok: at most six fixed orders
			submenu:CreateRadio(option[2], function(value)
				return ns.db[key] == value
			end, function(value)
				ns.SetOption(key, value)
			end, option[1])
		end
	end
	root:CreateDivider()
	root:CreateButton(L["All SkillUp settings"], ns.OpenSettings)
end

-- A square button left of the skill bar, built as the client's link button on its right is: the same tertiary art
-- and size, with the addon's icon.
---@return Button
local function CreateOptionsButton()
	local button = CreateFrame("Button", nil, recipeList)
	button:SetSize(23, 23)
	button:SetPoint("RIGHT", rankBar, "LEFT", 2, -4)
	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetPoint("CENTER")
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("CENTER")
	ns.Art.Icon(icon, ns.ICON, 15)
	local function Art(state)
		ns.Art.Fit(background, "common-button-tertiary-square-" .. state, 23, 23)
	end
	Art("normal")
	button:SetScript("OnMouseDown", function()
		Art("pressed")
	end)
	button:SetScript("OnMouseUp", function(self)
		Art(self:IsMouseOver() and "hover" or "normal")
	end)
	button:SetScript("OnEnter", function(self)
		Art("hover")
		local tooltip = ns.OwnTooltip(self, "ANCHOR_TOPLEFT")
		GameTooltip_SetTitle(tooltip, L["Recipe list options"])
		GameTooltip_AddNormalLine(tooltip, L["Sort recipes, list unlearned recipes or show only buffs for your level."])
		tooltip:Show()
	end)
	button:SetScript("OnLeave", function(self)
		Art("normal")
		ns.HideOwnedTooltip(self)
	end)
	-- Hidden under the pointer (a side page or a linked window), it hears no OnLeave.
	button:SetScript("OnHide", function(self)
		Art("normal")
		ns.HideOwnedTooltip(self)
	end)
	button:SetScript("OnClick", function(self)
		ns.HideOwnedTooltip(self)
		ForeverCore.ContextMenu(self, OptionsMenu)
	end)
	return button
end

-- Called every frame the client's list is on screen. The client builds a new data provider from several of its
-- own paths, and its callback registries are off limits (a registration there runs in the client's dispatch as
-- addon code), so the overlay reads what changed: a few field reads when nothing has.
local function Sync()
	-- The client hides its skill bar for a profession with no skill levels; the button sits beside it.
	options:SetShown(
		(rankBar:IsShown() or nativeTarget ~= nil) and OwnList() and not ForeverCore.ProfessionTabs.Selected()
	)
	if not OverlayWanted() then
		ClearNativeTarget()
		if overlay then
			overlay:Hide()
		end
		-- Nothing below runs while the overlay is off: start afresh from the client's list when it is next wanted.
		findName, findRecipe, priorSearch, readProvider, dirty, built = nil, nil, nil, nil, true, false
		return
	end
	local frame = overlay or CreateOverlay()
	overlay = frame
	local search = recipeList.SearchBox:GetText()
	if findName and search ~= findName then
		findName, findRecipe, priorSearch = nil, nil, nil
	end
	local shown = ns.ShownRecipeID()
	if nativeTarget then
		if shown == shownRecipe and search == nativeSearch then
			frame:Hide()
			HighlightNativeTarget()
			return
		end
		ClearNativeTarget()
	end
	if findRecipe and shown == findRecipe then
		-- Found: give the player back their own search, and the client rebuilds its full list from it.
		local prior = priorSearch or ""
		findName, findRecipe, priorSearch = nil, nil, nil
		ns.SetRecipeSearch(prior)
		return
	end
	-- Step aside while the client's search has found the recipe and the player has still to select it.
	if findRecipe then
		frame:Hide()
		return
	end
	local provider = recipeList.ScrollBox:GetDataProvider()
	if shown ~= shownRecipe then
		shownRecipe = shown
		dirty = true
	end
	-- The client's list narrowed to the found recipe: keep drawing the list from before the search.
	if provider ~= readProvider and not (findName and readProvider) then
		readProvider = provider
		dirty = true
	end
	if dirty and readProvider and readProvider.GetRootNode then
		dirty = false
		-- The client's name filter, not the box: a level search such as "10-20" is an item level range to it.
		local nameFilter = (not findName) and C_TradeSkillUI.GetRecipeItemNameFilter() or nil
		local ok, err = pcall(Build, readProvider, nameFilter)
		built = ok
		if not ok then
			ReportBuildFailure(err)
		end
	end
	frame:SetShown(built)
end

-- ns.ShowRecipe typed this recipe's name into the client's search box to find its row.
---@param name string
---@param recipeID integer
function ns.FindingRecipe(name, recipeID)
	-- A second find before the first is selected keeps the player's search from before the first.
	if not findName then
		priorSearch = recipeList.SearchBox:GetText()
	end
	findName, findRecipe = name, recipeID
end

function ns.AttachRecipeList()
	local craftingPage = ProfessionsFrame.CraftingPage --[[@as SkillUpCraftingPage]]
	recipeList = craftingPage.RecipeList
	bindPreview = ns.AttachRecipePreview(craftingPage)
	-- No iterateExisting: it calls back as (frame, data), not (owner, frame, data),
	-- and the list is still empty when Blizzard_Professions finishes loading.
	ScrollUtil.AddInitializedFrameCallback(recipeList.ScrollBox, function(_, row, elementData)
		DecorateRow(row, elementData)
	end, ns)
	EventRegistry:RegisterCallback("Professions.RecipeListOnEnter", ns.ShowRecipeTooltip, ns)
	rankBar = craftingPage.RankBar
	options = CreateOptionsButton()
	-- A plain frame of the addon's own, shown with the client's list, keeps the overlay and options in step.
	local sync = CreateFrame("Frame", nil, recipeList)
	sync:SetScript("OnUpdate", Sync)
	sync:SetScript("OnHide", ClearNativeTarget)
	ns.WhenEvent("ITEM_DATA_LOAD_RESULT", function(itemID)
		if pendingLevels[itemID] then
			pendingLevels[itemID] = nil
			return "recipeFilter"
		end
	end)
	ns.WhenStale("recipeList", function()
		dirty = true
		if recipeList:IsVisible() and ProfessionsFrame.professionInfo then
			Redecorate()
		end
	end)
	ns.AttachRoute()
	ns.AttachGear()
	if ns.AttachBuffs then
		ns.AttachBuffs()
	end
	ns.AttachAuctionSearch()
	ns.AttachDetailsBar()
end
