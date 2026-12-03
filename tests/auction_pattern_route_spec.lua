-- Run from the repository root: luajit tests/auction_pattern_route_spec.lua
-- Auction-priced recipe items are purchases only when the current auction source prices them.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local RECIPE, PATTERN = 101, 200

local function client(vendor, auction)
	local c = Client.load({
		saved = { routeTargets = { [185] = 30 } },
		data = {
			Thresholds = { [100] = { 1, 5, 8, 10 }, [RECIPE] = { 1, 10, 20, 30 } },
			RecipeData = {
				[100] = {
					skillLine = 185,
					reagents = { { itemID = 302, quantity = 1 } },
					output = { itemID = 300, quantity = 1 },
				},
				[RECIPE] = {
					skillLine = 185,
					reagents = { { itemID = 302, quantity = 1 } },
					output = { itemID = 301, quantity = 1 },
				},
			},
			RecipeScrolls = { [RECIPE] = { PATTERN, 5 } },
			VendorPrices = vendor and { [PATTERN] = vendor, [302] = 1 } or { [302] = 1 },
			VendorPatternSides = vendor and { [PATTERN] = "" } or {},
			ItemSellPrices = { [300] = 0, [301] = 0 },
			TrainerFees = {},
			TrainerRanks = {},
			ProfessionTrainers = {},
			RecipeTrainerSets = {},
			RecipeNames = {},
			GatheredBy = {},
			LootedFrom = {},
		},
	})
	c.professions = { { name = "Cooking", id = 185, rank = 1, max = 300 } }
	c.known[100] = true
	c.auction[PATTERN] = auction
	return c
end

local auction = client(nil, 100)
local auctionPlan = auction.ns.PlanRoute(auction.ns.RouteProfessions()[185])
equal(auctionPlan.training[1].recipeID, RECIPE, "an auction-priced drop pattern is planned")
equal(auctionPlan.training[1].fee, 100, "the auction price is charged")
equal(auctionPlan.training[1].source, "auction", "the plan records the auction source")
local auctionEntry = auction.G.SkillUpForever.API.Professions()[1]
local auctionStep
for _, step in ipairs(auctionEntry.steps) do
	if step.itemID == PATTERN then
		auctionStep = step
	end
end
assert(auctionStep, "the API exposes the auction pattern step")
equal(auctionStep.detail:find("Auction house", 1, true) ~= nil, true, "the API names the auction house")
equal(auctionStep.nav, false, "an auction pattern has no vendor waypoint")

local vendor = client(10, 100)
local vendorPlan = vendor.ns.PlanRoute(vendor.ns.RouteProfessions()[185])
equal(vendorPlan.training[1].fee, 10, "the vendor price wins over the auction")
equal(vendorPlan.training[1].source, "vendor", "the plan records the vendor source")

local unknown = client(nil, nil)
local unknownPlan = unknown.ns.PlanRoute(unknown.ns.RouteProfessions()[185])
equal(#unknownPlan.training, 0, "an unpriced drop pattern is not a purchase")

Client.report("auction_pattern_route_spec")
