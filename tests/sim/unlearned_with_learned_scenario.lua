-- luacheck: read globals scenario ADDON Sim
-- #1099: a player reported that turning List unlearned recipes on hid their learned recipes. The overlay lists the
-- client's learned rows first, in the client's categories, and the bundled unlearned recipes after them, as 1.15.8
-- did; these cases hold that with several categories, more unlearned recipes than fit on screen, and the setting
-- turned on while the window is open.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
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
	local frame = sim:openProfessions(164)
	sim:tick(0.3)
	return frame
end

-- SkillUp's lines and headings over the client's list that are on screen, top to bottom.
local function Drawn(recipeList)
	local out = {}
	local function Walk(frame)
		for _, child in ipairs({ frame:GetChildren() }) do
			if child ~= recipeList.ScrollBox and child ~= recipeList.ScrollBar then
				local text = child.Text or child.Label
				if text and text.GetText and child:IsVisible() and text:GetText() then
					local _, top = child:GetCenter()
					out[#out + 1] = { text = text:GetText(), top = top or 0, line = child.click ~= nil }
				end
				Walk(child)
			end
		end
	end
	Walk(recipeList)
	table.sort(out, function(a, b)
		return a.top > b.top
	end)
	return out
end

local function Index(drawn, text)
	for index, item in ipairs(drawn) do
		if item.text == text or item.text:find(text .. " (", 1, true) == 1 then
			return index
		end
	end
end

local function AssertTogether(sim, recipeList)
	local drawn = Drawn(recipeList)
	local unlearnedAt = Index(drawn, sim.G.PROFESSIONS_CATEGORY_UNLEARNED)
	assert(unlearnedAt, "the Unlearned heading is drawn")
	assert(#drawn > unlearnedAt, "unlearned recipes are listed under it")
	for _, recipe in ipairs(LEARNED) do
		local at = Index(drawn, recipe.name)
		assert(at, recipe.name .. " (learned) is on screen with unlearned recipes listed")
		assert(at < unlearnedAt, recipe.name .. " is above the Unlearned heading")
	end
end

guarded("Learned and unlearned recipes show together in the client's order", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = Open(sim, { showUnlearned = true })
	AssertTogether(sim, frame.CraftingPage.RecipeList)
end)

guarded("Learned and unlearned recipes show together when sorted", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = Open(sim, { showUnlearned = true, sortMode = "skill", unlearnedSortMode = "newest" })
	AssertTogether(sim, frame.CraftingPage.RecipeList)
end)

guarded("Turning List unlearned recipes on with the window open keeps the learned recipes", {
	addons = ForeverCore.addons(),
}, function(sim)
	local frame = Open(sim, {})
	sim.G.Settings.SetValue("SkillUpForever_showUnlearned", true)
	sim:tick(0.3)
	AssertTogether(sim, frame.CraftingPage.RecipeList)
end)
