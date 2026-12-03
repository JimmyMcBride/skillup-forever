-- Run from the repository root: luajit tests/vendor_pattern_route_spec.lua
-- Bundled vendor patterns must keep offline routes moving and must respect the player's faction.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local RECIPE, PATTERN = 101, 200

local function client(faction, questie)
	local c = Client.load({
		questie = questie,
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
			VendorPrices = { [PATTERN] = 10, [302] = 1 },
			ItemSellPrices = { [300] = 0, [301] = 0 },
			VendorPatternSides = { [PATTERN] = faction },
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
	c.player.faction = faction == "A" and "Alliance" or "Horde"
	c.ns.db.routeTargets[185] = 30
	return c
end

local alliance = client("A")
local profession = alliance.ns.RouteProfessions()[185]
local plan = alliance.ns.PlanRoute(profession)
equal(plan.training[1].recipeID, RECIPE, "an offline Alliance vendor pattern is trained")
equal(plan.training[1].fee, 10, "the bundled pattern price is charged")
local suggestions = alliance.ns.RecipeSuggestions(profession, 5)
equal(suggestions[1].recipeID, RECIPE, "the bundled pattern is suggested without a catalogue")
equal(suggestions[1].kindText, "vendor", "the bundled pattern suggestion is a vendor source")

local horde = client("A")
horde.player.faction = "Horde"
local hordePlan = horde.ns.PlanRoute(horde.ns.RouteProfessions()[185])
equal(#hordePlan.training, 0, "an Alliance-only pattern is not planned for Horde")

-- An Alliance character's sighting of the price, saved account-wide, does not either (the review of #1095).
local seen = client("A")
seen.player.faction = "Horde"
seen.ns.db.vendor[PATTERN] = 10
seen.ns.Changed("prices")
equal(#seen.ns.PlanRoute(seen.ns.RouteProfessions()[185]).training, 0, "a saved Alliance price is not a Horde purchase")
equal(seen.ns.Price(PATTERN), nil, "and is no Horde price")

-- Questie listing the Alliance vendor does not make the pattern a Horde purchase (the review of #1095).
local listed = client("A", {
	items = { [PATTERN] = { vendors = { 400 }, teaches = RECIPE } },
	npcs = { [400] = { name = "Alliance seller", side = "A", spawns = { [10] = { { 50, 50 } } } } },
	areas = { [10] = 10 },
})
listed.player.faction = "Horde"
local listedProfession = listed.ns.RouteProfessions()[185]
listed.ns.Catalogue.EnsureProfession(185)
for _ = 1, 30 do
	listed.Advance(0)
end
equal(#listed.ns.Catalogue.Recipe(RECIPE).vendors, 1, "Questie lists the Alliance seller")
equal(#listed.ns.PlanRoute(listedProfession).training, 0, "and the Horde route still does not buy the pattern")

Client.report("vendor_pattern_route_spec")
