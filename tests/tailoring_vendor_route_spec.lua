-- #1110: a merchant quote and a late auction pattern work with or without catalogue addons.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local TAILORING, LINEN_BOLT = 197, 2963
local BLUE_ROBE, BLUE_PATTERN, MERCHANT, QUOTE = 7633, 6272, 1250, 250
local RUNE_SHOULDERS, RUNE_PATTERN = 18449, 14504
local materials = { 2589, 2592, 4306, 4338, 14047, 2996, 2997, 4305, 4339, 14048, 8170, 14227 }

local function Training(plan, recipeID)
	for _, step in ipairs(plan.training) do
		if step.recipeID == recipeID then
			return step
		end
	end
	error("missing training for recipe " .. recipeID)
end

for _, integrated in ipairs({ false, true }) do
	local scenario = integrated and "with catalogue addons" or "without catalogue addons"
	local c = Client.load({
		saved = { routeTargets = { [TAILORING] = 300 }, valueGathered = false, gatheredValueSeen = true },
		questie = integrated and {
			items = { [BLUE_PATTERN] = { vendors = { MERCHANT }, teaches = BLUE_ROBE } },
			npcs = { [MERCHANT] = { name = "Pattern Merchant", side = "A" } },
		} or nil,
		atlasLoot = integrated and {
			recipes = {
				[BLUE_PATTERN] = { TAILORING, 45, BLUE_ROBE },
				[RUNE_PATTERN] = { TAILORING, 260, RUNE_SHOULDERS },
			},
		} or nil,
	})
	local ns = c.ns
	c.level = 60
	c.player.faction = "Alliance"
	c.professions = { { name = "Tailoring", id = TAILORING, rank = 1, max = 75 } }
	c.known[LINEN_BOLT] = true
	c.npc = { id = MERCHANT, name = "Pattern Merchant" }
	c.merchant = { { itemID = BLUE_PATTERN, price = QUOTE, stackCount = 1, numAvailable = 1 } }
	c.Fire("MERCHANT_SHOW")
	c.merchant = nil
	c.Fire("MERCHANT_CLOSED")
	c.Advance(0)
	ns.SetPinned(BLUE_ROBE, true)
	ns.SetCollectMode("auction")
	for _, itemID in ipairs(materials) do
		c.auction[itemID] = 100
	end
	c.auction[RUNE_PATTERN] = 100

	local plan = ns.PlanRoute(ns.RouteProfessions()[TAILORING])
	local robe = Training(plan, BLUE_ROBE)
	equal(robe.source, "vendor", scenario .. ": the robe is a vendor pattern purchase")
	equal(robe.fee, QUOTE, scenario .. ": the route keeps the observed price")
	equal(plan.crafts[1].from, 1, scenario .. ": the route starts at skill 1")
	equal(plan.reached, 300, scenario .. ": the route reaches the target")
	equal(Training(plan, RUNE_SHOULDERS).source, "auction", scenario .. ": the late pattern is an auction purchase")
end

Client.report("tailoring_vendor_route_spec")
