-- Sell-through: how well an item sells, from your own auction outcomes. Collect all
-- and posting record them in realms[scope].auctionLog as "ts|itemID|qty|result|copper".
--   rate   = auctions sold / (sold + expired + cancelled), over the last `days` days
--   perDay = units sold per day over that window
local _, ns = ...

local SellThrough = {}
ns.SellThrough = SellThrough

local FAILED = { expired = true, cancelled = true }

-- Pure (unit-tested): per-item stats from log rows within [now - days, now].
function SellThrough.Build(rows, now, days)
	local since = now - days * 86400
	local stats = {}
	for _, row in ipairs(rows or {}) do
		local ts, itemID, qty, result = row:match("^(%d+)|(%d+)|(%d+)|(%a+)|")
		ts = tonumber(ts)
		if ts and ts >= since and ts <= now then
			itemID = tonumber(itemID)
			local s = stats[itemID]
			if not s then
				s = { sold = 0, soldQty = 0, failed = 0, posted = 0 }
				stats[itemID] = s
			end
			if result == "sold" then
				s.sold = s.sold + 1
				s.soldQty = s.soldQty + (tonumber(qty) or 1)
			elseif FAILED[result] then
				s.failed = s.failed + 1
			elseif result == "posted" then
				s.posted = s.posted + 1
			end
		end
	end
	for _, s in pairs(stats) do
		local outcomes = s.sold + s.failed
		s.rate = outcomes > 0 and (s.sold / outcomes) or nil
		s.perDay = s.soldQty / days
	end
	return stats
end

-- Short text: "80% · 2.5/day", or nil without data.
function SellThrough.Text(s)
	if not s or (s.sold == 0 and s.failed == 0) then
		return nil
	end
	local rate = s.rate and string.format("%d%%", math.floor(s.rate * 100 + 0.5)) or "?"
	local per = s.perDay >= 10 and string.format("%d/day", math.floor(s.perDay + 0.5)) or string.format("%.1f/day", s.perDay)
	return rate .. " · " .. per
end

-- Cached stats for the current price scope, rebuilt at most once a minute.
local cached, cachedAt
function SellThrough:Stats()
	local now = time()
	if not cached or now - cachedAt > 60 then
		cached = SellThrough.Build(ns.DB:Realm().auctionLog, now, ns.DB.profile.crafting.sellDays or 30)
		cachedAt = now
	end
	return cached
end

function SellThrough:For(itemID)
	return self:Stats()[itemID]
end

function SellThrough:Invalidate()
	cached = nil
end
