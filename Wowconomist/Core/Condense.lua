-- Keeps saved data bounded. Runs once, shortly after login, in frame-budgeted chunks.
--  * ledger rows older than 90 days  -> ledgerDaily (day|cat|copper)
--  * earnings rows older than 90 days -> earnDaily (day|itemID|qty|src|valueAtLootSum)
--  * gold and net worth series: hourly points after 7 days, daily after 90 days
--  * long price histories -> weekly points after 90 days
--  * prices of item versions (suffixes) not seen for 30 days are dropped
local _, ns = ...
local Compat = ns.Compat

local Condense = {}
ns.Condense = Condense

Condense.DETAIL_DAYS = 90

-- Pure: split ledger rows into kept rows and a roll-up keyed "day|cat" -> copper.
function Condense.RollLedger(rows, cutoffTs, rolled)
	local keep = {}
	for _, s in ipairs(rows) do
		local ts, cat, copper = string.match(s, "^(%d+)|([%w_]+)|(%-?%d+)|")
		ts = tonumber(ts)
		if ts and ts < cutoffTs then
			local key = Compat.Day(ts) .. "|" .. cat
			rolled[key] = (rolled[key] or 0) + tonumber(copper)
		else
			keep[#keep + 1] = s
		end
	end
	return keep
end

-- Pure: split earnings rows into kept rows and a roll-up keyed "day|itemID|src" -> {qty, valueSum}.
function Condense.RollEarnings(rows, cutoffTs, rolled)
	local keep = {}
	for _, s in ipairs(rows) do
		local ts, id, qty, src, _, v = string.match(s, "^(%d+)|(%d+)|(%d+)|([%w_]+)|(%d*)|(%d*)$")
		ts = tonumber(ts)
		if ts and ts < cutoffTs then
			local key = Compat.Day(ts) .. "|" .. id .. "|" .. src
			local r = rolled[key]
			if not r then
				r = { 0, 0 }
				rolled[key] = r
			end
			qty = tonumber(qty)
			r[1] = r[1] + qty
			r[2] = r[2] + qty * (tonumber(v) or 0)
		else
			keep[#keep + 1] = s
		end
	end
	return keep
end

-- Pure: thin a "ts:copper" series. Keeps every point < 7 days old, the last point per hour up to
-- 90 days, and the last point per day beyond that.
function Condense.ThinSeries(series, now)
	local out, lastBucket = {}, nil
	for _, s in ipairs(series) do
		local ts = tonumber(string.match(s, "^(%d+)"))
		local age = now - (ts or now)
		local bucket
		if age < 7 * 86400 then
			bucket = "p" .. ts
		elseif age < 90 * 86400 then
			bucket = "h" .. math.floor(ts / 3600)
		else
			bucket = "d" .. math.floor(ts / 86400)
		end
		if bucket == lastBucket then
			out[#out] = s -- later point in the same bucket wins
		else
			out[#out + 1] = s
			lastBucket = bucket
		end
	end
	return out
end

-- Merge a roll-up map into existing "key|value" daily rows.
local function mergeDaily(existing, rolled, format)
	local map = {}
	for _, s in ipairs(existing) do
		local key, rest = format.split(s)
		if key then
			map[key] = format.parse(rest)
		end
	end
	for key, v in pairs(rolled) do
		map[key] = map[key] and format.add(map[key], v) or v
	end
	local out = {}
	for _, key in ipairs(Compat.SortedKeys(map)) do
		out[#out + 1] = key .. "|" .. format.write(map[key])
	end
	return out
end

local LEDGER_FMT = {
	split = function(s)
		return string.match(s, "^(%d+|[%w_]+)|(%-?%d+)$")
	end,
	parse = tonumber,
	add = function(a, b)
		return a + b
	end,
	write = function(v)
		return string.format("%d", v)
	end,
}

local EARN_FMT = {
	split = function(s)
		return string.match(s, "^(%d+|%d+|[%w_]+)|(%d+|%d+)$")
	end,
	parse = function(rest)
		local q, v = string.match(rest, "^(%d+)|(%d+)$")
		return { tonumber(q), tonumber(v) }
	end,
	add = function(a, b)
		return { a[1] + b[1], a[2] + b[2] }
	end,
	write = function(v)
		return string.format("%d|%d", v[1], math.floor(v[2] + 0.5))
	end,
}

-- earnDaily rows are stored as "day|itemID|qty|src|valueSum"; the roll-up uses key "day|itemID|src".
local function earnToInternal(rows)
	local out = {}
	for _, s in ipairs(rows) do
		local day, id, qty, src, v = string.match(s, "^(%d+)|(%d+)|(%d+)|([%w_]+)|(%d+)$")
		if day then
			out[#out + 1] = day .. "|" .. id .. "|" .. src .. "|" .. qty .. "|" .. v
		end
	end
	return out
end

local function earnToStored(rows)
	local out = {}
	for _, s in ipairs(rows) do
		local day, id, src, qty, v = string.match(s, "^(%d+)|(%d+)|([%w_]+)|(%d+)|(%d+)$")
		if day then
			out[#out + 1] = day .. "|" .. id .. "|" .. qty .. "|" .. src .. "|" .. v
		end
	end
	return out
end

function Condense:CondenseChar(c, now)
	local cutoff = now - Condense.DETAIL_DAYS * 86400
	local rolled = {}
	c.ledger = Condense.RollLedger(c.ledger or {}, cutoff, rolled)
	if next(rolled) then
		c.ledgerDaily = mergeDaily(c.ledgerDaily or {}, rolled, LEDGER_FMT)
	end
	local erolled = {}
	c.earnings = Condense.RollEarnings(c.earnings or {}, cutoff, erolled)
	if next(erolled) then
		c.earnDaily = earnToStored(mergeDaily(earnToInternal(c.earnDaily or {}), erolled, EARN_FMT))
	end
	c.gold = Condense.ThinSeries(c.gold or {}, now)
	if c.worth then
		c.worth = Condense.ThinSeries(c.worth, now)
	end
end

function Condense:Enable()
	C_Timer.After(15, function()
		Compat.SafeCall("condense", self.Run, self)
	end)
end

function Condense:Run()
	local now = time()
	for _, c in pairs(ns.DB:AllChars()) do
		self:CondenseChar(c, now)
	end
	ns.PriceDB:PruneVariants(now)
	local ids = {}
	for itemID in ns.PriceDB:Each() do
		ids[#ids + 1] = itemID
	end
	Compat.Budgeted(1, #ids, function(i)
		ns.PriceDB:CondenseItem(ids[i])
	end, nil, 4)
end
