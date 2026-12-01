-- luacheck: read globals scenario ADDON
local guarded = dofile("tests/sim/guarded_scenario.lua")(scenario, ADDON)
local ForeverCore = dofile("tests/forever_core.lua")

guarded(
	"client state after migrated login and gamepad profession tabs",
	{ addons = ForeverCore.addons() },
	function(sim)
		sim.world.professions = {
			{
				skillLineID = 164,
				name = "Blacksmithing",
				skill = 30,
				max = 75,
				recipes = { { id = 2660, name = "Rough Sharpening Stone", itemID = 2862 } },
			},
		}
		sim:setGamepad(true)
		sim:login({
			savedVariables = {
				SkillUpForeverDB = {
					showReagentTooltip = false,
					minimapButtonHidden = true,
					minimapButtonAngle = 42,
					rowCost = "off",
					priceDays = {},
					latestPrice = {},
					scanAuctions = true,
					tracked = {},
					auctions = {},
					gatherFree = true,
					companionHints = {},
					suggestFamily = true,
					familyDismissed = {},
					familyLinks = {},
					showTooltips = false,
					showCost = false,
					showSupplyTab = true,
					showProfessionTabs = false,
					auctionSearch = false,
				},
			},
		})
		assert(sim.G.InputUtil.IsGamepadUIEnabled())
		assert(sim.G.SkillUpForeverDB.rowCost == "skillup")
		assert(sim.G.SkillUpForeverDB.showTooltips == nil)
		local G = sim.G
		local settingsCalls = 0
		sim.impl["C_SettingsUtil.OpenSettingsPanel"] = function(categoryID)
			assert(categoryID, "the native opener received SkillUp's category")
			settingsCalls = settingsCalls + 1
		end
		sim:slash("/skillup")
		assert(settingsCalls == 1, "the slash command requested the native settings panel")
		sim.run(function()
			for _, name in ipairs({ "showRouteTab", "showGearTab", "showBuffsTab" }) do
				G.Settings.SetValue("SkillUpForever_" .. name, true)
			end
		end)
		for _, suffix in ipairs({ "help", "report", "issue", "export", "audit", "trainers", "skipped", "unskip" }) do
			sim:slash("/skillup " .. suffix)
		end
		sim:slash("/skillup shopping")
		local shopping = assert(G.SkillUpForeverShoppingList)
		assert(shopping:IsShown(), "the shopping command opened the list")
		sim:exerciseWidgets({ ADDON })
		shopping:Hide()

		local ns
		for _, entry in ipairs(sim.loader.addons) do
			if entry.name == ADDON then
				ns = entry.ns
			end
		end
		assert(ns, "SkillUp loaded")
		sim:openProfessions()
		sim:selectProfessionTabs()
		local side = assert(ns.Pages.SideTab(), "SkillUp's side tab is available")
		sim:input(function()
			sim.widgets.dispatch(side, "OnMouseUp", "LeftButton", true)
		end)
		for _, page in ipairs({ "route", "gear", "buffs" }) do
			local tab = assert(ns.Pages.BottomTab(page), page)
			assert(tab:IsVisible(), "the " .. page .. " tab is visible")
			sim:click(tab)
			sim:exerciseWidgets({ ADDON })
		end
		sim:closeProfessions()
		sim.impl["C_Trainer.GetTrainerType"] = function()
			return G.Enum.TrainerType.Tradeskills
		end
		sim.impl["C_TooltipInfo.GetTrainerService"] = function()
			return { id = 2660, lines = {} }
		end
		G.GetNumTrainerServices = function()
			return 1
		end
		G.GetTrainerServiceInfo = function()
			return "Rough Sharpening Stone", "available", 135249, 1, ""
		end
		G.GetTrainerServiceCost = function()
			return 10
		end
		G.GetTrainerServiceSkillReq = function()
			return "Blacksmithing", 1
		end
		G.GetTrainerTradeskillRankValues = function()
			return 30, 75, 0
		end
		local trainer = assert(sim:openTrainer(), "Blizzard's trainer opens")
		local decorated
		trainer.ScrollBox:ForEachFrame(function(button)
			for _, region in ipairs({ button:GetRegions() }) do
				local state = sim.widgets.state[region]
				if state.creator == ADDON and region:IsObjectType("FontString") and region:IsShown() then
					decorated = true
				end
			end
		end)
		assert(decorated, "SkillUp drew the overlay on a native trainer row")
		sim:closeTrainer()
	end
)

scenario("the state guard catches overwritten slots and their secure readers", { addon = false }, function(sim)
	local Watch = dofile("tests/sim/state_guard.lua")
	assert(sim.run(function()
		sim.G.EventRegistry:RegisterCallback("Tooltip.OnHidden", function() end)
	end))
	local guard = Watch(sim, ADDON)
	assert(sim:runAs(
		ADDON,
		[[
		rawset(UIParent, "GuardRaw", true)
		GameTooltip.GuardField = true
		EventRegistry.executingEvents.GuardForeignEvent = true
		EventRegistry:RegisterCallback("Tooltip.OnHidden", function() end)
		ItemButtonUtil.TriggerEvent("ItemContextChanged")
		_G.GuardGlobal = true
	]]
	))
	local function secure(code)
		return sim.run(assert(sim.templates.compile(code, "Blizzard_SimGuard/Probe.lua")))
	end
	guard.probe("synthetic secure field reader", function()
		assert(secure([[assert(UIParent.GuardRaw)]]))
	end)
	guard.probe("synthetic secure global reader", function()
		assert(secure([[assert(GuardGlobal)]]))
	end)
	assert(secure([[UIParent.GuardRaw = nil]]))
	local _, reads, violations = guard.stop()
	assert(#reads == 2, table.concat(reads, "\n"))
	local report = table.concat(violations, "\n")
	for _, key in ipairs({
		"GuardRaw",
		"GuardField",
		"GuardGlobal",
		"GuardForeignEvent",
		"EventRegistry.callbackTables.2.Tooltip.OnHidden",
		"ItemButtonUtilRegistry.executingEvents",
	}) do
		assert(report:find(key, 1, true), "the guard missed " .. key)
	end
	assert(sim.G.UIParent.GuardRaw == nil, "the secure clear did not erase the observed write")
end)
