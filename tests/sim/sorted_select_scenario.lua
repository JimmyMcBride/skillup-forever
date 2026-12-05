-- luacheck: read globals scenario ADDON
-- #840, #350: under every SkillUp sort the client's own recipe list shows the sorted order, and a left click on a
-- reordered row selects that row's recipe in the crafting page through the client's own row click, with the window
-- left open. The recipes differ in every sort key: bundled range (skill, newest), skill-up chance at skill 120, and
-- auction prices for their reagent and output (cost per skill-up, craft profit).
local ForeverCore = dofile("tests/forever_core.lua")

local RECIPES = {
	{ id = 2547, name = "Redridge Goulash", itemID = 1082, difficulty = "optimal", reagent = 1015 },
	{ id = 2541, name = "Coyote Steak", itemID = 2684, difficulty = "easy", reagent = 2673 },
	{ id = 2545, name = "Cooked Crab Claw", itemID = 2682, difficulty = "optimal", reagent = 2675 },
	{ id = 3371, name = "Blood Sausage", itemID = 3220, difficulty = "medium", reagent = 3173 },
	{ id = 6412, name = "Kaldorei Spider Kabob", itemID = 5472, difficulty = "trivial", reagent = 5465 },
	{ id = 3370, name = "Crocolisk Steak", itemID = 3662, difficulty = "medium", reagent = 2924 },
}

-- The order each sort gives these recipes, worked out from Data/Thresholds.lua and the prices below.
local EXPECTED = {
	-- Range start, lowest first (Coyote Steak's trainer asks more skill than its bundled start).
	skill = {
		"Kaldorei Spider Kabob",
		"Coyote Steak",
		"Blood Sausage",
		"Crocolisk Steak",
		"Cooked Crab Claw",
		"Redridge Goulash",
	},
	newest = {
		"Redridge Goulash",
		"Cooked Crab Claw",
		"Crocolisk Steak",
		"Blood Sausage",
		"Coyote Steak",
		"Kaldorei Spider Kabob",
	},
	-- Orange and yellow-at-start ties (100%) by name, then 50%, 25%, grey.
	chance = {
		"Cooked Crab Claw",
		"Crocolisk Steak",
		"Redridge Goulash",
		"Blood Sausage",
		"Coyote Steak",
		"Kaldorei Spider Kabob",
	},
	-- Net cost over chance, lowest first; a grey recipe gains no skill and goes last.
	cost = {
		"Coyote Steak",
		"Blood Sausage",
		"Crocolisk Steak",
		"Redridge Goulash",
		"Cooked Crab Claw",
		"Kaldorei Spider Kabob",
	},
	-- Reagent cost less output value, lowest (most profit) first.
	profit = {
		"Blood Sausage",
		"Coyote Steak",
		"Crocolisk Steak",
		"Redridge Goulash",
		"Cooked Crab Claw",
		"Kaldorei Spider Kabob",
	},
}

local function Names(rows)
	local names = {}
	for index, row in ipairs(rows) do
		names[index] = row.recipeInfo.name
	end
	return names
end

for _, mode in ipairs({ "skill", "newest", "chance", "cost", "profit" }) do
	scenario(
		"a left click on a reordered row selects its recipe under the " .. mode .. " sort",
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
			-- The client says whether a learned recipe still gives skill-ups; the simulator leaves it false.
			local getInfo = sim.impl["C_TradeSkillUI.GetRecipeInfo"]
			sim.impl["C_TradeSkillUI.GetRecipeInfo"] = function(...)
				local info = getInfo(...)
				if info then
					info.canSkillUp = info.relativeDifficulty < 3
				end
				return info
			end
			sim:runAs(
				"NaowhForever",
				[[
				NaowhForever = { AuctionPrice = function(itemID)
					local prices = { [1015] = 40, [2673] = 10, [2675] = 30, [3173] = 20, [5465] = 5, [2924] = 50,
						[1082] = 100, [2684] = 300, [2682] = 50, [3220] = 400, [5472] = 10, [3662] = 200 }
					return prices[itemID], GetServerTime()
				end }
			]]
			)
			sim:login({
				savedVariables = {
					SkillUpForeverDB = { sortMode = "blizzard", priceSource = "naowh", craftValue = "auction" },
				},
			})
			-- The Forever client's answer to OpenRecipe in an open window, recorded in game (#840): it closes the
			-- trade skill, then answers with the base and child skill lines, and the window stays closed.
			local opened = {}
			sim.impl["C_TradeSkillUI.OpenRecipe"] = function(recipeID)
				opened[#opened + 1] = recipeID
				sim:closeProfessions()
				sim.events.fire("OPEN_RECIPE_RESPONSE", recipeID, 185, 2939)
			end
			local frame = sim:openProfessions(185)
			sim:advance(0.2)
			local native = Names(sim:recipeRows())
			sim.run(function()
				sim.G.Settings.SetValue("SkillUpForever_sortMode", mode)
			end)
			sim:advance(0.2)

			local rows = sim:recipeRows()
			local shown, expected = Names(rows), EXPECTED[mode]
			assert(
				table.concat(shown, ", ") == table.concat(expected, ", "),
				("the list shows the %s order: %s"):format(mode, table.concat(shown, ", "))
			)
			local page = frame.CraftingPage
			local first = page.SchematicForm:GetRecipeInfo()
			-- A row the sort moved, so a click that selected by the client's own position would pick another recipe.
			local target
			for index, row in ipairs(rows) do
				if native[index] ~= row.recipeInfo.name and row.recipeInfo.recipeID ~= (first and first.recipeID) then
					target = row
					break
				end
			end
			assert(target, "the sort moved a recipe other than the selected one")
			sim:click(target.frame, "LeftButton")
			sim:advance(0.5)
			assert(#opened == 0, "the click never asks the client to open the recipe")
			assert(frame:IsShown(), "the Professions window stays open")
			local now = page.SchematicForm:GetRecipeInfo()
			assert(
				now and now.recipeID == target.recipeInfo.recipeID,
				("the clicked recipe %s is selected, not %s"):format(target.recipeInfo.name, tostring(now and now.name))
			)
			sim:closeProfessions()
			sim:expectNoErrors(ADDON)
		end
	)
end
