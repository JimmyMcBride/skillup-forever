local _, ns = ...
if ns.broken then
	return
end

---@class SkillUpMarket
local Market = {}
ns.Market = Market

local MARKET = "US Normal Alliance"
local MAX_AGE = 2 * 3600
local AUCTION_CUT = 5

---@param value any
---@return boolean
local function Nonnegative(value)
	return type(value) == "number" and value >= 0 and value < math.huge
end

---@param data SkillUpMarketSnapshot?
---@param now number
---@param faction string?
---@return SkillUpMarketSnapshot?
function Market.Snapshot(data, now, faction)
	if
		faction ~= "Alliance"
		or type(data) ~= "table"
		or data.market ~= MARKET
		or type(data.items) ~= "table"
		or not Nonnegative(data.snapshot)
		or data.snapshot == 0
		or data.snapshot > now + 300
		or now - data.snapshot > MAX_AGE
	then
		return nil
	end
	return data
end

function Market.Active()
	return ns.db and ns.db.priceSource == "marketwatch"
end

function Market.Current()
	return Market.Snapshot(FMWData, time(), (UnitFactionGroup("player")))
end

---@param data SkillUpMarketSnapshot?
---@param itemID integer
---@return SkillUpMarketQuote?
function Market.Quote(data, itemID)
	local item = data and data.items[itemID]
	if type(item) == "table" and Nonnegative(item.ask) and item.ask > 0 then
		return item
	end
end

-- Current listed supply is a conservative substitute for the unknown queue at the lowest ask.
---@param item SkillUpMarketQuote?
function Market.Demand(item)
	if
		item
		and Nonnegative(item.vol24)
		and Nonnegative(item.listed)
		and Nonnegative(item.flowHours)
		and item.flowHours > 0
	then
		return math.max(0, math.floor(item.vol24 - item.listed))
	end
	return 0
end

---@param item SkillUpMarketQuote?
---@param vendor number?
---@param auctionable boolean
---@return SkillUpMarketTerms
function Market.Sale(item, vendor, auctionable)
	local auction = auctionable and item and math.floor(item.ask * (100 - AUCTION_CUT) / 100)
	local limit = auction and auction > (vendor or 0) and Market.Demand(item) or 0
	return {
		vendor = vendor or 0,
		ask = limit > 0 and item and item.ask or nil,
		auction = limit > 0 and auction or 0,
		limit = limit,
		unknown = vendor == nil,
	}
end

---@param terms SkillUpMarketTerms
---@param units number
---@param used number?
function Market.Revenue(terms, units, used)
	local auction = math.min(units, math.max(0, terms.limit - (used or 0)))
	local vendor = units - auction
	return auction * terms.auction + vendor * terms.vendor, auction, vendor
end

-- One unit at the ask is known. Price the rest at the top of the near-ask band.
-- Beyond that band the same amount is only an estimate, flagged in the route.
---@param item SkillUpMarketQuote
---@param units number
function Market.PurchaseEstimate(item, units)
	if units <= 0 then
		return 0, false
	end
	local depth = Nonnegative(item.depth5) and math.max(1, item.depth5) or 1
	local total = item.ask + (units - 1) * math.floor((item.ask * 105 + 99) / 100)
	return total, units > depth
end

-- Same skill target and joint completion budget, regardless of which goal picked the route.
function Market.CraftLimit(quickest)
	return math.floor(quickest * 1.25)
end

if ns.WhenEvent then
	ns.WhenEvent("PLAYER_ENTERING_WORLD", function()
		local data = Market.Current()
		if data and C_Timer and C_Timer.After then
			C_Timer.After(math.max(1, data.snapshot + MAX_AGE - time() + 1), function()
				if Market.Active() then
					ns.Changed("settings")
				end
			end)
		end
	end)
end
