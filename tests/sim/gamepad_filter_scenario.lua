-- luacheck: read globals scenario ADDON
-- #454: opening Blizzard's Filter menu must leave gamepad focus secure.
local ForeverCore = dofile("tests/forever_core.lua")

scenario("the gamepad interface leaves Blizzard's Filter menu to the game", {
	addons = ForeverCore.addons(),
}, function(sim)
	local G = sim.G
	sim.world.professions = {
		{
			skillLineID = 185,
			name = "Cooking",
			skill = 185,
			max = 300,
			recipes = {
				{ id = 2538, name = "Charred Wolf Meat", learned = true },
			},
		},
	}
	sim:setGamepad(true)
	assert(G.InputUtil.IsGamepadUIEnabled(), "the gamepad interface is on")

	-- Every menu tag SkillUp modifies, and every time it withdraws one.
	local registered = {}
	local modifyMenu = G.Menu.ModifyMenu
	G.Menu.ModifyMenu = function(tag, callback)
		registered[#registered + 1] = tag
		return modifyMenu(tag, callback)
	end

	sim:login()
	sim:openProfessions(185)
	assert(
		#registered == 0,
		"with the gamepad interface on, no Blizzard menu is modified: " .. table.concat(registered, ", ")
	)

	-- Mouse input and transitions also leave the menu alone.
	sim:setGamepad(false)
	assert(not G.InputUtil.IsGamepadUIEnabled(), "the gamepad interface is off")
	assert(#registered == 0, "mouse input also leaves the menu to Blizzard")

	sim:setGamepad(true)
	assert(#registered == 0, "switching back registers nothing")

	sim:closeProfessions()
	sim:expectNoErrors(ADDON)
end)
