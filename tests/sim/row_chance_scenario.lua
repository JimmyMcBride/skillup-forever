-- luacheck: read globals scenario ADDON
-- Core flow: each learned recipe row in the client's own list carries SkillUp's skill-up chance, in the colour of
-- its difficulty at the player's skill (orange, yellow, green, grey). The numbers and colours are what players read to
-- pick what to craft, so a change to how rows are decorated, sorted or recycled must keep them.
local ForeverCore = dofile("tests/forever_core.lua")

local RECIPES = {
	{ id = 2547, name = "Redridge Goulash", itemID = 1082, difficulty = "optimal", reagent = 1015 },
	{ id = 3371, name = "Blood Sausage", itemID = 3220, difficulty = "medium", reagent = 3173 },
	{ id = 2541, name = "Coyote Steak", itemID = 2684, difficulty = "easy", reagent = 2673 },
	{ id = 6412, name = "Kaldorei Spider Kabob", itemID = 5472, difficulty = "trivial", reagent = 5465 },
}

-- The row text SkillUp draws beside the recipe name: a shown FontString on the row that is not the client's own.
local function RowText(row)
	for _, region in ipairs({ row.frame:GetRegions() }) do
		if
			region ~= row.frame.Label
			and region ~= row.frame.Count
			and region.GetText
			and region:IsShown()
			and (region:GetText() or ""):find("%%")
		then
			return region
		end
	end
end

scenario(
	"recipe rows show their skill-up chance in the difficulty colour",
	{ addons = ForeverCore.addons() },
	function(sim)
		local recipes = {}
		for index, recipe in ipairs(RECIPES) do
			recipes[index] = {
				id = recipe.id,
				name = recipe.name,
				category = 1,
				itemID = recipe.itemID,
				difficulty = recipe.difficulty,
				reagents = { { recipe.reagent, 1 } },
			}
		end
		sim.world.professions = {
			{
				skillLineID = 185,
				name = "Cooking",
				skill = 120,
				max = 225,
				categories = { { id = 1, name = "Food" } },
				recipes = recipes,
			},
		}
		local getInfo = sim.impl["C_TradeSkillUI.GetRecipeInfo"]
		sim.impl["C_TradeSkillUI.GetRecipeInfo"] = function(...)
			local info = getInfo(...)
			if info then
				info.canSkillUp = info.relativeDifficulty < 3
			end
			return info
		end
		sim:login({ savedVariables = { SkillUpForeverDB = { showRowText = true, showSkill = false } } })
		sim:openProfessions(185)
		sim:advance(0.2)
		-- Chance at skill 120, then the colour the client's difficulty colours give it.
		local EXPECTED = {
			["Redridge Goulash"] = { "100%", 1, 0.5, 0.25 },
			["Blood Sausage"] = { "50%", 1, 1, 0 },
			["Coyote Steak"] = { "25%", 0.25, 0.75, 0.25 },
			["Kaldorei Spider Kabob"] = { "0%", 0.5, 0.5, 0.5 },
		}
		local checked = 0
		for _, row in ipairs(sim:recipeRows()) do
			local name = row.recipeInfo.name
			local want = EXPECTED[name]
			local text = RowText(row)
			assert(text, name .. " shows SkillUp's chance text")
			assert(text:GetText() == want[1], ("%s shows %s, not %s"):format(name, want[1], tostring(text:GetText())))
			local r, g, b = text:GetTextColor()
			assert(
				math.abs(r - want[2]) < 0.01 and math.abs(g - want[3]) < 0.01 and math.abs(b - want[4]) < 0.01,
				("%s is drawn in the wrong colour: %.2f %.2f %.2f"):format(name, r, g, b)
			)
			checked = checked + 1
		end
		assert(checked == #RECIPES, "every recipe row was checked")
		sim:expectNoErrors(ADDON)
	end
)
