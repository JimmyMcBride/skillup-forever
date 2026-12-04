-- luacheck: read globals scenario ADDON
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

guarded(
	"Native Create All smelts the batch after visiting the route",
	{ addons = ForeverCore.addons() },
	function(sim, probe)
		local G = sim.G
		sim.world.professions = {
			{
				skillLineID = 186,
				name = "Mining",
				skill = 1,
				max = 75,
				categories = { { id = 1, name = "Smelting" } },
				recipes = {
					{ id = 2657, name = "Smelt Copper", category = 1, itemID = 2840, reagents = { { 2770, 1 } } },
				},
			},
		}
		local recipeInfo = sim.impl["C_TradeSkillUI.GetRecipeInfo"]
		sim.impl["C_TradeSkillUI.GetRecipeInfo"] = function(recipeID)
			local info = recipeInfo(recipeID)
			if info and recipeID == 2657 then
				info.canCreateMultiple = true
			end
			return info
		end
		sim:login()
		local count = sim.impl["C_Item.GetItemCount"]
		sim.impl["C_Item.GetItemCount"] = function(itemID, ...)
			if itemID == 2770 then
				return 5
			end
			return count(itemID, ...)
		end
		local crafted
		sim.impl["C_TradeSkillUI.CraftRecipe"] = function(recipeID, quantity)
			assert(recipeID == 2657 and sim.taint.current == nil, "Smelt Copper is crafted securely")
			crafted = quantity
		end
		local frame = sim:openProfessions(186)
		sim:tick(0.3)
		sim:input(function()
			G.ForeverCore.ProfessionTabs.Select("skillup")
			G.ForeverCore.ProfessionTabs.ShowNative()
		end)
		sim:tick(0.3)
		local page = frame.CraftingPage
		assert(page.CreateAllButton:IsVisible() and page.CreateAllButton:IsEnabled(), "native Create All is available")
		probe("smelt copper batch", function()
			sim:click(page.CreateAllButton)
		end)
		assert(crafted == 5, "Create All smelts the five available copper ore")
		sim:closeProfessions()
	end
)
