local Client = dofile("tests/client.lua")
local equal = Client.equal
local C = 185

local function quote(ask, listed, sold, depth)
	return { ask = ask, listed = listed, vol24 = sold, depth5 = depth or listed, flowHours = 23 }
end

local function recipe(input, output, count)
	return {
		skillLine = C,
		reagents = { { itemID = input, quantity = 1 } },
		output = { itemID = output, quantity = count or 1 },
	}
end

local function Load(recipes, thresholds, prices, items, target, objective)
	local c = Client.load({
		boot = false,
		market = { snapshot = 9000, market = "US Normal Alliance", items = items },
		saved = { routeTargets = { [C] = target }, routeObjective = objective },
		data = {
			RecipeData = recipes,
			Thresholds = thresholds,
			VendorPrices = prices,
			GatheredBy = {},
			LootedFrom = {},
			ItemSellPrices = {},
		},
	})
	c.now = 9000
	c.player.faction = "Alliance"
	c.professions = { { name = "Cooking", id = C, rank = 1, max = 75 } }
	for id, info in pairs(recipes) do
		c.known[id] = true
		c.items[info.output.itemID] = { sell = 20, binding = 0 }
	end
	c.Boot()
	return c
end

local function Plan(c)
	return c.ns.PlanRoute(assert(c.ns.PlayerProfessions()[C]))
end

local function Threshold(to)
	return { 1, to, to, to }
end

local output = 10007
do
	local c = Load(
		{ [10] = recipe(1, output), [11] = recipe(2, output) },
		{ [10] = Threshold(3), [11] = { 3, 5, 5, 5 } },
		{ [1] = 50, [2] = 60 },
		{ [output] = quote(100, 4, 6) },
		5
	)
	equal(c.ns.db.priceSource, "marketwatch", "fresh installs use Market Watch")
	equal(c.ns.Market.Demand(quote(100, 8, 12)), 4, "24-hour sale capacity subtracts listed supply")
	equal(c.ns.Market.Demand({ vol24 = 10, listed = 0 }), 0, "missing coverage receives no auction credit")
	equal(c.ns.Market.PurchaseEstimate(quote(100, 2, 0, 2), 3), 310, "purchase estimates account for depth")
	local plan = Plan(c)
	equal(plan.reached, 5, "both skill bands are covered")
	local money = c.ns.PlanMoney(plan)
	equal(money.sales[1].auction, 2, "two recipe steps share the same item demand")
	equal(money.sales[1].vendor, 2, "excess goes to the vendor")
	equal(money.auctionProceeds, 190, "only post-cut AH proceeds go in the auction total")
	equal(money.vendorProceeds, 40, "vendor overflow goes in the vendor total")
	equal(money.sells, 230, "the two proceeds add to the combined sell-back")
	equal(money.buy, 220, "upfront spend is separate")
	equal(money.net, -10, "expected profit uses net sell-back")
	c.player.faction = "Horde"
	c.ns.Changed("settings")
	equal(c.ns.PlanMoney(Plan(c)).sells, 80, "another faction uses vendor fallback")
	c.player.faction = "Alliance"
	c.now = 16201
	c.ns.Changed("settings")
	local stale = c.ns.PlanMoney(Plan(c))
	equal(stale.auctionProceeds, 0, "stale demand contributes no AH proceeds")
	equal(stale.vendorProceeds, 80, "stale demand uses vendor fallback")
end

do
	local c = Load(
		{ [10] = recipe(1, output, 2), [11] = recipe(output, output + 1) },
		{ [10] = Threshold(2), [11] = { 2, 3, 3, 3 } },
		{ [1] = 50, [output] = 500 },
		{ [output] = quote(100, 4, 10) },
		3
	)
	local plan = Plan(c)
	local money = c.ns.PlanMoney(plan)
	equal(money.buy, 50, "an earlier step provides the later reagent")
	equal(money.sales[1].auction, 1, "an intermediate consumed later is not sold")
	equal(money.sells, 115, "only surplus is credited")
end

do
	local c = Load(
		{ [10] = recipe(1, output), [11] = recipe(2, output + 1) },
		{ [10] = Threshold(5), [11] = Threshold(5) },
		{ [1] = 100, [2] = 200 },
		{ [output + 1] = quote(400, 4, 25) },
		5,
		"upfront"
	)
	equal(Plan(c).crafts[1].recipeID, 10, "upfront mode prefers the lower spend")
	c.SetSetting("routeObjective", "net")
	equal(Plan(c).crafts[1].recipeID, 11, "net mode prefers the higher return")
	c.SetSetting("routeObjective", "profit")
	local profit = c.ns.PlanMoney(Plan(c))
	equal(profit.net, -720, "profit mode credits only supported sales")
	assert(profit.crafts <= c.ns.Market.CraftLimit(4))
	c.items[output + 1].binding = 1
	c.ns.Changed("settings")
	local bound = c.ns.PlanMoney(Plan(c))
	equal(bound.profitUnavailable, true, "profit mode falls back when the sale cannot happen")
	equal(bound.sales[1].auction, 0, "bound outputs never sell on the AH")
end

do
	local c = Load(
		{ [10] = recipe(1, output) },
		{ [10] = Threshold(4) },
		{ [1] = 102 },
		{ [1] = quote(100, 8, 2, 1) },
		4
	)
	local plan = Plan(c)
	equal(c.ns.PlanMoney(plan).buy, 304, "vendor supplies units past the cheapest auction when the band costs more")
	local rows = c.ns.RouteReagents(plan, true)
	local split = {}
	for _, row in ipairs(rows) do
		split[row.source] = row.need
	end
	equal(split.auction, 1, "buy one on the AH")
	equal(split.vendor, 2, "buy the rest at the vendor")
	c.auction[1] = 1
	c.ns.Changed("prices")
	equal(c.ns.Price(1).copper, 100, "Auctionator cannot fill or override Market Watch prices")
end

do
	local c = Load(
		{ [10] = recipe(1, output), [11] = recipe(2, output + 1), [12] = recipe(3, output + 2) },
		{ [10] = Threshold(11), [11] = { 1, 7, 15, 40 }, [12] = { 1, 1, 5, 19 } },
		{ [1] = 50, [2] = 50, [3] = 50 },
		{ [output + 1] = quote(180, 4, 99), [output + 2] = quote(300, 4, 99) },
		11,
		"profit"
	)
	local plan = Plan(c)
	local money = c.ns.PlanMoney(plan)
	equal(plan.reached, 11, "profit keeps the target")
	assert(money.net < 0, "a profitable route exists")
	assert(money.crafts <= 12, "the route stays within the 25 percent craft budget")
	assert(plan.completion >= 0.95, "the joint skill-up budget retains its confidence")
end

print("market_watch_spec: prices, 24-hour sales, route accounting, objectives and shopping split")
