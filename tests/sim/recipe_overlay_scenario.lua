-- luacheck: read globals scenario ADDON Sim
-- #1081: sorting, the buff filter and unlearned recipes draw SkillUp's own list over the client's recipe rows.
-- The overlay steps aside for the native row without changing the search.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")
local Watch = dofile("tests/sim/frame_mutation_guard.lua")

local function OpenProfession(sim, settings, profession)
	sim.world.professions = { profession }
	-- The client names every spell; the simulator names only the fixture's recipes.
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	local frame = sim:openProfessions(profession.skillLineID)
	sim:tick(0.3)
	return frame
end

local function OpenBlacksmithing(sim, settings)
	return OpenProfession(sim, settings, {
		skillLineID = 164,
		name = "Blacksmithing",
		skill = 70,
		max = 75,
		categories = { { id = 1, name = "Materials" } },
		recipes = {
			{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
			{ id = 3116, name = "Coarse Weightstone", category = 1, itemID = 3240, reagents = { { 2836, 1 } } },
		},
	})
end

-- The one Mining recipe: a plain craft, never a buff.
local Mining = {
	skillLineID = 186,
	name = "Mining",
	skill = 70,
	max = 75,
	categories = { { id = 1, name = "Smelting" } },
	recipes = {
		{ id = 2657, name = "Smelt Copper", category = 1, itemID = 2840 },
	},
}

local function Namespace(sim)
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			return addon.ns
		end
	end
end

-- SkillUp's lines over the client's list, in drawn order.
local function OverlayLines(recipeList)
	local lines = {}
	local function Walk(frame)
		for _, child in ipairs({ frame:GetChildren() }) do
			if child ~= recipeList.ScrollBox and child ~= recipeList.ScrollBar then
				if child.Text and child.click and child:IsVisible() then
					local _, top = child:GetCenter()
					lines[#lines + 1] = { frame = child, text = child.Text:GetText(), top = top or 0 }
				end
				Walk(child)
			end
		end
	end
	Walk(recipeList)
	table.sort(lines, function(a, b)
		return a.top > b.top
	end)
	return lines
end

local function Find(lines, text)
	for index, line in ipairs(lines) do
		if line.text == text or line.text:find(text .. " (", 1, true) == 1 then
			return line, index
		end
	end
end

-- The frame a click at a screen point lands on: the topmost mouse-enabled frame whose rect holds the point. The
-- simulator clicks the frame it is given rather than hit-testing the screen, so a shield has to be found this way.
local function ClickableAt(sim, x, y)
	local best, bestLevel, bestID
	for _, frame in ipairs(sim.widgets.all) do
		local state = sim.widgets.state[frame]
		if state and state.isFrame and frame:IsShown() and frame:IsVisible() then
			local clickable = state.mouseClick
				or state.kind == "Button"
				or state.kind == "CheckButton"
				or state.kind == "EditBox"
			local rect = sim.widgets.rect(frame)
			if
				clickable
				and rect
				and x >= rect[1]
				and x <= rect[1] + rect[3]
				and y >= rect[2]
				and y <= rect[2] + rect[4]
			then
				local level = frame:GetFrameLevel()
				if not best or level > bestLevel or (level == bestLevel and state.id > bestID) then
					best, bestLevel, bestID = frame, level, state.id
				end
			end
		end
	end
	return best
end

local function Center(sim, frame)
	local rect = assert(sim.widgets.rect(frame), "the frame has a rect")
	return rect[1] + rect[3] / 2, rect[2] + rect[4] / 2
end

-- A mouse press is what the shield's OnMouseDown script answers; a Button's Click would skip it.
local function Press(sim, frame, button)
	sim:input(function()
		sim.widgets.dispatch(frame, "OnMouseDown", button or "LeftButton")
	end)
	sim:advance(0.2)
end

local IN_VIEW_CUE = "Click the highlighted recipe to select it."
local SCROLL_CUE = "Scroll to the highlighted recipe, then click it."
local OPEN_CUE = "Open the highlighted category, then click the recipe."

-- The cue FontString, on whichever shield currently holds it.
local function Cue(sim, recipeList)
	for _, child in ipairs({ recipeList:GetChildren() }) do
		local state = sim.widgets.state[child]
		if state.creator == ADDON and child:GetFrameLevel() == recipeList.ScrollBox:GetFrameLevel() + 7 then
			for _, region in ipairs({ child:GetRegions() }) do
				if region:IsObjectType("FontString") then
					return region
				end
			end
		end
	end
end

local function Inside(sim, frame, container)
	local rect, box = sim.widgets.rect(frame), sim.widgets.rect(container)
	return rect ~= nil
		and box ~= nil
		and rect[1] >= box[1]
		and rect[1] + rect[3] <= box[1] + box[3]
		and rect[2] >= box[2]
		and rect[2] + rect[4] <= box[2] + box[4]
end

local function Overlaps(a, b)
	return a[1] < b[1] + b[3] and b[1] < a[1] + a[3] and a[2] < b[2] + b[4] and b[2] < a[2] + a[4]
end

-- The cue lives in the list's header band, above the ScrollBox, and covers no recipe row it draws.
local function HeaderCue(sim, recipeList, cue, text)
	assert(cue:IsShown() and cue:GetText() == text, text)
	local scrollBox = recipeList.ScrollBox
	assert(cue:GetBottom() >= scrollBox:GetTop() - 0.5, "the cue starts below the recipe rows")
	assert(cue:GetTop() <= recipeList:GetTop() + 0.5, "the cue stays inside the list's header")
	local cueRect = assert(sim.widgets.rect(cue), "the cue has a rect")
	local box = assert(sim.widgets.rect(scrollBox), "the scroll box has a rect")
	local boxLeft, boxBottom = box[1], box[2]
	local boxRight, boxTop = boxLeft + box[3], boxBottom + box[4]
	scrollBox:ForEachFrame(function(row)
		if row:IsShown() then
			local rect = sim.widgets.rect(row)
			if rect then
				-- Only the part the ScrollBox draws counts: a row clipped by its edge is not on screen in the header.
				local left = math.max(rect[1], boxLeft)
				local bottom = math.max(rect[2], boxBottom)
				local right = math.min(rect[1] + rect[3], boxRight)
				local top = math.min(rect[2] + rect[4], boxTop)
				if right > left and top > bottom then
					assert(not Overlaps(cueRect, { left, bottom, right - left, top - bottom }), "the cue covers no row")
				end
			end
		end
	end)
end

-- Whether SkillUp's own overlay frame is shown over the client's rows, empty or not.
local function OverlayShown(sim, recipeList)
	for _, child in ipairs({ recipeList:GetChildren() }) do
		local state = sim.widgets.state[child]
		local _, relativeTo = child:GetPoint(1)
		if state and state.creator == ADDON and relativeTo == recipeList.ScrollBox and child:IsShown() then
			return true
		end
	end
	return false
end

local function OptionsButton(frame)
	local recipeList, rankBar = frame.CraftingPage.RecipeList, frame.CraftingPage.RankBar
	for _, child in ipairs({ recipeList:GetChildren() }) do
		local _, relativeTo = child:GetPoint(1)
		if child:GetObjectType() == "Button" and relativeTo == rankBar then
			return child
		end
	end
end

local function MenuRow(menu, text)
	for _, row in ipairs(assert(menu, "the menu is open").rows) do
		if row:IsShown() and row:GetText() == text then
			return row
		end
	end
end

guarded("Sorted list with unlearned recipes preserves the search", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest", showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	sim:input(function()
		recipeList.SearchBox:SetText("Stone")
	end)
	sim:advance(0.5)
	local lines = OverlayLines(recipeList)
	local stone, stoneAt = Find(lines, "Rough Sharpening Stone")
	local weight, weightAt = Find(lines, "Coarse Weightstone")
	assert(stone and weight, "both learned recipes are listed")
	assert(weightAt < stoneAt, "newest first: Coarse Weightstone is learned at 65, the sharpening stone at 1")
	assert(recipeList.ScrollBox:GetDataProvider() ~= nil, "the client's list keeps its own provider")

	local first = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(
		first and first.recipeID ~= 2660,
		"the client opens on another recipe: " .. tostring(first and first.recipeID)
	)
	sim:hover(stone.frame)
	sim:click(stone.frame, "LeftButton")
	sim:advance(0.5)
	assert(recipeList.SearchBox:GetText() == "Stone", "the player's search is preserved")
	assert(#OverlayLines(recipeList) == 0, "the overlay steps aside")
	local function DrawnTarget()
		for _, row in ipairs(sim:recipeRows()) do
			if row.recipeInfo.recipeID == 2660 then
				return row.frame
			end
		end
	end
	local function HighlightFor(target)
		for _, child in ipairs({ recipeList:GetChildren() }) do
			if sim.widgets.state[child].creator == ADDON then
				for _, region in ipairs({ child:GetRegions() }) do
					if region:IsObjectType("Texture") and region:IsShown() then
						local _, relativeTo = region:GetPoint()
						if relativeTo == target then
							return child
						end
					end
				end
			end
		end
	end
	local function NativeRow(recipeID)
		for _, row in ipairs(sim:recipeRows()) do
			if row.recipeInfo.recipeID == recipeID then
				return row.frame
			end
		end
	end
	local target = assert(DrawnTarget(), "the requested row is drawn")
	local highlight = assert(HighlightFor(target), "the requested row has an addon-owned highlight")
	assert(not highlight:IsMouseClickEnabled(), "the highlight leaves native rows clickable")
	local cue = assert(Cue(sim, recipeList), "the reveal draws a cue")
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)

	-- The client's order is not the sorted list's: a click where the player saw a SkillUp line must not select
	-- whatever native row happens to be under the pointer.
	local unrelated = assert(NativeRow(3116), "the other native row is drawn")
	local shield = ClickableAt(sim, Center(sim, unrelated))
	assert(
		shield and sim.widgets.state[shield].creator == ADDON,
		"a click on the unrelated native row lands on SkillUp's shield, not the row"
	)
	assert(shield ~= unrelated, "the unrelated native row itself is not under the pointer")
	assert(not shield:IsMouseWheelEnabled(), "the shield leaves the wheel to the client's list")
	assert(ClickableAt(sim, Center(sim, recipeList.ScrollBar)) ~= shield, "the scroll bar stays uncovered")
	Press(sim, shield)
	local selected = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(selected and selected.recipeID == first.recipeID, "the shield click leaves the selection unchanged")
	assert(recipeList.SearchBox:GetText() == "Stone", "the shield click keeps the search")
	assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "the shield click brings the overlay back")
	assert(not shield:IsShown(), "the shield hides with the reveal")
	assert(not cue:IsShown(), "cancelling the reveal hides the cue")

	stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"))
	sim:click(stone.frame)
	sim:advance(0.5)
	assert(#OverlayLines(recipeList) == 0, "the reveal steps aside again")
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)

	-- The header band takes the cancel click too, and never writes the client's search box (#1105).
	local search = recipeList.SearchBox
	local searchShield = assert(ClickableAt(sim, Center(sim, search)), "the search box position has a top frame")
	assert(sim.widgets.state[searchShield].creator == ADDON, "the header dim covers the search box")
	assert(searchShield ~= search, "the search box itself is not under the pointer")
	local filter = recipeList.FilterDropdown
	local filterRect = assert(sim.widgets.rect(filter), "the filter dropdown has a rect")
	local filterShield = assert(
		ClickableAt(sim, filterRect[1] + filterRect[3] - 4, filterRect[2] + filterRect[4] / 2),
		"the filter button's right edge has a top frame"
	)
	assert(sim.widgets.state[filterShield].creator == ADDON, "the header shield covers the filter button's right edge")
	assert(filterShield ~= filter, "the filter button itself is not under the pointer")
	local keptSearch = search:GetText()
	Press(sim, searchShield)
	assert(search:GetText() == keptSearch, "the header click leaves the search text alone")
	assert(not cue:IsShown(), "the header click cancels the reveal")
	stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "the header click returns the overlay")
	sim:click(stone.frame)
	sim:advance(0.5)
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)

	sim:click(assert(OptionsButton(frame)))
	sim:click(assert(MenuRow(sim.G.ForeverCoreContextMenu, "Go back"), "the reveal can be cancelled"))
	assert(not cue:IsShown(), "Go back hides the cue")
	stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "Go back restores the overlay")

	-- The marked row stays the client's own row under the highlight: clicking it selects and returns the overlay.
	sim:click(stone.frame)
	sim:advance(0.5)
	target = assert(DrawnTarget(), "the requested native row is drawn")
	assert(ClickableAt(sim, Center(sim, target)) == target, "the marked row stays the client's own clickable row")
	-- A covered row's own child buttons forward clicks to the row, so they must sit under the shield too.
	local coveredRow = assert(NativeRow(3116), "the covered native row is drawn")
	local skillUps = coveredRow.SkillUps
	sim:input(function()
		skillUps:Show()
	end)
	sim:advance(0.1)
	local skillHit = assert(ClickableAt(sim, Center(sim, skillUps)), "the SkillUps position has a top frame")
	assert(sim.widgets.state[skillHit].creator == ADDON, "a click on a covered row's SkillUps hits the shield")
	assert(skillUps:GetFrameLevel() < skillHit:GetFrameLevel(), "SkillUps sits under the shield")
	assert(coveredRow.LockedIcon:GetFrameLevel() < skillHit:GetFrameLevel(), "LockedIcon sits under the shield")
	sim:click(target, "LeftButton")
	sim:advance(0.3)
	local now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(now and now.recipeID == 2660, "the native click selects Rough Sharpening Stone")
	assert(recipeList.SearchBox:GetText() == "Stone", "selection also preserves the search")
	assert(not cue:IsShown(), "selecting the recipe hides the cue")
	local after = OverlayLines(recipeList)
	assert(Find(after, "Coarse Weightstone"), "the overlay returns with the same search results")

	-- Put the other recipe on the schematic again, so the offscreen reveal has a different target to select.
	weight = assert(Find(after, "Coarse Weightstone"))
	sim:click(weight.frame)
	sim:advance(0.5)
	sim:click(assert(NativeRow(3116), "the weightstone row is drawn"), "LeftButton")
	sim:advance(0.3)
	local replaced = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(replaced and replaced.recipeID == 3116, "the other native row selects Coarse Weightstone")

	-- A short native viewport keeps the recipe offscreen while SkillUp's list still draws it.
	local scrollBox = recipeList.ScrollBox
	sim:input(function()
		scrollBox:ClearAllPoints()
		scrollBox:SetPoint("TOPLEFT", recipeList, "TOPLEFT", 0, -50)
		scrollBox:SetSize(220, 30)
		scrollBox:ScrollToBegin(true)
	end)
	stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"))
	sim:click(stone.frame)
	sim:advance(0.2)
	assert(not DrawnTarget(), "the native target starts offscreen")
	for _, region in ipairs({ highlight:GetRegions() }) do
		assert(not region:IsShown(), "the highlight stays hidden while the row is offscreen")
	end
	HeaderCue(sim, recipeList, cue, SCROLL_CUE)
	local viewportX, viewportY = Center(sim, scrollBox)
	local whole = ClickableAt(sim, viewportX, viewportY)
	assert(
		whole and sim.widgets.state[whole].creator == ADDON,
		"the shield covers the whole viewport while the row is offscreen"
	)
	assert(not whole:IsMouseWheelEnabled(), "the wheel still reaches the list under the shield")

	-- Scrolling to the end leaves the marked row clipped by the top edge: still offscreen for the shield and cue.
	sim:input(function()
		scrollBox:ScrollToEnd(true)
	end)
	sim:advance(0.3)
	local partial = assert(DrawnTarget(), "scrolling draws the target")
	assert(not Inside(sim, partial, scrollBox), "the target is only partly inside the viewport")
	HeaderCue(sim, recipeList, cue, SCROLL_CUE)
	for _, region in ipairs({ highlight:GetRegions() }) do
		assert(not region:IsShown(), "the highlight stays hidden while the row is partly clipped")
	end
	local partialX, partialY = Center(sim, partial)
	local partialHit = assert(ClickableAt(sim, partialX, partialY), "the clipped row position has a top frame")
	assert(
		partialHit ~= partial and sim.widgets.state[partialHit].creator == ADDON,
		"a partly clipped row is dimmed, not clickable"
	)

	-- With just enough room below but none above, the same cue moves under the row.
	sim:input(function()
		scrollBox:SetSize(220, 40)
		scrollBox:ScrollToEnd(true)
	end)
	sim:advance(0.3)
	local tight = assert(DrawnTarget(), "the tight viewport draws the target")
	assert(Inside(sim, tight, scrollBox), "the target is fully inside the tight viewport")
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)

	-- A viewport tall enough draws the whole row: the hole and the in-view cue return above it.
	sim:input(function()
		scrollBox:SetSize(220, 80)
		scrollBox:ScrollToEnd(true)
	end)
	sim:advance(0.3)
	local target2 = assert(DrawnTarget(), "the taller viewport draws the target whole")
	assert(Inside(sim, target2, scrollBox), "the target is fully inside the viewport")
	assert(HighlightFor(target2) == highlight, "the whole row gets the addon-owned highlight")
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)
	assert(ClickableAt(sim, Center(sim, target2)) == target2, "the uncovered hole follows the drawn row")
	local wideX, wideY = Center(sim, scrollBox)
	local covered = ClickableAt(sim, wideX, wideY)
	assert(covered and sim.widgets.state[covered].creator == ADDON, "the space around the row stays covered")
	sim:click(target2, "LeftButton")
	sim:advance(0.3)
	now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(now and now.recipeID == 2660, "the native click selects Rough Sharpening Stone after scrolling")
	assert(recipeList.SearchBox:GetText() == "Stone", "selection also preserves the search after scrolling")
	assert(not cue:IsShown(), "selecting after scrolling hides the cue")
	after = OverlayLines(recipeList)
	assert(Find(after, "Coarse Weightstone"), "the overlay returns with the same search results after scrolling")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("A recipe in a collapsed category uncovers its header", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest", showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	local scrollBox = recipeList.ScrollBox
	sim:input(function()
		recipeList.SearchBox:SetText("Stone")
	end)
	sim:advance(0.5)
	-- The player collapsed the sharpening stone's category in the client's list before sorting.
	local category
	local function Walk(node)
		for _, child in ipairs(node:GetNodes()) do
			local info = child:GetData().recipeInfo
			if info and info.recipeID == 2660 and not info.favoritesInstance then
				category = node
			elseif not info then
				Walk(child)
			end
		end
	end
	Walk(scrollBox:GetDataProvider():GetRootNode())
	assert(category and category:GetData().categoryInfo, "the sharpening stone sits under a category")
	sim:input(function()
		category:SetCollapsed(true)
	end)
	sim:advance(0.3)
	local stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "the overlay still lists it")
	sim:click(stone.frame, "LeftButton")
	sim:advance(0.5)
	local function Drawn(predicate)
		local found
		scrollBox:ForEachFrame(function(row, elementData)
			if predicate(elementData) and row:IsVisible() then
				found = row
			end
		end)
		return found
	end
	assert(not Drawn(function(data)
		local info = data:GetData().recipeInfo
		return info and info.recipeID == 2660
	end), "the collapsed category hides the recipe's row")
	local header = assert(
		Drawn(function(data)
			return data == category
		end),
		"the collapsed category's header is drawn"
	)
	local cue = assert(Cue(sim, recipeList), "the reveal draws a cue")
	HeaderCue(sim, recipeList, cue, OPEN_CUE)
	assert(ClickableAt(sim, Center(sim, header)) == header, "the header stays the client's own clickable row")

	sim:click(header, "LeftButton")
	sim:advance(0.3)
	assert(not category:IsCollapsed(), "the player's click opens the category")
	local target = assert(
		Drawn(function(data)
			local info = data:GetData().recipeInfo
			return info and info.recipeID == 2660
		end),
		"the opened category draws the recipe"
	)
	HeaderCue(sim, recipeList, cue, IN_VIEW_CUE)
	assert(ClickableAt(sim, Center(sim, target)) == target, "the hole moves to the recipe's row")
	sim:click(target, "LeftButton")
	sim:advance(0.3)
	local now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	assert(now and now.recipeID == 2660, "the native click selects Rough Sharpening Stone")
	assert(not cue:IsShown(), "selecting the recipe hides the cue")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Buffs-only list shows only buffs this level can use", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { buffsOnly = true })
	local ns = Namespace(sim)
	local level = sim.G.UnitLevel("player")
	local lines = OverlayLines(frame.CraftingPage.RecipeList)
	for recipeID, name in pairs({ [2660] = "Rough Sharpening Stone", [3116] = "Coarse Weightstone" }) do
		local usable = ns.UsableBuff(recipeID, level) and true or false
		assert((Find(lines, name) ~= nil) == usable, name .. " is listed only when it is a buff this level can use")
	end
	assert(#lines > 0, "the buffs this level can use are listed")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Buffs-only leaves a profession without buff recipes whole", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenProfession(sim, { buffsOnly = true }, Mining)
	local ns = Namespace(sim)
	assert(ns.db.buffsOnly == true, "the buffs filter is on")
	assert(not ns.BuffProfessionLines()[186], "Mining has no buff recipe")
	local recipeList = frame.CraftingPage.RecipeList
	assert(not OverlayShown(sim, recipeList), "no overlay covers the client's list")
	local smelt
	for _, row in ipairs(sim:recipeRows()) do
		if row.recipeInfo.recipeID == 2657 then
			smelt = row.frame
		end
	end
	assert(smelt and smelt:IsVisible(), "the client's own Smelt Copper row stays visible")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("A sort still draws the whole list for a profession without buff recipes", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenProfession(sim, { buffsOnly = true, sortMode = "newest" }, Mining)
	local ns = Namespace(sim)
	assert(ns.db.buffsOnly == true, "the buffs filter is on")
	assert(not ns.BuffProfessionLines()[186], "Mining has no buff recipe")
	local recipeList = frame.CraftingPage.RecipeList
	assert(OverlayShown(sim, recipeList), "the sort draws the overlay")
	assert(Find(OverlayLines(recipeList), "Smelt Copper"), "the whole list is drawn, not only buffs")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Default settings leave the client's list uncovered", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, {})
	assert(#OverlayLines(frame.CraftingPage.RecipeList) == 0, "no overlay with Blizzard order and no filter")
end)

guarded("Sorted lines keep the client's shift-click link and favourite menu", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest" })
	local recipeList = frame.CraftingPage.RecipeList
	local stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "the stone is listed")
	local G = sim.G
	local pasted
	G.IsModifiedClick = function(action)
		return action == nil or action == "CHATLINK"
	end
	G.C_TradeSkillUI.GetRecipeLink = function(recipeID)
		return "recipe:" .. recipeID
	end
	G.HandleModifiedItemClick = function(link)
		pasted = link
		return true
	end
	sim:click(stone.frame, "LeftButton")
	sim:advance(0.1)
	assert(pasted == "recipe:2660", "a shift-click links the recipe")
	assert(recipeList.SearchBox:GetText() == "", "a shift-click searches for nothing")
	G.IsModifiedClick = function()
		return false
	end

	local favorites = {}
	sim.impl["C_TradeSkillUI.IsRecipeFavorite"] = function(recipeID)
		return favorites[recipeID] or false
	end
	sim.impl["C_TradeSkillUI.SetRecipeFavorite"] = function(recipeID, favorite)
		favorites[recipeID] = favorite
	end
	stone = assert(Find(OverlayLines(recipeList), "Rough Sharpening Stone"), "the stone is still listed")
	sim:click(stone.frame, "RightButton")
	local entry
	for _, row in ipairs(G.ForeverCoreContextMenu.rows) do
		if row:IsShown() and row:GetText() == G.BATTLE_PET_FAVORITE then
			entry = row
		end
	end
	sim:click(assert(entry, "a right-click offers the client's favourite toggle"), "LeftButton")
	assert(favorites[2660] == true, "the menu favourites the recipe")
end)

guarded("A failed build uncovers the client's list", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, { showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	assert(#OverlayLines(recipeList) > 0, "the overlay lists unlearned recipes")
	local ns = Namespace(sim)
	local unlearned = ns.UnlearnedRecipes
	ns.UnlearnedRecipes = function()
		error("bundle unreadable")
	end
	sim:closeProfessions()
	sim:openProfessions(164)
	sim:tick(0.3)
	assert(#OverlayLines(recipeList) == 0, "the overlay stays hidden after its build fails")
	ns.UnlearnedRecipes = unlearned
end)

local function FindText(frame, excluded, text)
	if frame == excluded or not frame:IsShown() or frame:GetAlpha() == 0 then
		return nil
	end
	for _, region in ipairs({ frame:GetRegions() }) do
		if region:IsObjectType("FontString") and region:IsShown() and (region:GetText() or ""):find(text, 1, true) then
			return region
		end
	end
	for _, child in ipairs({ frame:GetChildren() }) do
		local result = FindText(child, excluded, text)
		if result then
			return result
		end
	end
end

guarded("Selecting the shown recipe from the overlay closes an unlearned preview", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest", showUnlearned = true })
	local page = frame.CraftingPage
	local recipeList = page.RecipeList
	local first = assert(page.SchematicForm:GetRecipeInfo(), "the client selects a recipe")
	local lines = OverlayLines(recipeList)
	local unlearned = lines[#lines]
	local name = unlearned.text
	sim:click(unlearned.frame, "LeftButton")
	sim:advance(0.1)
	assert(FindText(page, recipeList, name), "the unlearned recipe is previewed")
	local shown = assert(Find(OverlayLines(recipeList), first.name), "the selected recipe is listed")
	sim:click(shown.frame, "LeftButton")
	sim:advance(0.1)
	assert(not FindText(page, recipeList, name), "selecting the shown recipe closes the preview")
	assert(page.SchematicForm:GetRecipeInfo().recipeID == first.recipeID, "the shown recipe stays selected")
end)

guarded("A level search keeps bundled recipes to the client's name filter", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, { showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	local before = #OverlayLines(recipeList)
	-- The client reads "10-20" as an item level range and sets no name filter; the range is off in this fixture.
	sim.impl["C_TradeSkillUI.GetRecipeItemNameFilter"] = function()
		return ""
	end
	sim.impl["C_TradeSkillUI.GetRecipeItemLevelFilter"] = function()
		return 0, 0
	end
	recipeList.SearchBox:SetText("10-20")
	-- The client rebuilds its list for the new range.
	sim:event("TRADE_SKILL_LIST_UPDATE")
	sim:tick(0.3)
	assert(#OverlayLines(recipeList) == before, "no bundled recipe is hidden by the range's text")
end)

-- #1099: SkillUp's button left of the skill bar holds the recipe list options. Each writes through its setting, the
-- overlay follows, and the button stays off a list that is not the player's own and off SkillUp's side pages.
guarded("The list options button sets every recipe list option through its setting", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, {})
	local recipeList = frame.CraftingPage.RecipeList
	local ns = Namespace(sim)
	local button = assert(OptionsButton(frame), "the options button sits beside the skill bar")
	assert(button:IsVisible(), "the options button shows with the player's own list")
	assert(#OverlayLines(recipeList) == 0, "default settings leave the client's list uncovered")

	local function Toggle(text)
		sim:click(button)
		sim:click(assert(MenuRow(G.ForeverCoreContextMenu, text), text .. " is in the menu"))
		sim:tick(0.3)
	end
	local function Choose(submenu, text)
		sim:click(button)
		sim:hover(assert(MenuRow(G.ForeverCoreContextMenu, submenu), submenu .. " is in the menu"))
		sim:advance(0.5)
		sim:click(assert(MenuRow(G.ForeverCoreContextMenu2, text), text .. " is in " .. submenu))
		sim:tick(0.3)
	end

	Toggle("List unlearned recipes")
	assert(ns.db.showUnlearned == true, "the menu lists unlearned recipes")
	assert(G.Settings.GetValue("SkillUpForever_showUnlearned") == true, "the settings panel sees the same value")
	local lines = OverlayLines(recipeList)
	assert(Find(lines, "Rough Sharpening Stone") and #lines > 2, "learned and unlearned recipes show together")

	Choose("Sort recipes", "Skill range start")
	assert(ns.db.sortMode == "skill", "the menu sorts recipes")
	assert(G.Settings.GetValue("SkillUpForever_sortMode") == "skill", "the settings panel sees the sort")

	Choose("Unlearned recipe order", "Newest recipes first")
	assert(ns.db.unlearnedSortMode == "newest", "the menu orders unlearned recipes")
	assert(G.Settings.GetValue("SkillUpForever_unlearnedSortMode") == "newest", "the settings panel sees the order")

	Toggle("Only buffs for your level")
	assert(ns.db.buffsOnly == true, "the menu turns on the buffs filter")
	Toggle("Only buffs for your level")
	assert(ns.db.buffsOnly == false, "a second press turns it off")
	Toggle("List unlearned recipes")
	assert(ns.db.showUnlearned == false, "a second press stops listing unlearned recipes")
	Choose("Sort recipes", G.DEFAULT)
	assert(ns.db.sortMode == "blizzard", "the menu returns to the client's order")
	assert(#OverlayLines(recipeList) == 0, "the client's list is uncovered again")

	sim:click(button)
	assert(MenuRow(G.ForeverCoreContextMenu, "All SkillUp settings"), "the menu links to the settings")
	G.ForeverCoreContextMenu:Hide()

	G.ForeverCore.ProfessionTabs.Select("skillup")
	sim:tick(0.1)
	assert(not button:IsShown(), "a SkillUp side page hides the button")
	G.ForeverCore.ProfessionTabs.ShowNative()
	sim:tick(0.1)
	assert(button:IsShown(), "the recipe list shows it again")

	sim.impl["C_TradeSkillUI.IsTradeSkillLinked"] = function()
		return true
	end
	sim:tick(0.1)
	assert(not button:IsShown(), "a linked window lists someone else's recipes: no options")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("A learned potion revealed by the overlay crafts securely", {
	addons = ForeverCore.addons(),
}, function(sim, probe)
	sim.world.professions = {
		{
			skillLineID = 171,
			name = "Alchemy",
			skill = 70,
			max = 75,
			categories = { { id = 1, name = "Potions" } },
			recipes = {
				{ id = 2330, name = "Minor Healing Potion", category = 1, itemID = 118 },
				{ id = 2335, name = "Swiftness Potion", category = 1, itemID = 2459, reagents = { { 2450, 1 } } },
			},
		},
	}
	local itemCount = sim.impl["C_Item.GetItemCount"]
	sim.impl["C_Item.GetItemCount"] = function(itemID, ...)
		return itemID == 2450 and 5 or itemCount(itemID, ...)
	end
	local crafted
	sim.impl["C_TradeSkillUI.CraftRecipe"] = function(recipeID, count)
		assert(sim.taint.current == nil, "the potion craft is secure")
		assert(count == 1, "Create makes one potion")
		crafted = recipeID
	end
	sim:login({ savedVariables = { SkillUpForeverDB = { sortMode = "skill" } } })
	local page = sim:openProfessions(171).CraftingPage
	sim:advance(0.3)
	-- Put the other recipe on the schematic first so that clicking the potion must reveal the native list.
	for _, row in ipairs(sim:recipeRows()) do
		if row.recipeInfo.recipeID == 2330 then
			sim:click(row.frame)
			break
		end
	end
	local lines = OverlayLines(page.RecipeList)
	local potion = assert(Find(lines, "Swiftness Potion"), "the sorted list draws the potion")
	sim:click(potion.frame)
	assert(page.RecipeList.SearchBox:GetText() == "", "the reveal leaves the empty search alone")
	assert(#OverlayLines(page.RecipeList) == 0, "the native rows are uncovered")
	for _, row in ipairs(sim:recipeRows()) do
		if row.recipeInfo.recipeID == 2335 then
			-- Native selection dispatches registered addon callbacks. Probe the protected craft below.
			sim:click(row.frame)
			break
		end
	end
	assert(page.SchematicForm:GetRecipeInfo().recipeID == 2335, "the native row selects Swiftness Potion")
	probe("craft Swiftness Potion", function()
		sim:click(page.CreateButton)
	end)
	assert(crafted == 2335, "the native Create button crafts Swiftness Potion")
	sim:closeProfessions()
end)
