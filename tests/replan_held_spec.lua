-- Run from the repository root: luajit tests/replan_held_spec.lua
-- #1127: a replan keeps using materials already bought and held, rather than swapping to recipes that need a new
-- shopping trip, unless the other route buys less even with those holdings counted.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local LEATHERWORKING = 165
local HELD_RECIPE, MARKET_RECIPE = 9101, 9102
local HELD_REAGENT, MARKET_REAGENT = 9201, 9202

local function Load()
	local c = Client.load({
		auctionator = false,
		saved = { routeTargets = { [LEATHERWORKING] = 250 }, craftValue = "none" },
		data = {
			Thresholds = {
				[HELD_RECIPE] = { 225, 250, 275, 300 },
				[MARKET_RECIPE] = { 225, 250, 275, 300 },
			},
			RecipeData = {
				[HELD_RECIPE] = { skillLine = LEATHERWORKING, reagents = { { itemID = HELD_REAGENT, quantity = 1 } } },
				[MARKET_RECIPE] = {
					skillLine = LEATHERWORKING,
					reagents = { { itemID = MARKET_REAGENT, quantity = 1 } },
				},
			},
			TrainerFees = {},
			TrainerRanks = {},
			RankBooks = {},
			RankQuests = {},
			ItemSellPrices = {},
			GatheredBy = {},
			ProfessionTrainers = {},
			VendorPrices = {},
		},
	})
	c.professions = { { name = "Leatherworking", id = LEATHERWORKING, rank = 4, max = 300 } }
	c.known[HELD_RECIPE], c.known[MARKET_RECIPE] = true, true
	c.items[HELD_REAGENT] = { sell = 1 }
	c.items[MARKET_REAGENT] = { sell = 1 }
	-- Buying the held recipe's reagent is cheaper at first, so the route starts on it.
	c.ns.db.vendor[HELD_REAGENT] = 10
	c.ns.db.vendor[MARKET_REAGENT] = 20
	c.ns.Changed("prices")
	return c
end

local function Profession()
	return {
		skillLine = LEATHERWORKING,
		name = "Leatherworking",
		base = 225,
		modifier = 0,
		skill = 225,
		max = 300,
		capped = false,
	}
end

local function Crafts(plan)
	local ids = {}
	for index, craft in ipairs(plan.crafts) do
		ids[index] = craft.recipeID
	end
	return table.concat(ids, " ")
end

local c = Load()
local ns = c.ns
local profession = Profession()
local started = ns.PlanRoute(profession)
equal(Crafts(started), tostring(HELD_RECIPE), "the route starts on the cheaper held recipe")

-- The player buys the route's list, which the bags now hold.
for _, item in ipairs(ns.RouteReagents(started)) do
	c.bags[item.itemID] = (c.bags[item.itemID] or 0) + item.need
end
c.Fire("BAG_UPDATE_DELAYED")
c.Advance(0)

-- A market scan makes the other recipe look cheaper per craft before the bags are counted: its reagent stays low,
-- while the held one's replacement price rose.
ns.db.vendor[HELD_REAGENT] = 100
c.items[HELD_REAGENT].sell = 100
ns.db.vendor[MARKET_REAGENT] = 60
ns.Changed("prices")
ns.Changed("replan")
equal(Crafts(ns.PlanRoute(profession)), tostring(HELD_RECIPE), "a replan keeps the recipes the bought materials fit")

-- With too few of them held to cover the route, the other recipe buys less: the route spends the held copies and
-- then switches, so a cheaper route still wins after counting holdings.
c.bags[HELD_REAGENT] = 5
c.Fire("BAG_UPDATE_DELAYED")
c.Advance(0)
ns.Changed("replan")
local replanned = ns.PlanRoute(profession)
equal(replanned.crafts[1].recipeID, HELD_RECIPE, "the five held copies still go first")
equal(replanned.crafts[#replanned.crafts].recipeID, MARKET_RECIPE, "the cheaper route takes over once they run out")

Client.report("replan_held_spec")
