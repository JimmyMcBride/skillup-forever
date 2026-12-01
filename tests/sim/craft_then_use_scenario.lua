-- luacheck: read globals scenario ADDON Sim
-- #350, #1062, #972: clicking a native recipe row with SkillUp active preserves crafting and bag item use.
local ForeverCore = dofile("tests/forever_core.lua")

scenario("after a recipe-row click, Create crafts and a bag item is usable", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	local POTION = 2459
	local FORMULA = 20752
	sim.items[POTION] = { name = "Swiftness Potion", lines = { "Use: Increases run speed." } }
	sim.items[FORMULA] = {
		name = "Formula: Minor Mana Oil",
		lines = { "Use: Teaches you how to make Minor Mana Oil." },
	}
	sim:loadBlizzard("Blizzard_TokenUI:Camelot/Blizzard_TokenUI")
	sim:loadBlizzard("Blizzard_UIPanels_Game:BankFrame|TradeFrame")
	sim:loadBlizzard("Blizzard_MailFrame")
	sim:loadBlizzard("Blizzard_FrameXML/Mainline/StackSplitFrame.lua")
	sim:loadBlizzard("Blizzard_FrameXML/Camelot/StackSplitFrame.xml")
	G.SetCVar("combinedBags", "1")
	local recipes = {}
	for index = 1, 6 do
		recipes[index] = {
			id = 99100 + index,
			name = "Test Food " .. index,
			category = 1,
			itemID = 2680 + index,
			reagents = { { 2672, 1 } },
		}
	end
	sim.world.professions = {
		{
			skillLineID = 185,
			name = "Cooking",
			skill = 50,
			max = 75,
			categories = { { id = 1, name = "Food" } },
			recipes = recipes,
		},
	}
	sim:login()
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")

	-- The shared sim refuses CraftRecipe from tainted code at any time (cjber/skillup-forever#313). On this path the
	-- live client crafts: after a click on a native recipe row, whose selection reads SkillUp's node data, a hardware
	-- Create crafted Light Armor Kit and Basic Campfire Kit with no blocked action (in-game checks on #845). The
	-- override follows that evidence until the shared rule is narrowed (cjber/forever-core#859).
	sim.restrictionOverrides["C_TradeSkillUI.CraftRecipe"] = nil
	local crafted = {}
	sim.impl["C_TradeSkillUI.CraftRecipe"] = function(recipeID)
		crafted[#crafted + 1] = recipeID
	end
	sim.impl["C_TradeSkillUI.GetCraftableCount"] = function()
		return 5
	end
	-- Five of the one reagent every test recipe uses are in the bags.
	local itemCount = sim.impl["C_Item.GetItemCount"]
	sim.impl["C_Item.GetItemCount"] = function(itemID, ...)
		if itemID == 2672 then
			return 5
		end
		return itemCount and itemCount(itemID, ...) or 0
	end
	local frame = sim:openProfessions(185)
	sim:advance(0.2)
	local page = frame.CraftingPage
	local first = page.SchematicForm:GetRecipeInfo()
	local target
	for _, row in ipairs(sim:recipeRows()) do
		if row.recipeInfo.learned and row.recipeInfo.recipeID ~= (first and first.recipeID) then
			target = row
			break
		end
	end
	assert(target, "a learned recipe other than the selected one")
	sim:click(target.frame, "LeftButton")
	sim:advance(0.3)
	local now = page.SchematicForm:GetRecipeInfo()
	assert(now and now.recipeID == target.recipeInfo.recipeID, "the native click selects the recipe")
	sim:click(page.CreateButton, "LeftButton")
	sim:advance(0.3)
	assert(#crafted == 1 and crafted[1] == target.recipeInfo.recipeID, "the client's Create crafts the recipe")
	sim:closeProfessions()

	-- #1062: the backend does not model learning from items. The reported block happens in the
	-- native bag handler before the backend, at the protected UseContainerItem call.
	sim:putInBag(0, 1, POTION, 1)
	sim:putInBag(0, 2, FORMULA, 1)
	sim.impl["C_TooltipInfo.GetBagItem"] = function(bag, slot)
		local itemID = G.C_Container.GetContainerItemID(bag, slot)
		return itemID and sim.impl["C_TooltipInfo.GetItemByID"](itemID) or nil
	end
	local uses = {}
	sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
		uses[#uses + 1] = { bag = bag, slot = slot, taint = sim.taint.current }
	end
	sim.run(function()
		G.OpenAllBags()
	end)
	sim:advance(0.1)
	local buttons = {}
	for _, button in G.ContainerFrameCombinedBags:EnumerateValidItems() do
		if button:GetBagID() == 0 then
			buttons[button:GetID()] = button
		end
	end
	for slot, itemID in ipairs({ POTION, FORMULA }) do
		local button = assert(buttons[slot], "the combined frame contains backpack slot " .. slot)
		assert(G.C_Container.GetContainerItemID(0, slot) == itemID, "the slot contains the expected item")
		sim:hover(button)
		assert(G.GameTooltip:IsShown(), "Blizzard drew the bag tooltip")
		sim:click(button, "RightButton")
		assert(#sim.errors == 0, Sim.describe(sim.errors))
		assert(#uses == slot, "native right-click must use the item exactly once")
		local use = uses[slot]
		assert(use.bag == 0 and use.slot == slot and use.taint == nil, "the intended slot was used securely")
		sim:leave()
	end
end)
