-- luacheck: read globals scenario
local ForeverCore = dofile("tests/forever_core.lua")

scenario("Cooking 1 to 150 shows unknown meat prices and only the required training", {
	addons = ForeverCore.addons(),
}, function(sim)
	local cooking, roast, ribs = 185, 2540, 2546
	local boarMeat, boarRibs = 769, 2677
	sim.world.professions = {
		{
			skillLineID = cooking,
			name = "Cooking",
			skill = 1,
			max = 75,
			categories = { { id = 1, name = "Food" } },
			recipes = {
				{
					id = roast,
					grey = 85,
					name = "Roasted Boar Meat",
					itemID = 2681,
					category = 1,
					reagents = { { boarMeat, 1 } },
				},
			},
		},
	}
	sim:login({
		savedVariables = {
			SkillUpForeverDB = {
				routeTargets = { [cooking] = 150 },
				learned = { ["Syrberus Ironhide-6941"] = { [roast] = true } },
				trackedProfessions = { [cooking] = true },
			},
		},
	})
	sim:openProfessions(cooking)
	sim:advance(0.2)

	local api = sim.G.SkillUpForever.API
	local route = assert(api.Professions({ steps = 20 })[1])
	local first, last = route.recipes[1], route.recipes[#route.recipes]
	assert(first.fromRank == 1 and first.spellID == roast, "the known roast starts at rank 1")
	assert(last.toRank == 150 and last.spellID == ribs, "the route reaches 150 on Dry Pork Ribs")

	local training = {}
	for _, step in ipairs(route.steps) do
		if step.kind == "train" then
			training[#training + 1] = step
		end
	end
	assert(#training == 2, "the route needs two training steps")
	assert(training[1].text:find("Journeyman", 1, true), "the rank training comes first")
	assert(training[2].spellID == ribs and last.trainAt == 80, "Dry Pork Ribs is trained at 80")

	local list = assert(api.ShoppingList(cooking)[1])
	local meats = {}
	for _, row in ipairs(list.items) do
		if row.itemID == boarMeat or row.itemID == boarRibs then
			meats[row.itemID] = row
			assert(row.source == "auction" and row.missing > 0, "Buy reagents sends missing meats to the auction house")
			assert(row.price == nil and row.cost == nil, "meat without an auction quote has an unknown price")
		end
	end
	assert(meats[boarMeat] and meats[boarRibs], "the list includes both meats")
	assert(list.unpriced == 2 and list.total > 0, "both unknown meats are counted beside priced spices")
end)
