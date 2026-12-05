-- luacheck: read globals scenario ADDON Sim
-- #1099: a player reported that turning List unlearned recipes on hid their learned recipes. The client's list keeps
-- its learned rows first and gains the bundled unlearned recipes after them, as 1.15.8 did; these cases hold that with
-- several categories, a sorted list, and the setting turned on while the window is open.
local ForeverCore = dofile("tests/forever_core.lua")

local LEARNED = {
	{ id = 2660, name = "Rough Sharpening Stone", category = 1, itemID = 2862, reagents = { { 2835, 1 } } },
	{ id = 3115, name = "Rough Weightstone", category = 1, itemID = 3239, reagents = { { 2835, 1 } } },
	{ id = 2662, name = "Copper Chain Pants", category = 2, itemID = 2852, reagents = { { 2840, 4 } } },
	{ id = 2663, name = "Copper Bracers", category = 2, itemID = 2853, reagents = { { 2840, 2 } } },
}

local function Open(sim, settings)
	sim.world.professions = {
		{
			skillLineID = 164,
			name = "Blacksmithing",
			skill = 40,
			max = 75,
			categories = { { id = 1, name = "Materials" }, { id = 2, name = "Armor" } },
			recipes = LEARNED,
		},
	}
	local spellName = sim.impl["C_Spell.GetSpellName"]
	sim.impl["C_Spell.GetSpellName"] = function(spellID)
		return spellName(spellID) or ("Recipe " .. spellID)
	end
	sim:login({ savedVariables = { SkillUpForeverDB = settings } })
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")
	sim:openProfessions(164)
	sim:tick(0.3)
end

-- The client's recipe rows on screen, top to bottom: every learned recipe is listed, then the unlearned ones.
local function AssertTogether(sim)
	local rows = sim:recipeRows()
	local firstUnlearned
	for index, row in ipairs(rows) do
		if not row.recipeInfo.learned then
			firstUnlearned = firstUnlearned or index
		else
			assert(not firstUnlearned, row.recipeInfo.name .. " (learned) is listed above the unlearned recipes")
		end
	end
	assert(firstUnlearned, "unlearned recipes are listed")
	for _, recipe in ipairs(LEARNED) do
		local found = false
		for _, row in ipairs(rows) do
			found = found or row.recipeInfo.recipeID == recipe.id
		end
		assert(found, recipe.name .. " (learned) is still listed with unlearned recipes on")
	end
end

scenario("Learned and unlearned recipes show together in the client's order", {
	addons = ForeverCore.addons(),
}, function(sim)
	Open(sim, { showUnlearned = true })
	AssertTogether(sim)
end)

scenario("Learned and unlearned recipes show together when sorted", {
	addons = ForeverCore.addons(),
}, function(sim)
	Open(sim, { showUnlearned = true, sortMode = "skill", unlearnedSortMode = "newest" })
	AssertTogether(sim)
end)

scenario("Turning List unlearned recipes on with the window open keeps the learned recipes", {
	addons = ForeverCore.addons(),
}, function(sim)
	Open(sim, {})
	sim.run(function()
		sim.G.Settings.SetValue("SkillUpForever_showUnlearned", true)
	end)
	sim:tick(0.3)
	AssertTogether(sim)
end)
