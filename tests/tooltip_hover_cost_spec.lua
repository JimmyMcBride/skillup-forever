-- Run from the repository root: luajit tests/tooltip_hover_cost_spec.lua
-- Issue #1094: every item hover in the default reagent tooltip ("off") walked the whole bundled RecipeScrolls
-- table to find whether the item is a pattern, and a pattern described its recipes again each time the client set
-- the same tooltip, which it does many times a second while the pointer rests. The work a hover does is counted
-- here: reads of the scroll table, Describe and SkillContext calls.
local Client = dofile("tests/client.lua")
local equal = Client.equal

local FIRST_AID = 129
local LINEN, BANDAGE_ITEM, PATTERN = 3, 50, 9000
local RECIPES = 300
-- Recipe 1 is taught by PATTERN; every other recipe has its own pattern item, as the bundled data does.
local recipeData, recipeScrolls = {}, {}
for recipeID = 1, RECIPES do
	recipeData[recipeID] = {
		skillLine = FIRST_AID,
		reagents = { { itemID = LINEN, quantity = 1 } },
		output = { itemID = BANDAGE_ITEM, quantity = 1 },
	}
	recipeScrolls[recipeID] = { recipeID == 1 and PATTERN or PATTERN + recipeID, 50 }
end

local c = Client.load({
	boot = false,
	data = {
		Thresholds = { [1] = { 1, 30, 45, 60 } },
		RecipeData = recipeData,
		RecipeScrolls = recipeScrolls,
		TrainerFees = {},
		TrainerRanks = { [FIRST_AID] = {} },
		ItemSellPrices = {},
		GatheredBy = {},
		VendorPrices = { [LINEN] = 10 },
		ProfessionTrainers = {},
	},
})
local G, ns = c.G, c.ns
G.IsShiftKeyDown = function()
	return false
end
G.Professions = {
	GetProfessionInfo = function()
		return { skillLevel = 20, maxSkillLevel = 75, displayName = "First Aid" }
	end,
}
c.items[LINEN] = { name = "Linen Cloth" }
c.items[BANDAGE_ITEM] = { name = "Linen Bandage", sell = 30 }
c.items[PATTERN] = { name = "Pattern: Linen Bandage" }
c.professions = { { name = "First Aid", rank = 20, max = 75, id = FIRST_AID } }
c.Boot()
c.EnterWorld()
c.Advance(0)
equal(ns.db.reagentTooltip, "off", "the default reagent tooltip is the one measured")

-- Every read of a scroll's pattern item is counted: the walk the old hover made reads all of them.
local scrollReads = 0
for recipeID, scroll in pairs(ns.RecipeScrolls) do
	local fields = { scroll[1], scroll[2] }
	ns.RecipeScrolls[recipeID] = setmetatable({}, {
		__index = function(_, key)
			scrollReads = scrollReads + 1
			return fields[key]
		end,
	})
end
local calls = { Describe = 0, SkillContext = 0 }
for name in pairs(calls) do
	local real = ns[name]
	ns[name] = function(...)
		calls[name] = calls[name] + 1
		return real(...)
	end
end
local function Reset()
	scrollReads, calls.Describe, calls.SkillContext = 0, 0, 0
end

local pairsDrawn = 0
local tooltip = {}
function tooltip.IsForbidden()
	return false
end
function tooltip.HookScript() end
function tooltip.AddLine() end
function tooltip.AddDoubleLine()
	pairsDrawn = pairsDrawn + 1
end
local hover = c.postCalls[G.Enum.TooltipDataType.Item][1]

-- The first hover of anything turns the scroll table around once; no later hover reads it again.
Reset()
hover(tooltip, { id = LINEN })
equal(scrollReads <= RECIPES, true, "the first hover reads each scroll at most once")
Reset()
for itemID = 10000, 10199 do
	hover(tooltip, { id = itemID })
end
equal(scrollReads, 0, "hovering 200 other items reads no scroll")
equal(calls.Describe, 0, "and describes no recipe")

-- A pattern describes its recipe once; the client setting the same tooltip again only looks it up.
Reset()
pairsDrawn = 0
hover(tooltip, { id = PATTERN })
equal(calls.Describe, 1, "a pattern's first hover describes the recipe it teaches")
equal(pairsDrawn > 0, true, "and draws its sale lines")
Reset()
for _ = 1, 50 do
	hover(tooltip, { id = PATTERN })
end
equal(calls.Describe, 0, "50 re-sets of the same pattern describe nothing")
equal(calls.SkillContext, 0, "nor read the skill")
equal(scrollReads, 0, "nor read a scroll")

-- What moves the answer still drops it: a price change describes the pattern again, once.
ns.Changed("prices")
Reset()
hover(tooltip, { id = PATTERN })
hover(tooltip, { id = PATTERN })
equal(calls.Describe, 1, "a price change describes the pattern again, once")

Client.report("tooltip_hover_cost_spec")
