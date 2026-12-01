local M = {}

-- The native item-context registry is local to ItemUtil.lua. Read its upvalue for an exact identity check.
function M.itemContextRegistry(sim)
	local trigger = sim.G.ItemButtonUtil.TriggerEvent
	local index = 1
	while true do
		local name, value = debug.getupvalue(trigger, index)
		assert(name, "the native item-context registry should be captured by TriggerEvent")
		if name == "ItemButtonUtilRegistry" then
			return value
		end
		index = index + 1
	end
end

function M.prepare(sim)
	sim:loadBlizzard("Blizzard_TokenUI:Camelot/Blizzard_TokenUI")
	sim:loadBlizzard("Blizzard_UIPanels_Game:BankFrame|TradeFrame")
	sim:loadBlizzard("Blizzard_MailFrame")
	sim.G.SetCVar("combinedBags", "1")
end

function M.bag(sim, probe)
	probe = probe or function(_, action)
		action()
	end
	local G = sim.G
	local uses = {}
	sim.impl["C_TooltipInfo.GetBagItem"] = function(bag, slot)
		local itemID = G.C_Container.GetContainerItemID(bag, slot)
		return itemID and sim.impl["C_TooltipInfo.GetItemByID"](itemID) or nil
	end
	sim.impl["C_Container.UseContainerItem"] = function(bag, slot)
		assert(bag == 0 and sim.taint.current == nil, "backpack item use runs securely")
		uses[#uses + 1] = slot
	end
	local items = {
		{ id = 20752, name = "Formula: Minor Mana Oil", label = "formula" },
		{ id = 2459, name = "Swiftness Potion", label = "potion" },
	}
	for slot, item in ipairs(items) do
		sim.items[item.id] = sim.items[item.id] or { name = item.name }
		sim:putInBag(0, slot, item.id)
	end
	sim:input(G.OpenAllBags)
	sim:advance(0.1)
	local buttons = {}
	for _, button in G.ContainerFrameCombinedBags:EnumerateValidItems() do
		if button:GetBagID() == 0 then
			buttons[button:GetID()] = button
		end
	end
	for slot, item in ipairs(items) do
		local button = assert(buttons[slot], "the combined frame has backpack slot " .. slot)
		assert(G.C_Container.GetContainerItemID(0, slot) == item.id, "the backpack contains the expected item")
		probe(item.label .. " hover", function()
			sim:hover(button)
		end)
		assert(
			G.GameTooltip:IsShown() and G.GameTooltip:IsOwned(button),
			"Blizzard drew the " .. item.label .. " tooltip"
		)
		probe(item.label .. " right-click", function()
			sim:input(function()
				button:Click("RightButton")
			end)
		end)
		sim:advance(0.05)
	end
	sim:leave()
	assert(#sim.errors == 0, getmetatable(sim).describe(sim.errors))
	assert(table.concat(uses, ",") == "1,2", "right-click used the formula and potion")
end

function M.bank(sim, probe)
	probe = probe or function(_, action)
		action()
	end
	local G = sim.G
	local character = G.Enum.BankType.Character
	local previousErrors = #sim.errors
	local purchases = 0
	sim.impl["C_Bank.AreAnyBankTypesViewable"] = function()
		return true
	end
	sim.impl["C_Bank.CanViewBank"] = function(bankType)
		return bankType == character
	end
	sim.impl["C_Bank.FetchMaxNumBankTabs"] = function()
		return 1
	end
	sim.impl["C_Bank.FetchNumPurchasedBankTabs"] = function()
		return purchases
	end
	sim.impl["C_Bank.FetchPurchasedBankTabData"] = function()
		return {}
	end
	sim.impl["C_Bank.FetchNextPurchasableBankTabData"] = function(bankType)
		if bankType == character and purchases == 0 then
			return { tabCost = 0 }
		end
	end
	sim.impl["C_Bank.PurchaseBankTab"] = function(bankType)
		assert(bankType == character, "the free tab belongs to the character bank")
		assert(sim.taint.current == nil, "the native purchase must execute securely")
		purchases = purchases + 1
	end

	probe("bank open", function()
		sim.events.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", G.Enum.PlayerInteractionType.Banker)
	end)
	sim:advance(0.05)
	local err = sim.errors[previousErrors + 1]
	assert(not err, getmetatable(sim).describe(sim.errors))
	assert(G.BankFrame:IsShown(), "the native bank opened")
	assert(purchases == 1, "opening the bank must buy its free first tab exactly once")
end

return M
