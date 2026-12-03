-- Run from the repository root: luajit tests/vendor_pattern_sweep_spec.lua
-- Every crafting profession must consider a bundled vendor pattern before declaring no recipe.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local professions = {
	{ name = "Alchemy", id = 171 },
	{ name = "Blacksmithing", id = 164 },
	{ name = "Cooking", id = 185 },
	{ name = "Enchanting", id = 333 },
	{ name = "Engineering", id = 202 },
	{ name = "Leatherworking", id = 165 },
	{ name = "Tailoring", id = 197 },
}
local data = {
	Thresholds = {},
	RecipeData = {},
	RecipeScrolls = {},
	VendorPrices = {},
	VendorPatternSides = {},
	ItemSellPrices = {},
	TrainerFees = {},
	TrainerRanks = {},
	ProfessionTrainers = {},
	RecipeTrainerSets = {},
	RecipeNames = {},
	GatheredBy = {},
	LootedFrom = {},
}
local clientProfessions = {}
local recipeByProfession = {}
for index, profession in ipairs(professions) do
	local known, recipe, pattern, reagent = index * 10, index * 10 + 1, index * 10 + 2, index * 10 + 3
	recipeByProfession[profession.id] = recipe
	data.Thresholds[known] = { 1, 5, 8, 10 }
	data.Thresholds[recipe] = { 1, 10, 20, 30 }
	data.RecipeData[known] = {
		skillLine = profession.id,
		reagents = { { itemID = reagent, quantity = 1 } },
		output = { itemID = known + 1000, quantity = 1 },
	}
	data.RecipeData[recipe] = {
		skillLine = profession.id,
		reagents = { { itemID = reagent, quantity = 1 } },
		output = { itemID = recipe + 1000, quantity = 1 },
	}
	data.RecipeScrolls[recipe] = { pattern, 5 }
	data.VendorPrices[pattern], data.VendorPrices[reagent] = 10, 1
	data.VendorPatternSides[pattern] = ""
	data.ItemSellPrices[known + 1000], data.ItemSellPrices[recipe + 1000] = 0, 0
	clientProfessions[index] = {
		name = profession.name,
		id = profession.id,
		rank = 1,
		max = 300,
	}
end

local c = Client.load({ saved = { routeTargets = {} }, data = data })
c.professions = clientProfessions
for _, profession in ipairs(professions) do
	c.ns.db.routeTargets[profession.id] = 30
end
for index = 1, #professions do
	c.known[index * 10] = true
end

for _, profession in ipairs(professions) do
	local context = c.ns.RouteProfessions()[profession.id]
	assert(context, "missing profession " .. profession.name)
	local plan = c.ns.PlanRoute(context)
	equal(
		plan.training[1] and plan.training[1].recipeID,
		recipeByProfession[profession.id],
		profession.name .. " uses its vendor pattern"
	)
end

Client.report("vendor_pattern_sweep_spec")
