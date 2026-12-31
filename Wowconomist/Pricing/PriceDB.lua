-- Price database for the current scope. Packed strings keep SavedVariables small:
--   prices[itemID]  = "market,minBuyout,quantity,lastSeen"
--   history[itemID] = History series (daily market values)
--   variants[key]    = "market,minBuyout,quantity,lastSeen" for one version of an item (a random
--                      suffix such as "of the Bear", or bonus IDs), key from PriceDB.VariantKey
local _, ns = ...
local Compat = ns.Compat
local History = ns.History

local PriceDB = {}
ns.PriceDB = PriceDB

local cache = setmetatable({}, { __mode = "v" })

local function unpackPrice(s)
	local mv, mn, q, seen = string.match(s, "^(%d+),(%d+),(%d+),(%d+)$")
	if not mv then
		return nil
	end
	return { market = tonumber(mv), min = tonumber(mn), qty = tonumber(q), seen = tonumber(seen) }
end

function PriceDB:Store()
	return ns.DB:Realm()
end

function PriceDB:Get(itemID)
	if not itemID then
		return nil
	end
	local c = cache[itemID]
	if c then
		return c
	end
	local s = self:Store().prices[itemID]
	if not s then
		return nil
	end
	c = unpackPrice(s)
	cache[itemID] = c
	return c
end

-- Record a market observation (full scan, passive search, or browse result).
-- market may be nil for browse results that only carry a minimum price.
function PriceDB:Set(itemID, market, minUnit, qty, seen)
	local store = self:Store()
	local old = self:Get(itemID)
	market = market or (old and old.market) or minUnit
	if not market then
		return
	end
	minUnit = minUnit or market
	qty = qty or 0
	seen = seen or time()
	store.prices[itemID] = string.format("%d,%d,%d,%d", market, minUnit, qty, seen)
	cache[itemID] = nil
	local points = History.Parse(store.history[itemID])
	History.Add(points, Compat.Day(seen), market)
	store.history[itemID] = History.Serialize(points)
end

-- Item was absent from a full scan: keep its last price but show zero supply.
function PriceDB:MarkAbsent(itemID)
	local old = self:Get(itemID)
	if old and old.qty ~= 0 then
		self:Store().prices[itemID] = string.format("%d,%d,%d,%d", old.market, old.min, 0, old.seen)
		cache[itemID] = nil
	end
end

function PriceDB:Averages(itemID)
	local points = History.Parse(self:Store().history[itemID])
	local today = Compat.Day()
	return History.Average(points, today, 3), History.Average(points, today, 14), History.Average(points, today, 100000), points
end

function PriceDB:Count()
	local n = 0
	for _ in pairs(self:Store().prices) do
		n = n + 1
	end
	return n
end

function PriceDB:Each()
	return pairs(self:Store().prices)
end

function PriceDB:InvalidateCache()
	wipe(cache)
end

-- Nightly-style maintenance: condense long histories (run in budgeted chunks by Condense).
function PriceDB:CondenseItem(itemID)
	local store = self:Store()
	local s = store.history[itemID]
	if not s or #s < History.CONDENSE_AT * 8 then
		return
	end
	local points = History.Condense(History.Parse(s), Compat.Day())
	store.history[itemID] = History.Serialize(points)
end

-- ------------------------------------------------------------------ variants
-- Pure (unit-tested): a key for the version of an item a link describes, or nil when the link is
-- the plain item. Link fields after "item:": 1 itemID, 2 enchant, 3-6 gems, 7 suffix, 8 unique ID,
-- 9 link level, 10 spec, 11 modifiers, 12 context, 13 number of bonus IDs, then the bonus IDs.
function PriceDB.VariantKey(link)
	if type(link) ~= "string" then
		return nil
	end
	local payload = string.match(link, "item:([%-%d:]*)")
	if not payload then
		return nil
	end
	local f = {}
	for v in string.gmatch(payload .. ":", "([^:]*):") do
		f[#f + 1] = v
	end
	local itemID = tonumber(f[1])
	if not itemID then
		return nil
	end
	local suffix = tonumber(f[7])
	local key = tostring(itemID)
	local any = false
	if suffix and suffix ~= 0 then
		key = key .. "s" .. suffix
		any = true
	end
	local nb = tonumber(f[13]) or 0
	if nb > 0 then
		local bonus = {}
		for i = 14, 13 + nb do
			local b = tonumber(f[i])
			if b then
				bonus[#bonus + 1] = b
			end
		end
		if #bonus > 0 then
			table.sort(bonus)
			key = key .. "b" .. table.concat(bonus, ".")
			any = true
		end
	end
	return any and key or nil
end

function PriceDB:SetVariant(key, market, minUnit, qty, seen)
	local store = self:Store()
	store.variants = store.variants or {}
	store.variants[key] = string.format("%d,%d,%d,%d", market, minUnit or market, qty or 0, seen or time())
end

-- Price of the exact version a link describes, or nil (use the plain item's price then).
function PriceDB:GetVariant(link)
	local key = PriceDB.VariantKey(link)
	local t = key and self:Store().variants
	local s = t and t[key]
	return s and unpackPrice(s) or nil, key
end

-- Variants not seen for this many days are dropped (Condense).
PriceDB.VARIANT_DAYS = 30
function PriceDB:PruneVariants(now)
	local t = self:Store().variants
	if not t then
		return
	end
	local cutoff = (now or time()) - PriceDB.VARIANT_DAYS * 86400
	for key, s in pairs(t) do
		local seen = tonumber(string.match(s, "(%d+)$"))
		if not seen or seen < cutoff then
			t[key] = nil
		end
	end
end
