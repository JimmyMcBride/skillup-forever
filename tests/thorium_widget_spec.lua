-- #1109: when an Engineering reagent can be trained and crafted, the tooltip should say how to get it.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local ENGINEERING, GRENADE, WIDGET_RECIPE = 202, 19790, 19791
local WIDGET, THORIUM_BAR, RUNECLOTH, DENSE_POWDER = 15994, 12359, 14047, 15992
local WIDGET_NAME = "Thorium Widget"

local function Engineer(learned)
	local c = Client.load({ saved = { routeTargets = { [ENGINEERING] = 292 } } })
	c.level = 60
	c.professions = { { name = "Engineering", id = ENGINEERING, rank = 290, max = 300 } }
	c.known[GRENADE] = true
	c.known[WIDGET_RECIPE] = learned or nil
	c.items[WIDGET] = { name = WIDGET_NAME }
	c.auction[THORIUM_BAR], c.auction[RUNECLOTH], c.auction[DENSE_POWDER] = 10, 10, 10
	c.ns.SetCollectMode("auction")
	return c
end

local function ReagentLine(c)
	local row, lines = {}, {}
	c.ns.OwnTooltip(row, "ANCHOR_RIGHT").AddDoubleLine = function(_, left, right)
		lines[left] = right
	end
	c.G.ProfessionsFrame = {}
	c.G.Professions = {
		GetHighestLearnedRecipe = function() end,
		GetProfessionInfo = function() end,
	}
	c.ns.ShowRecipeTooltip(c.ns, row, { recipeInfo = { recipeID = GRENADE, name = "Thorium Grenade", learned = true } })
	return assert(lines[WIDGET_NAME], "the recipe tooltip includes Thorium Widget")
end

local trained = Engineer(true)
local ns = trained.ns
local plan = ns.PlanRoute(ns.RouteProfessions()[ENGINEERING])
local grenade = assert(plan.crafts[1], "the route has a craft")
equal(grenade.recipeID, GRENADE, "the learned grenade is on the route")
local subcraft = assert(grenade.subcrafts[1], "the route makes the widget")
equal(subcraft.recipeID, WIDGET_RECIPE, "the sub-craft uses the Engineering recipe")
equal(subcraft.itemID, WIDGET, "the sub-craft supplies the widget")
local reagents = {}
for _, item in ipairs(ns.RouteReagents(plan)) do
	reagents[item.itemID] = item
end
equal(reagents[WIDGET], nil, "the player buys ingredients instead of widgets")
equal(reagents[THORIUM_BAR] ~= nil, true, "the player needs Thorium Bars")
equal(reagents[RUNECLOTH] ~= nil, true, "the player needs Runecloth")
equal(ReagentLine(trained):find("(crafted)", 1, true) ~= nil, true, "the reagent line identifies the sub-craft")

local untrained = Engineer(false)
ns = untrained.ns
local profession = ns.RouteProfessions()[ENGINEERING]
local untrainedPlan = ns.PlanRoute(profession)
equal(untrainedPlan.training[1].recipeID, WIDGET_RECIPE, "the route can send the player to train Thorium Widget")
equal(ns.VendorPrices[WIDGET], nil, "the bundle has no vendor sale for the widget")
equal(ns.Catalogue.ItemSources(WIDGET), nil, "the catalogue has no NPC item source for the widget")
local source = ns.LearnSource(profession, WIDGET_RECIPE)
equal(source.kind, "trainer", "the recipe has trainer evidence")
equal(source.skill, 260, "the trainer requires Engineering 260")

equal(ReagentLine(untrained), "no price (Trainer 260)", "the reagent line keeps the price status and gives its source")

local other = Engineer(false)
other.professions = { { name = "Tailoring", id = 197, rank = 290, max = 300 } }
equal(ReagentLine(other), "no price", "a character without Engineering gets no trainer hint")

Client.report("thorium_widget_spec")
