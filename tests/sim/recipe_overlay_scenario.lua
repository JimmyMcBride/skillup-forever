-- luacheck: read globals scenario ADDON Sim
-- #1081: sorting, the buff filter and unlearned recipes draw SkillUp's own list over the client's recipe rows.
-- Replacing the client's data provider made Professions refresh its item context from addon code, and the bank and
-- bag item buttons then read that tainted state (#1061, #1062). The overlay only reads the client's list, so a
-- click on one of its lines finds the recipe through the client's search box, and bag use and the first bank tab
-- purchase stay secure (the guard checks both after each case).
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")
local Watch = dofile("tests/sim/frame_mutation_guard.lua")

local function OpenBlacksmithing(sim, settings)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 70,
			max = 75,
			categories = { { id = 1, name = "Materials" } },
			recipes = {
				{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
				{ id = 3116, name = "Coarse Weightstone", category = 1, itemID = 3240, reagents = { { 2836, 1 } } },
			},
		},
	}
	-- The client names every spell; the simulator names only the recipes above.
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	local frame = sim:openProfessions(164)
	sim:tick(0.3)
	return frame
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

guarded("Sorted list with unlearned recipes selects through the client's search", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { sortMode = "newest", showUnlearned = true })
	local recipeList = frame.CraftingPage.RecipeList
	local lines = OverlayLines(recipeList)
	local stone, stoneAt = Find(lines, "Rough Sharpening Stone")
	local weight, weightAt = Find(lines, "Coarse Weightstone")
	assert(stone and weight, "both learned recipes are listed")
	assert(#lines > 2, "unlearned recipes from the bundle are listed too")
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
	assert(recipeList.SearchBox:GetText() == "Rough Sharpening Stone", "the client's search finds the recipe")
	local now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	if not (now and now.recipeID == 2660) then
		-- The overlay steps aside until the player selects the one row the search leaves.
		assert(#OverlayLines(recipeList) == 0, "the overlay steps aside for the found row")
		local target
		for _, row in ipairs(sim:recipeRows()) do
			if row.recipeInfo.recipeID == 2660 then
				target = row.frame
			end
		end
		sim:click(assert(target, "the found row is listed"), "LeftButton")
		sim:advance(0.3)
		now = frame.CraftingPage.SchematicForm:GetRecipeInfo()
	end
	assert(now and now.recipeID == 2660, "Rough Sharpening Stone is selected")
	sim:advance(0.1)
	assert(recipeList.SearchBox:GetText() == "", "the player's own empty search comes back once the row is selected")
	local after = OverlayLines(recipeList)
	assert(Find(after, "Coarse Weightstone"), "the overlay draws the full list again, not the search result")
	local violations = stopWatching()
	assert(violations == "", violations)
end)

guarded("Buffs-only list shows only buffs this level can use", {
	addons = ForeverCore.addons(),
}, function(sim)
	local stopWatching = Watch(sim, ADDON)
	local frame = OpenBlacksmithing(sim, { buffsOnly = true })
	local ns
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			ns = addon.ns
		end
	end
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

guarded("Default settings leave the client's list uncovered", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = OpenBlacksmithing(sim, {})
	assert(#OverlayLines(frame.CraftingPage.RecipeList) == 0, "no overlay with Blizzard order and no filter")
end)

local function Namespace(sim)
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			return addon.ns
		end
	end
end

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
