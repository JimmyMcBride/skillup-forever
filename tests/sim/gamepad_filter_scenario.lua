-- luacheck: read globals scenario ADDON
-- #454: Blizzard's Filter menu is opened by the client's own gamepad footer. Entries SkillUp adds to it are written
-- by addon code, so the client would build the menu under SkillUp's taint and the gamepad frame manager's next
-- protected call would be refused. With the gamepad interface on SkillUp's section adds nothing; with it off the same
-- section shows SkillUp's options. It is registered once, at login, so an interface change writes nothing.
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

guarded("the gamepad interface leaves Blizzard's Filter menu to the game", {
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
	G.SpellCanTargetItem = G.SpellCanTargetItem or function()
		return false
	end
	G.SpellStopTargeting = G.SpellStopTargeting or function() end
	sim:loadBlizzard("Blizzard_FrameXML/SecureTemplates.lua")
	sim:loadBlizzard("Blizzard_FrameXML/SecureTemplates.xml")
	sim:setGamepad(true)
	assert(G.InputUtil.IsGamepadUIEnabled(), "the gamepad interface is on")

	-- Every menu tag SkillUp modifies, and the section it adds there.
	local registered, section = {}, nil
	local modifyMenu = G.Menu.ModifyMenu
	G.Menu.ModifyMenu = function(tag, callback)
		registered[#registered + 1] = tag
		section = callback
		return modifyMenu(tag, callback)
	end

	-- How many entries SkillUp's section adds to a Filter menu built now.
	local function Added()
		local added = 0
		local description = setmetatable({}, {
			__index = function()
				return function()
					added = added + 1
					return { CreateRadio = function() end }
				end
			end,
		})
		sim.run(function()
			section(G.ProfessionsFrame.CraftingPage.RecipeList.FilterDropdown, description)
		end)
		return added
	end

	sim:login()
	assert(#registered == 1 and registered[1] == "MENU_PROFESSIONS_FILTER", "one section, on the Filter menu")
	sim:openProfessions(185)
	assert(Added() == 0, "with the gamepad interface on, the section adds nothing")

	-- The client's own press on the Filter dropdown, opening then closing Blizzard's menu.
	local dropdown = G.ProfessionsFrame.CraftingPage.RecipeList.FilterDropdown
	local function Press()
		for _ = 1, 2 do
			sim:input(function()
				dropdown:SetMenuOpen(not dropdown:IsMenuOpen())
			end)
			sim:advance(0.1)
		end
	end
	Press()

	-- With the interface off the same section shows SkillUp's options, without registering again.
	sim:setGamepad(false)
	assert(not G.InputUtil.IsGamepadUIEnabled(), "the gamepad interface is off")
	assert(Added() > 0, "with mouse and keyboard the section shows SkillUp's options")

	-- Turning it back on empties the section, so a gamepad filter press builds Blizzard's own menu.
	sim:setGamepad(true)
	assert(#registered == 1, "the interface changes register nothing new")
	assert(Added() == 0, "the section is empty again")
	Press()
	sim:closeProfessions()
	sim:expectNoErrors(ADDON)
end)
