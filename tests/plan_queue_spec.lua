local Client = dofile("tests/client.lua")
local equal = Client.equal
local SKILL, RECIPE, REAGENT = 197, 12345, 2589
local UNREACHABLE = 12346

local function Fixture(tracked)
	local c = Client.load({
		boot = false,
		saved = { routeTargets = { [SKILL] = 10 }, trackedProfessions = tracked and { [SKILL] = true } or {} },
		auctionator = true,
		data = {
			RecipeData = {
				[RECIPE] = { skillLine = SKILL, reagents = { { itemID = REAGENT, quantity = 1 } } },
				[UNREACHABLE] = { skillLine = SKILL, reagents = {} },
			},
			Thresholds = { [RECIPE] = { 1, 25, 30, 35 } },
			VendorPrices = { [REAGENT] = 5 },
		},
	})
	c.professions[1] = { name = "Tailoring", id = SKILL, rank = 1, max = 75 }
	c.known[RECIPE] = true
	c.items[REAGENT] = { name = "Linen Cloth" }
	c.Boot()
	c.Fire("PLAYER_ENTERING_WORLD")
	local function Frame()
		c.Advance(0)
		for _, frame in ipairs(c.frames) do
			local update = frame:GetScript("OnUpdate")
			if update and frame:IsShown() then
				update(frame, 1 / 60)
			end
		end
	end
	return c, Frame
end

local failures = {}
local function Case(name, test)
	local ok, message = pcall(test)
	if not ok then
		failures[#failures + 1] = name .. ": " .. message
	end
end

Case("R1 committed route", function()
	local c, frame = Fixture(true)
	local ns = c.ns
	local committed = ns.PlanRoute(ns.RouteProfessions()[SKILL])
	ns.Changed("bags")
	local routes, pending = ns.TrackedNeeds()
	equal(routes[1] and routes[1].plan, committed, "the tracked route remains visible after a bag change")
	equal(pending, true, "its refresh is pending")
	frame()
	committed = assert(ns.TrackedPlan(ns.RouteProfessions()[SKILL]))
	c.professions[1].rank = 2
	ns.Changed("skill")
	routes, pending = ns.TrackedNeeds()
	equal(routes[1] and routes[1].plan, committed, "skill-ups keep the previous route visible")
	equal(pending, true, "the route is refreshing after the skill-up")
	frame()
	routes, pending = ns.TrackedNeeds()
	equal(routes[1].plan.profession.base, 2, "the completed route reflects the skill-up")
	equal(pending, false, "the completed route is ready")
end)

Case("R2 failed slice", function()
	local c, frame = Fixture(false)
	local ns = c.ns
	c.allowErrors = true
	-- The game accepts a coroutine as the first debugstack argument.
	c.G.debugstack = function(thread)
		return type(thread) == "thread" and debug.traceback(thread) or debug.traceback()
	end
	local attempts, ready = 0, 0
	local read = c.G.C_TradeSkillUI.GetRecipeSchematic
	local function BrokenSchematic()
		attempts = attempts + 1
		error("broken schematic")
	end
	c.G.C_TradeSkillUI.GetRecipeSchematic = BrokenSchematic
	ns.WhenStaleObserver("auctionSearch", function()
		ready = ready + 1
		ns.TrackedPlan(ns.RouteProfessions()[SKILL])
	end)
	ns.TrackedPlan(ns.RouteProfessions()[SKILL])
	frame()
	equal(ready, 1, "failure publishes planReady")
	local journal = ns.core.CaughtErrors()[1]
	assert(
		journal and journal.stack and journal.stack:find("Integrations/Prices.lua", 1, true),
		"original stack is recorded: " .. tostring(journal and journal.stack)
	)
	for _ = 1, 3 do
		ns.TrackedPlan(ns.RouteProfessions()[SKILL])
		frame()
	end
	equal(attempts, 1, "the same inputs do not retry a failed plan")
	equal(ns.RoutePlansPending(), false, "a failed plan is settled")
	c.G.C_TradeSkillUI.GetRecipeSchematic = read
	ns.Changed("bags")
	ns.TrackedPlan(ns.RouteProfessions()[SKILL])
	frame()
	assert(ns.TrackedPlan(ns.RouteProfessions()[SKILL]), "changed inputs can be retried")
end)

for _, change in ipairs({ "bags", "prices" }) do
	Case("R3 untracked request during " .. change, function()
		local c, frame = Fixture(false)
		local ns = c.ns
		local ready
		ns.WhenStaleObserver("auctionSearch", function()
			ready = ns.TrackedPlan(ns.RouteProfessions()[SKILL])
		end)
		local now = 0
		c.G.debugprofilestop = function()
			now = now + 3
			return now
		end
		equal(ns.TrackedPlan(ns.RouteProfessions()[SKILL]), nil, "an untracked route is requested by a view")
		frame()
		equal(ns.RoutePlansPending(), true, "work has started and yielded")
		local invalidated = false
		ns.WhenStaleObserver(change, function()
			invalidated = true
		end)
		if change == "bags" then
			ns.Have(REAGENT)
			c.bags[REAGENT] = 1
			c.Fire("BAG_UPDATE_DELAYED")
		else
			c.npc = { id = 42, name = "Merchant" }
			c.merchant = { { itemID = REAGENT, price = 3, stackCount = 1 } }
			c.Fire("MERCHANT_SHOW")
		end
		assert(invalidated, "the event invalidates the suspended work")
		c.G.debugprofilestop = function()
			return 0
		end
		frame()
		assert(ready and ready.reached == 10, "the existing request completes and redraws its view")
	end)
end

Case("E1 complete public shopping read", function()
	local c = Fixture(true)
	c.ns.TrackedNeeds()
	equal(c.ns.RoutePlansPending(), true, "the first tracked route is still queued")
	local entries = c.G.SkillUpForever.API.ShoppingList(SKILL)
	equal(#entries, 1, "the public read finishes the queued route")
	equal(entries[1].items[1].itemID, REAGENT, "the public list contains the planned reagent")
end)

Case("cold plan reads only candidate schematics", function()
	local c = Fixture(false)
	local read = c.G.C_TradeSkillUI.GetRecipeSchematic
	local unrelatedReads = 0
	c.G.C_TradeSkillUI.GetRecipeSchematic = function(recipeID)
		if recipeID == UNREACHABLE then
			unrelatedReads = unrelatedReads + 1
		end
		return read(recipeID)
	end
	assert(c.ns.PlanRoute(c.ns.RouteProfessions()[SKILL]).reached == 10, "the route reaches its target")
	equal(unrelatedReads, 0, "planning does not read an unrelated schematic to index its prices")
end)

assert(#failures == 0, table.concat(failures, "\n"))
Client.report("plan_queue_spec")
