-- luacheck: read globals scenario ADDON
-- A player who used the recipe list options and then opened the bank was blocked from its free first tab, the
-- purchase blamed on SkillUp. Each of the four list options is turned on through the client's own Settings path
-- while the Professions window is open, every SkillUp line and the client's rows are hovered, an unlearned
-- recipe is previewed and its item rows hovered with and without Shift (SkillUp's own item tooltip, the one that
-- can compare), the preview's own tooltip is hidden, and the window closes. The guard then uses bag items, opens
-- the bank and checks its free tab is bought from secure code.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

local function OverlayLines(recipeList)
	local lines = {}
	local function Walk(frame)
		for _, child in ipairs({ frame:GetChildren() }) do
			if child ~= recipeList.ScrollBox and child ~= recipeList.ScrollBar then
				if child.Text and child.click and child:IsVisible() then
					lines[#lines + 1] = child
				end
				Walk(child)
			end
		end
	end
	Walk(recipeList)
	return lines
end

-- SkillUp's own hoverable frames under root: anything it created that answers the pointer.
local function OwnHoverables(sim, root, found)
	found = found or {}
	for _, child in ipairs({ root:GetChildren() }) do
		local state = sim.widgets.state[child]
		if state and state.creator == ADDON and child:IsVisible() and child:GetScript("OnEnter") then
			found[#found + 1] = child
		end
		OwnHoverables(sim, child, found)
	end
	return found
end

guarded("The four list options and SkillUp's tooltips leave the bag and bank secure", {
	addons = ForeverCore.addons(),
}, function(sim, probe)
	local G = sim.G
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
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim.items[2835] = sim.items[2835] or { name = "Rough Stone" }
	sim.items[2836] = sim.items[2836] or { name = "Coarse Stone" }
	sim:login()
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	local frame = sim:openProfessions(164)
	sim:tick(0.3)
	local page = frame.CraftingPage
	local recipeList = page.RecipeList

	-- The Settings panel writes each option from its own secure code, which calls SkillUp's change callback. That
	-- call reads SkillUp's own setting table, as every addon setting does, so it is run outside the probe.
	for _, option in ipairs({
		{ "sortMode", "newest" },
		{ "showUnlearned", true },
		{ "unlearnedSortMode", "newest" },
		{ "buffsOnly", true },
		{ "buffsOnly", false },
		{ "sortMode", "chance" },
	}) do
		sim.run(function()
			G.Settings.SetValue("SkillUpForever_" .. option[1], option[2])
		end)
		sim:tick(0.1)
	end

	local lines = OverlayLines(recipeList)
	assert(#lines > 2, "the overlay lists learned and unlearned recipes")
	for index, line in ipairs(lines) do
		probe("overlay line " .. index .. " hover", function()
			sim:hover(line)
		end)
		sim:advance(0.05)
	end
	sim:leave()

	-- Preview the last unlearned recipe and hover what it draws, then the same with Shift held to compare.
	sim:click(lines[#lines], "LeftButton")
	sim:advance(0.1)
	local hoverables = OwnHoverables(sim, page)
	assert(#hoverables > 0, "the preview draws SkillUp's own item rows")
	for _, shift in ipairs({ false, true }) do
		sim.modifiers.shift = shift
		for index, region in ipairs(hoverables) do
			probe(("preview frame %d hover, shift %s"):format(index, tostring(shift)), function()
				sim:hover(region)
			end)
			sim:advance(0.2)
		end
		sim:leave()
	end
	sim.modifiers.shift = false
	sim:advance(0.2)
	sim:closeProfessions()
	sim:advance(0.2)
end)
