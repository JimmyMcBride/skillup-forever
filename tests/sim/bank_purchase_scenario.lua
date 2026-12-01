-- luacheck: read globals scenario ADDON
local ForeverCore = dofile("tests/forever_core.lua")

scenario("opening a fresh character bank buys its first tab securely", {
	addons = ForeverCore.addons(),
}, function(sim)
	sim:loadBlizzard("Blizzard_TokenUI:Camelot/Blizzard_TokenUI")
	sim:login()
	sim:event("ADDON_LOADED", "Blizzard_TokenUI")

	-- Exercise the addon's count-change path when bank contents become available.
	local reagent = 2672
	local bankCount = 0
	local reads = 0
	local getItemCount = sim.impl["C_Item.GetItemCount"]
	sim.impl["C_Item.GetItemCount"] = function(itemID, includeBank, ...)
		if itemID == reagent and includeBank then
			reads = reads + 1
			return bankCount
		end
		return getItemCount(itemID, includeBank, ...)
	end
	local ns
	for _, addon in ipairs(sim.loader.addons) do
		if addon.name == ADDON then
			ns = addon.ns
		end
	end
	assert(ns, "the full addon loaded")
	ns.NoteItemCount(reagent)
	local before = reads
	bankCount = 5
	sim:event("BANKFRAME_OPENED")
	assert(reads > before, "SkillUp rechecked its tracked reagent count on bank open")
	dofile("tests/sim/secure_flows.lua").bank(sim)
end)
