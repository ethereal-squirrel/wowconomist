-- Unit tests for Wowconomist's pure logic, run on plain Lua 5.1 (via tests/run_tests.py).
-- Loads addon files the way the client does: each chunk gets ("Wowconomist", ns).
local ROOT = WC_ROOT or "."
local ADDON = ROOT .. "/Wowconomist/"

-- ------------------------------------------------------------------ minimal WoW stubs
local noop = function() end
local frameMeta = { __index = function()
	return noop
end }
CreateFrame = function()
	return setmetatable({}, frameMeta)
end
time = os.time
date = os.date
GetTime = os.clock
debugprofilestop = function()
	return os.clock() * 1000
end
wipe = function(t)
	for k in pairs(t) do
		t[k] = nil
	end
	return t
end
hooksecurefunc = noop
C_Timer = { After = noop, NewTicker = noop, NewTimer = noop }
Enum = { PlayerInteractionType = {}, LootSlotType = { Item = 1, Money = 2 } }

local ns = {}
local function load(path)
	local chunk = assert(loadfile(ADDON .. path))
	chunk("Wowconomist", ns)
end
for _, f in ipairs({
	"Core/Compat.lua", "Core/Locale.lua", "Core/Money.lua", "Core/DB.lua", "Pricing/Stats.lua", "Pricing/History.lua",
	"Pricing/Value.lua", "Pricing/PriceDB.lua",
	"Ledger/Ledger.lua", "Earnings/Earnings.lua", "Earnings/Sessions.lua", "Core/Condense.lua",
	"AuctionHouse/Rules.lua", "AuctionHouse/Buying.lua", "AuctionHouse/Deals.lua", "Mail/Mailbox.lua", "UI/Widgets.lua",
	"Crafting/RecipeDB.lua", "Crafting/Cost.lua", "Crafting/SellThrough.lua", "Crafting/Disenchant.lua", "Crafting/Queue.lua",
	"Inventory/Inventory.lua", "Ledger/Goals.lua", "Core/Export.lua", "Sync/Sync.lua",
}) do
	load(f)
end

-- ------------------------------------------------------------------ tiny test framework
local passed, failed = 0, {}
local current
local function eq(actual, expected, what)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 2)
	end
end
local function test(name, fn)
	current = name
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
	else
		failed[#failed + 1] = name .. "\n    " .. tostring(err)
	end
end

local Money, Stats, History, Value = ns.Money, ns.Stats, ns.History, ns.Value
local Ledger, Earnings, Sessions, Condense, Compat = ns.Ledger, ns.Earnings, ns.Sessions, ns.Condense, ns.Compat
local Deals, Mailbox = ns.Deals, ns.Mailbox

-- ------------------------------------------------------------------ Money
test("Money.Plain formats gold, silver, copper and negatives", function()
	eq(Money.Plain(123456), "12g 34s 56c")
	eq(Money.Plain(305), "3s 5c")
	eq(Money.Plain(7), "7c")
	eq(Money.Plain(-10000), "-1g 0s 0c")
	eq(Money.Plain(nil), "-")
end)

test("Money.Format short drops copper, and silver from 100g", function()
	local s = Money.Format(123456, { short = true }):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	eq(s, "12g 34s")
	local big = Money.Format(12345678, { short = true }):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	eq(big, "1,234g")
end)

test("Money.Thousands groups digits", function()
	eq(Money.Thousands(1234567), "1,234,567")
	eq(Money.Thousands(999), "999")
end)

-- ------------------------------------------------------------------ Stats
test("Stats.Market: empty gives nil", function()
	eq(Stats.Market({}, {}), nil)
end)

test("Stats.Market: single listing", function()
	local m, mn, q = Stats.Market({ 500 }, { 20 })
	eq(m, 500, "market")
	eq(mn, 500, "min")
	eq(q, 20, "qty")
end)

test("Stats.Market ignores an expensive tail and a lone overpriced listing", function()
	-- Three cheap listings make up the cheapest share; the 10x listing must not move the market value.
	local units = { 100, 102, 98, 1000, 5000 }
	local qtys = { 10, 10, 10, 200, 1 }
	local m, mn, q = Stats.Market(units, qtys)
	eq(mn, 98, "min")
	eq(q, 231, "qty")
	assert(m >= 98 and m <= 102, "market should sit in the cheap cluster, got " .. tostring(m))
end)

test("Stats.Market drops outliers above 1.5x the median inside the subset", function()
	-- Subset needs 3 listings; the third is 3x the median and is dropped.
	local m = Stats.Market({ 100, 100, 300 }, { 1, 1, 1 })
	eq(m, 100)
end)

-- ------------------------------------------------------------------ History
test("History.Add merges the same day as a running mean", function()
	local p = History.Add({}, 10, 100)
	History.Add(p, 10, 200)
	eq(#p, 1, "points")
	eq(p[1][2], 150, "mean")
	eq(p[1][3], 2, "n")
end)

test("History.Add ignores out-of-order days", function()
	local p = History.Add(History.Add({}, 10, 100), 11, 120)
	History.Add(p, 9, 999)
	eq(#p, 2)
	eq(p[2][2], 120)
end)

test("History serialize round-trip", function()
	local p = History.Add(History.Add({}, 10, 100), 12, 300)
	local back = History.Parse(History.Serialize(p))
	eq(#back, 2)
	eq(back[2][1], 12)
	eq(back[2][2], 300)
end)

test("History.Average covers the last N days only", function()
	local p = {}
	History.Add(p, 1, 1000)
	History.Add(p, 8, 100)
	History.Add(p, 9, 200)
	History.Add(p, 10, 300)
	eq(History.Average(p, 10, 3), 200, "3-day")
	eq(History.Average(p, 10, 100), 400, "all")
	eq(History.Average({}, 10, 3), nil, "empty")
end)

test("History.Condense turns old days into weekly points and keeps recent days", function()
	local p = {}
	for d = 1, 200 do
		History.Add(p, d, d)
	end
	local out = History.Condense(p, 200)
	assert(#out < #p, "should shrink")
	eq(out[#out][1], 200, "latest day kept")
	-- every point before the cutoff falls on a week boundary
	for _, pt in ipairs(out) do
		if pt[1] < 200 - History.KEEP_DAILY then
			eq(pt[1] % 7, 0, "week start")
		end
	end
end)

-- ------------------------------------------------------------------ Value
test("Value.Pick takes the better of AH net and vendor", function()
	local v, src, net = Value.Pick(1000, 900, 0.05)
	eq(v, 950)
	eq(src, "ah")
	eq(net, 950)
	v, src = Value.Pick(1000, 960, 0.05)
	eq(v, 960)
	eq(src, "vendor")
end)

test("Value.Pick: bound items use vendor only; no data gives nil", function()
	local v, src = Value.Pick(1000, 50, 0.05, true)
	eq(v, 50)
	eq(src, "vendor")
	eq(Value.Pick(nil, nil, 0.05), nil)
	eq(select(2, Value.Pick(500, nil, 0)), "ah")
end)

test("Value.Age is human readable", function()
	eq(Value.Age(nil), "never")
	eq(Value.Age(120), "2m")
	eq(Value.Age(3 * 3600), "3h")
	eq(Value.Age(2 * 86400), "2d")
end)

-- ------------------------------------------------------------------ Ledger.Classify
local NOW = 1000
local function h(age, extra)
	extra = extra or {}
	extra.ts = NOW - age
	return extra
end

test("Ledger: merchant sale, purchase and repair", function()
	eq(Ledger.Classify(500, "Merchant", {}, NOW), "vendor_sell")
	eq(Ledger.Classify(-500, "Merchant", {}, NOW), "vendor_buy")
	eq(Ledger.Classify(-500, "Merchant", { repair = h(1) }, NOW), "repair")
	eq(Ledger.Classify(-500, "Merchant", { repair = h(10) }, NOW), "vendor_buy", "stale repair hint")
end)

test("Ledger: auction house deposit, purchase and refund", function()
	local cat, item, qty = Ledger.Classify(-100, "Auctioneer", { deposit = h(1, { itemID = 2589, qty = 20 }) }, NOW)
	eq(cat, "ah_deposit")
	eq(item, 2589)
	eq(qty, 20)
	cat, item = Ledger.Classify(-9000, "Auctioneer", { purchase = h(0, { itemID = 2318, qty = 5 }) }, NOW)
	eq(cat, "ah_purchase")
	eq(item, 2318)
	eq(Ledger.Classify(-9000, "Auctioneer", {}, NOW), "ah_purchase", "no hint")
	eq(Ledger.Classify(300, "Auctioneer", {}, NOW), "ah_refund")
end)

test("Ledger: mail with seller invoice is an AH sale", function()
	local cat, item, qty = Ledger.Classify(5000, "MailInfo", { mail = h(0, { invoiceType = "seller", itemID = 2589, qty = 10 }) }, NOW)
	eq(cat, "ah_sale")
	eq(item, 2589)
	eq(qty, 10)
	eq(Ledger.Classify(5000, "MailInfo", { mail = h(0, {}) }, NOW), "mail_in")
	eq(Ledger.Classify(-30, "MailInfo", {}, NOW), "mail_out")
end)

test("Ledger: loot and quest money win over the open window", function()
	eq(Ledger.Classify(77, "Merchant", { lootMoney = h(0) }, NOW), "loot_gold")
	eq(Ledger.Classify(77, nil, { quest = h(2) }, NOW), "quest")
	eq(Ledger.Classify(-77, nil, { lootMoney = h(0) }, NOW), "other", "loot hint ignored for losses")
end)

test("Ledger: other windows", function()
	eq(Ledger.Classify(-10, "Trainer", {}, NOW), "training")
	eq(Ledger.Classify(-10, "TaxiNode", {}, NOW), "flight")
	eq(Ledger.Classify(10, "TradePartner", {}, NOW), "trade")
	eq(Ledger.Classify(10, nil, {}, NOW), "other")
end)

test("Ledger.ParseRow round-trips rows with and without items", function()
	local ts, cat, copper, item, qty = Ledger.ParseRow("1700000000|ah_sale|5000|2589|10")
	eq(ts, 1700000000)
	eq(cat, "ah_sale")
	eq(copper, 5000)
	eq(item, 2589)
	eq(qty, 10)
	ts, cat, copper, item = Ledger.ParseRow("1700000000|repair|-250||")
	eq(copper, -250)
	eq(item, nil)
end)

test("Ledger.ValueAt finds the balance at a time", function()
	local pts = { { 100, 10 }, { 200, 20 }, { 300, 30 } }
	eq(Ledger.ValueAt(pts, 50), nil)
	eq(Ledger.ValueAt(pts, 100), 10)
	eq(Ledger.ValueAt(pts, 250), 20)
	eq(Ledger.ValueAt(pts, 999), 30)
end)

-- ------------------------------------------------------------------ Earnings.Classify
test("Earnings: gathering casts name the source", function()
	eq(Earnings.Classify("Creature", "Skinning", 1), "skinning")
	eq(Earnings.Classify("GameObject", "Mining", 2), "mining")
	eq(Earnings.Classify("GameObject", "Herb Gathering", 0), "herbalism")
	eq(Earnings.Classify("Item", "Disenchant", 1), "processing")
end)

test("Earnings: without a recent cast the GUID type decides", function()
	eq(Earnings.Classify("Creature", "Skinning", 30), "mob", "stale cast")
	eq(Earnings.Classify("Creature", nil, nil), "mob")
	eq(Earnings.Classify("GameObject", "Fireball", 0), "object")
	eq(Earnings.Classify("Item"), "container")
	eq(Earnings.Classify(nil), "other")
end)

test("Earnings.ParseRow", function()
	local ts, id, qty, src, map, v = Earnings.ParseRow("1700000000|2318|3|skinning|1429|150")
	eq(id, 2318)
	eq(qty, 3)
	eq(src, "skinning")
	eq(map, 1429)
	eq(v, 150)
	ts, id, qty, src, map, v = Earnings.ParseRow("1700000000|0|500|gold||1")
	eq(map, nil)
	eq(id, 0)
end)

-- ------------------------------------------------------------------ Sessions
test("Sessions.Elapsed subtracts paused time, including a running pause", function()
	eq(Sessions.Elapsed({ start = 0, pausedSecs = 0 }, 3600), 3600)
	eq(Sessions.Elapsed({ start = 0, pausedSecs = 600 }, 3600), 3000)
	eq(Sessions.Elapsed({ start = 0, pausedSecs = 600, pausedAt = 3000 }, 3600), 2400)
	eq(Sessions.Elapsed({ start = 0, pausedSecs = 0, stop = 1800 }, 9999), 1800, "stopped")
end)

test("Sessions.Duration", function()
	eq(Sessions.Duration(3725), "1:02:05")
	eq(Sessions.Duration(0), "0:00:00")
end)

-- ------------------------------------------------------------------ Condense
local DAY = 86400

test("Condense.RollLedger rolls old rows into day + category totals", function()
	local rows = {
		(1 * DAY + 10) .. "|vendor_sell|100||",
		(1 * DAY + 20) .. "|vendor_sell|50||",
		(1 * DAY + 30) .. "|repair|-40||",
		(200 * DAY) .. "|ah_sale|999|2589|1",
	}
	local rolled = {}
	local keep = Condense.RollLedger(rows, 100 * DAY, rolled)
	eq(#keep, 1)
	eq(rolled["1|vendor_sell"], 150)
	eq(rolled["1|repair"], -40)
end)

test("Condense.CondenseChar merges roll-ups into existing daily rows", function()
	local now = 200 * DAY
	local c = {
		ledger = { (5 * DAY) .. "|vendor_sell|100||", (now - 10) .. "|quest|5||" },
		ledgerDaily = { "5|vendor_sell|1" },
		earnings = { (5 * DAY) .. "|2318|2|skinning|1|30", (5 * DAY + 5) .. "|2318|3|skinning||40", (now - 5) .. "|2318|1|mob||10" },
		earnDaily = { "5|2318|10|skinning|100" },
		gold = {},
	}
	Condense:CondenseChar(c, now)
	eq(#c.ledger, 1, "recent ledger kept")
	eq(c.ledgerDaily[1], "5|vendor_sell|101")
	eq(#c.earnings, 1, "recent earnings kept")
	-- 10 + 2 + 3 qty; 100 + 2*30 + 3*40 value
	eq(c.earnDaily[1], "5|2318|15|skinning|280")
end)

test("Condense.ThinSeries keeps recent points, hourly then daily for older ones", function()
	local now = 200 * DAY
	local s = {}
	-- 3 points within one hour, 100 days ago (-> 1 daily point after hourly... daily bucket)
	for i = 0, 2 do
		s[#s + 1] = (now - 100 * DAY + i * 60) .. ":" .. i
	end
	-- 3 points within one hour, 10 days ago (-> 1 hourly point)
	for i = 0, 2 do
		s[#s + 1] = (now - 10 * DAY + i * 60) .. ":" .. (10 + i)
	end
	-- 3 recent points (all kept)
	for i = 0, 2 do
		s[#s + 1] = (now - 3600 + i * 60) .. ":" .. (20 + i)
	end
	local out = Condense.ThinSeries(s, now)
	eq(#out, 5)
	eq(out[1]:match(":(%d+)$"), "2", "last point of the day wins")
	eq(out[2]:match(":(%d+)$"), "12", "last point of the hour wins")
end)

test("Compat.Day and Compat.ItemIDFrom", function()
	eq(Compat.Day(DAY * 3 + 5), 3)
	eq(Compat.ItemIDFrom("|cnIQ2:|Hitem:2589::::::::60:::::|h[Linen Cloth]|h|r"), 2589)
	eq(Compat.ItemIDFrom("2318"), 2318)
end)

-- ------------------------------------------------------------------ DB.MergeScope
test("DB.MergeScope keeps the newer price per item and fills missing history", function()
	local from = { prices = { [1] = "100,90,5,2000", [2] = "50,40,1,1000" }, history = { [1] = "10:100:1", [3] = "10:7:1" }, lastFullScan = 2000 }
	local to = { prices = { [1] = "200,190,5,1500", [2] = "60,55,2,3000" }, history = { [1] = "11:200:1" }, lastFullScan = 1500 }
	ns.DB.MergeScope(from, to)
	eq(to.prices[1], "100,90,5,2000", "newer from wins")
	eq(to.prices[2], "60,55,2,3000", "newer target kept")
	eq(to.history[1], "11:200:1", "target history kept")
	eq(to.history[3], "10:7:1", "missing history copied")
	eq(to.lastFullScan, 2000)
end)

-- ------------------------------------------------------------------ Money.Parse
test("Money.Parse reads gold/silver/copper text", function()
	eq(Money.Parse("12g 3s 4c"), 120304)
	eq(Money.Parse("1.5g"), 15000)
	eq(Money.Parse("350s"), 35000)
	eq(Money.Parse("12345"), 12345)
	eq(Money.Parse("1,234g"), 12340000)
	eq(Money.Parse("abc"), nil)
	eq(Money.Parse("5x"), nil)
	eq(Money.Parse(""), nil)
end)

-- ------------------------------------------------------------------ Rules
local Rules = ns.Rules
local RULE = { min = 0.8, normal = 1.0, max = 2.0, undercut = 1, belowMin = "skip" }
local function L(unit, own)
	return { unit = unit, qty = 1, own = own or false }
end

test("Rules.Price undercuts the cheapest other seller", function()
	local p, why = Rules.Price(RULE, 1000, nil, 0.05, { L(950), L(1200) })
	eq(p, 949)
	eq(why, "undercut")
end)

test("Rules.Price posts at normal with no competition, caps at max", function()
	eq(Rules.Price(RULE, 1000, nil, 0.05, {}), 1000)
	eq(Rules.Price(RULE, 1000, nil, 0.05, { L(5000) }), 2000)
end)

test("Rules.Price below minimum: skip, min or normal", function()
	local p, why = Rules.Price(RULE, 1000, nil, 0.05, { L(500) })
	eq(p, nil)
	eq(why, "market below your minimum")
	eq(Rules.Price({ min = 0.8, normal = 1, max = 2, undercut = 1, belowMin = "min" }, 1000, nil, 0, { L(500) }), 800)
	eq(Rules.Price({ min = 0.8, normal = 1, max = 2, undercut = 1, belowMin = "normal" }, 1000, nil, 0, { L(500) }), 1000)
end)

test("Rules.Price never undercuts yourself", function()
	local p, why = Rules.Price(RULE, 1000, nil, 0.05, { L(900, true), L(950) })
	eq(p, 900)
	eq(why, "you are cheapest")
end)

test("Rules.Price never goes below vendor price after the AH cut", function()
	-- vendor 950 / 0.95 = 1000 floor, competition at 900 -> below minimum (floor) -> skip
	eq(Rules.Price(RULE, 1000, 950, 0.05, { L(900) }), nil)
	-- no market history: follow the competition
	eq(Rules.Price(RULE, nil, nil, 0.05, { L(500) }), 499)
	eq(Rules.Price(RULE, nil, nil, 0.05, {}), nil)
end)

test("Rules.Undercut spots cheaper other sellers only", function()
	eq(Rules.Undercut(1000, { L(900, true), L(1100) }), false)
	local u, by = Rules.Undercut(1000, { L(999) })
	eq(u, true)
	eq(by, 999)
end)

-- ------------------------------------------------------------------ Buying
local Buying = ns.Buying
local function C(unit, qty, own)
	return { unit = unit, qty = qty, own = own or false }
end

test("Buying.PlanCommodity buys cheapest first up to need and max price", function()
	local qty, total, worst = Buying.PlanCommodity({ C(10, 5), C(12, 5), C(20, 100) }, 15, 8)
	eq(qty, 8)
	eq(total, 5 * 10 + 3 * 12)
	eq(worst, 12)
	qty = Buying.PlanCommodity({ C(10, 5), C(12, 5, true), C(14, 5), C(20, 100) }, 15, nil)
	eq(qty, 10, "skips own listings, stops at max")
	eq(Buying.PlanCommodity({ C(30, 5) }, 15, nil), 0)
end)

test("Buying.PlanItems picks whole auctions until need is met", function()
	local a = { { unit = 10, qty = 1, auctionID = 1, buyout = 10 }, { unit = 11, qty = 5, auctionID = 2, buyout = 55 },
		{ unit = 11, qty = 1, auctionID = 3, buyout = 11, own = true }, { unit = 50, qty = 1, auctionID = 4, buyout = 50 } }
	local picks, got = Buying.PlanItems(a, 20, 3)
	eq(#picks, 2)
	eq(got, 6)
	picks = Buying.PlanItems(a, 20, nil)
	eq(#picks, 2, "own and overpriced skipped")
end)

test("Buying.SafetyReason flags big spends and overpriced buys", function()
	local s = { spendGold = 500, overMarket = 1.5 }
	eq(Buying.SafetyReason(1000, 100, 100, s), nil)
	assert(Buying.SafetyReason(600 * 10000, 100, 100, s), "big spend")
	eq(Buying.SafetyReason(1000, 160, 100, s), "160% of market price")
end)

-- ------------------------------------------------------------------ Deals
test("Deals.Check finds cheap listings and vendor flips", function()
	local cfg = { pct = 0.6, minProfit = 100, vendorFlips = true }
	local kind, profit = Deals.Check(10000, 5000, nil, 0.05, cfg)
	eq(kind, "cheap")
	eq(profit, 9500 - 5000)
	eq(Deals.Check(10000, 7000, nil, 0.05, cfg), nil, "70% is not a deal")
	kind, profit = Deals.Check(nil, 100, 400, 0.05, cfg)
	eq(kind, "vendor")
	eq(profit, 300)
	eq(Deals.Check(nil, 100, 150, 0.05, cfg), nil, "profit below minimum")
	eq(Deals.Check(10000, 5000, nil, 0.05, { pct = 0.6, minProfit = 0, vendorFlips = false }), "cheap")
end)

-- ------------------------------------------------------------------ Mailbox
test("Mailbox.Classify reads auction mail subjects", function()
	local pats = Mailbox.Patterns({
		AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s", AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s",
		AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s", AUCTION_WON_MAIL_SUBJECT = "Auction won: %s",
		AUCTION_OUTBID_MAIL_SUBJECT = "Outbid on %s",
	})
	eq(Mailbox.Classify("Auction expired: Light Leather (20)", nil, pats), "expired")
	eq(Mailbox.Classify("Auction cancelled: Linen Cloth", nil, pats), "cancelled")
	eq(Mailbox.Classify("Auction won: Fel Leather", nil, pats), "won")
	eq(Mailbox.Classify("anything", "seller", pats), "sold")
	eq(Mailbox.Classify("Hello there", nil, pats), nil)
end)

-- ------------------------------------------------------------------ Earnings.ParseLoot
test("Earnings.ParseLoot reads 'You receive loot' messages only", function()
	local pats = Earnings.LootPatterns({ LOOT_ITEM_SELF = "You receive loot: %s.", LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d." })
	local link = "|cnIQ2:|Hitem:8167::::::::60:::::|h[Turtle Scale]|h|r"
	local l, q = Earnings.ParseLoot("You receive loot: " .. link .. "x5.", pats)
	eq(l, link)
	eq(q, 5)
	l, q = Earnings.ParseLoot("You receive loot: " .. link .. ".", pats)
	eq(l, link)
	eq(q, 1)
	local axe = "|cnIQ0:|Hitem:1:::::|h[Ax of Hexes]|h|r"
	l, q = Earnings.ParseLoot("You receive loot: " .. axe .. "x12.", pats)
	eq(l, axe, "x inside the name")
	eq(q, 12)
	eq(Earnings.ParseLoot("Xen Moonfang receives loot: " .. link .. ".", pats), nil, "someone else's loot")
	local _, _, pushed = Earnings.ParseLoot("You receive loot: " .. link .. "x5.", pats)
	eq(pushed, false, "loot message is not pushed")
	eq(Earnings.ParseLoot("You receive item: " .. link .. ".", pats), nil, "no pushed patterns: ignored")
end)

test("Earnings.ParseLoot flags 'You receive item' (container) messages", function()
	local pats = Earnings.LootPatterns({ LOOT_ITEM_SELF = "You receive loot: %s.", LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d.",
		LOOT_ITEM_PUSHED_SELF = "You receive item: %s.", LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d." })
	local crystal = "|cnIQ1:|Hitem:12363::::::::60:::::|h[Arcane Crystal]|h|r"
	local l, q, pushed = Earnings.ParseLoot("You receive item: " .. crystal .. ".", pats)
	eq(l, crystal)
	eq(q, 1)
	eq(pushed, true)
	l, q, pushed = Earnings.ParseLoot("You receive item: " .. crystal .. "x8.", pats)
	eq(q, 8)
	eq(pushed, true)
	l, q, pushed = Earnings.ParseLoot("You receive loot: " .. crystal .. "x2.", pats)
	eq(q, 2)
	eq(pushed, false)
end)

test("Value.IsWorthless: bound, no vendor price, no auction data", function()
	eq(Value.IsWorthless(0, 1, false), true, "soulbound quest-style item")
	eq(Value.IsWorthless(0, 4, false), true, "quest item")
	eq(Value.IsWorthless(0, 0, false), false, "tradeable: may get an AH price")
	eq(Value.IsWorthless(0, 1, true), false, "has auction data")
	eq(Value.IsWorthless(175, 1, false), false, "vendor price")
	eq(Value.IsWorthless(nil, nil, false), false, "item info not loaded yet")
end)

test("DB.KnownServerType maps listed server ids", function()
	eq(ns.DB.KnownServerType(6794), "PvE", "US PvE (Lumi's server)")
	eq(ns.DB.KnownServerType("6798"), "PvP", "string id from the GUID")
	eq(ns.DB.KnownServerType(7055), "PvE-RP")
	eq(ns.DB.KnownServerType(6951), "PvP-RP", "EU RP-PvP")
	eq(ns.DB.KnownServerType(1), nil, "unknown id")
	eq(ns.DB.KnownServerType(nil), nil)
end)

test("Rules.Explain says why an item is skipped and how to change it", function()
	local rule = { min = 0.8, normal = 1.0, max = 2.0, undercut = 1, belowMin = "skip" }
	local listings = { { unit = 500, qty = 3, own = false } }
	local price, reason = Rules.Price(rule, 950, 100, 0.05, listings)
	eq(price, nil)
	local lines = Rules.Explain("Default", rule, 950, 100, 0.05, listings, true, price, reason)
	local text = table.concat(lines, "\n")
	assert(text:find("Rule: Default", 1, true), text)
	assert(text:find("Lowest other seller: 5s", 1, true), text)
	assert(text:find("minimum 7s 60c", 1, true), text)
	assert(text:find("Skipped", 1, true), text)
	assert(text:find("When below minimum", 1, true), text)
	lines = Rules.Explain("Default", rule, 950, 100, 0.05, nil, false, 950, "not checked yet")
	text = table.concat(lines, "\n")
	assert(text:find("not checked yet", 1, true), text)
	assert(text:find("Post at 9s 50c", 1, true), text)
end)

test("Widgets.SortValue sorts by what a cell shows", function()
	local SV = ns.Widgets.SortValue
	eq(SV("|cffffd100~|r2|cffffd700g|r 92|cffc7c7cfs|r", true), 29200, "estimate money")
	eq(SV("5|cffc7c7cfs|r 0|cffeda55fc|r", true), 500)
	eq(SV("|cffff6060skip|r", true), nil, "skip sorts last")
	eq(SV("1,234", true), 1234)
	eq(SV("-3|cffffd700g|r", true), -30000)
	eq(SV("|cff1eff00|Hitem:1:::|h[Pristine Scale]|h|r", false), "pristine scale]")
	eq(SV("|cff33ff99[x]|r", false), "x]")
end)

-- ------------------------------------------------------------------ crafting
test("RecipeDB encodes and decodes a recipe", function()
	local RDB = ns.RecipeDB
	local r = { id = 19047, prof = "Leatherworking", skill = 165, out = 15564, qmin = 1, qmax = 1,
		reagents = { { 8170, 4 }, { 8343, 1 } }, name = "Rugged Armor Kit" }
	local back = RDB.Decode(19047, RDB.Encode(r))
	eq(back.prof, "Leatherworking")
	eq(back.out, 15564)
	eq(#back.reagents, 2)
	eq(back.reagents[1][1], 8170)
	eq(back.reagents[1][2], 4)
	eq(back.name, "Rugged Armor Kit")
	local ench = RDB.Decode(7418, RDB.Encode({ id = 7418, prof = "Enchanting", skill = 333, reagents = { { 10940, 1 } }, name = "Enchant Bracer" }))
	eq(ench.out, nil, "enchants make no item")
	eq(RDB.Yield({ qmin = 1, qmax = 3 }), 2)
end)

test("Cost picks the cheapest source and crafts intermediates", function()
	local Cost = ns.Cost
	-- Bar (2840) made from 1 ore (2770); armor (100) needs 2 bars + 1 thread (2320).
	local bar = { id = 1, out = 2840, qmin = 1, qmax = 1, reagents = { { 2770, 1 } } }
	local armor = { id = 2, out = 100, qmin = 1, qmax = 1, reagents = { { 2840, 2 }, { 2320, 1 } } }
	local prices = { [2770] = 30, [2840] = 80, [2320] = 50 }
	local ctx = {
		buy = function(id) return prices[id] end,
		vendorBuy = function(id) return id == 2320 and 10 or nil end,
		makers = function(id) return id == 2840 and { bar } or nil end,
		sell = function(id) return id == 100 and 500 or nil end,
	}
	local e = Cost.Evaluate(armor, ctx)
	eq(e.cost, 2 * 30 + 10, "bars crafted from ore, thread from the vendor")
	eq(e.value, 500)
	eq(e.profit, 430)
	eq(e.parts[1].source, "craft")
	eq(e.parts[2].source, "vendor")
	-- A reagent with no price anywhere leaves the cost incomplete.
	local odd = { id = 3, out = 101, reagents = { { 9999, 1 } } }
	local e2 = Cost.Evaluate(odd, ctx)
	eq(e2.cost, nil)
	eq(e2.missing, true)
end)

test("Cost survives recipe loops", function()
	local Cost = ns.Cost
	local a = { id = 1, out = 10, reagents = { { 11, 1 } } }
	local b = { id = 2, out = 11, reagents = { { 10, 1 } } }
	local ctx = {
		buy = function(id) return id == 10 and 100 or nil end,
		makers = function(id) return id == 10 and { a } or (id == 11 and { b } or nil) end,
	}
	local cost, source = Cost.Item(11, ctx)
	eq(cost, 100, "11 is made from 10, which is bought")
	eq(source, "craft")
end)

test("Craft queue totals expand intermediates", function()
	local Q = ns.CraftQueue
	local bar = { id = 1, out = 2840, qmin = 1, qmax = 1, reagents = { { 2770, 2 } } }
	local armor = { id = 2, out = 100, qmin = 1, qmax = 1, reagents = { { 2840, 3 }, { 2320, 1 } } }
	local need, extra = Q.Totals({ { armor, 2 } }, function(id) return id == 2840 and bar or nil end)
	eq(need[2840], nil, "bars are crafted, not bought")
	eq(need[2770], 12, "6 bars x 2 ore")
	eq(need[2320], 2)
	eq(#extra, 1)
	eq(extra[1][2], 6)
end)

test("SellThrough counts outcomes inside the window", function()
	local ST = ns.SellThrough
	local now = 1000000
	local rows = {
		(now - 100) .. "|5|20|sold|1000",
		(now - 200) .. "|5|20|sold|1000",
		(now - 300) .. "|5|20|expired|0",
		(now - 400) .. "|5|20|cancelled|0",
		(now - 40 * 86400) .. "|5|20|sold|1000", -- outside 30 days
		(now - 50) .. "|6|1|posted|500",
	}
	local s = ST.Build(rows, now, 30)
	eq(s[5].sold, 2)
	eq(s[5].failed, 2)
	eq(s[5].rate, 0.5)
	eq(s[5].soldQty, 40)
	eq(s[6].rate, nil, "posted only: no outcome yet")
	eq(ST.Text(s[6]), nil)
	assert(ST.Text(s[5]):find("50%%"), ST.Text(s[5]))
end)

test("Disenchant estimates follow quality and level", function()
	local D = ns.Disenchant
	local green = D.Expected(2, 58, false)
	eq(green[1][1], 16204, "Illusion Dust")
	eq(green[1][2], 0.75)
	local weapon = D.Expected(2, 58, true)
	eq(weapon[1][2], 0.20, "weapons swap dust and essence")
	eq(weapon[2][2], 0.75)
	local blue = D.Expected(3, 60, false)
	eq(blue[1][1], 14344, "Large Brilliant Shard")
	eq(D.Expected(4, 60, false)[1][1], 20725, "Nexus Crystal")
	eq(D.Expected(1, 60, false), nil, "white items can't be disenchanted")
	local v = D.Value({ { 1, 0.5, 2 }, { 2, 0.5, 1 } }, function(id) return id == 1 and 100 or nil end)
	eq(v, 100)
end)

test("RecipeDB.CanMake counts crafts from reagents in hand", function()
	local r = { reagents = { { 1, 4 }, { 2, 1 } } }
	local have = { [1] = 9, [2] = 5 }
	eq(ns.RecipeDB.CanMake(r, function(id) return have[id] end), 2, "9 / 4 = 2")
	have[2] = 0
	eq(ns.RecipeDB.CanMake(r, function(id) return have[id] end), 0)
	eq(ns.RecipeDB.CanMake({ reagents = {} }, function() return 0 end), 0)
end)

test("Disenchant.Lines lists results, most likely first", function()
	local l = ns.Disenchant.Lines({ { 1, 0.2, 1.5 }, { 2, 0.75, 2 }, { 3, 0.005, 1 } })
	eq(l[1][1], 2)
	eq(l[1][2], "75%")
	eq(l[1][3], "2")
	eq(l[2][3], "1-2", "average 1.5 shown as a range")
	eq(l[3][2], "0.5%")
end)

test("Cost counts owned reagents against the quantity needed", function()
	local Cost = ns.Cost
	local r = { id = 9, out = 50, reagents = { { 1, 10 }, { 2, 20 }, { 3, 4 } } }
	local have = { [1] = 5, [2] = 30 }
	local ctx = {
		buy = function(id) return ({ [1] = 100, [2] = 10, [3] = 7 })[id] end,
		owned = function(id) return have[id] end,
	}
	local e = Cost.Evaluate(r, ctx)
	eq(e.cost, 5 * 100 + 0 + 4 * 7, "5 of 10 owned, all 20 owned, none of 4 owned")
	eq(e.parts[1].owned, 5)
	eq(e.parts[1].buy, 5)
	eq(Cost.FromText(e.parts[1]), "5 own+AH")
	eq(Cost.FromText(e.parts[2]), "owned")
	eq(Cost.FromText(e.parts[3]), "AH")
	local lines = Cost.Explain(e.parts[1], tostring)
	eq(lines[1], "Need 10. You have 5, counted as free.")
	eq(lines[2], "5 bought on the AH at 100 each = 500.")
end)

-- ------------------------------------------------------------------ inventory, goals, export, sharing
test("Locale returns the English text when there is no translation", function()
	eq(ns.L["Full scan"], "Full scan")
	ns.Locale:Register("xxXX", { ["Full scan"] = "nope" })
	eq(ns.L["Full scan"], "Full scan", "other languages are ignored")
end)

test("Inventory packs and unpacks item counts", function()
	local Inv = ns.Inventory
	local s = Inv.Pack({ [20] = 3, [5] = 1, [7] = 0 })
	eq(s, "5:1,20:3", "sorted, zero counts dropped")
	local m = Inv.Unpack(s)
	eq(m[5], 1)
	eq(m[20], 3)
	eq(Inv.Unpack(nil)[5], nil)
	local a = Inv.PackAuctions({ [9] = { 2, 5000 } })
	eq(a, "9:2:5000")
	eq(Inv.UnpackAuctions(a)[9][2], 5000)
end)

test("Inventory.WorthOf adds gold, mail gold, items and auctions after the cut", function()
	local Inv = ns.Inventory
	local inv = { bags = "1:2,2:1", bank = "1:1", mail = "3:4", auctions = "1:5:10000", mailMoney = 50 }
	local w = Inv.WorthOf(inv, 1000, function(id) return ({ [1] = 100, [3] = 10 })[id] end, 0.05)
	eq(w.gold, 1050)
	eq(w.items, 3 * 100 + 4 * 10, "item 2 has no value")
	eq(w.unpriced, 1)
	eq(w.auctions, 9500)
	eq(w.total, 1050 + 340 + 9500)
	eq(Inv.WorthOf(nil, 7, function() end, 0).total, 7, "a character with no inventory yet")
end)

test("Inventory.Owners lists characters, this one first, with live bags and bank", function()
	local Inv = ns.Inventory
	local chars = {
		["Alt One"] = { inv = { bags = "5:2", bank = "5:10", mail = "5:1" } },
		["Main Char"] = { inv = { bags = "5:1", auctions = "5:3:300" } },
		["Nobody Here"] = { inv = { bags = "6:1" } },
	}
	local o = Inv.Owners(chars, 5, { char = "Main Char", bags = 4, bank = 0 })
	eq(#o, 2)
	eq(o[1].char, "Main Char")
	eq(o[1].total, 4 + 3, "live bags replace the saved ones; auctions kept")
	eq(o[2].total, 13)
	eq(Inv.WhereText(o[2]), "bags 2, bank 10, mail 1")
	eq(Inv.WhereText(o[1]), "bags 4, AH 3")
end)

test("Goals: progress, growth per day and time left", function()
	local G = ns.Goals
	eq(G.Progress(50, 200), 0.25)
	eq(G.Progress(300, 200), 1)
	eq(G.RatePerDay({ { 0, 100 }, { 3600, 200 } }), nil, "under a day of data")
	eq(G.RatePerDay({ { 0, 100 }, { 2 * 86400, 300 } }), 100)
	eq(G.SecondsLeft(500, 400, 10), 0)
	eq(G.SecondsLeft(100, 400, 100), 3 * 86400)
	eq(G.SecondsLeft(100, 400, -5), nil, "shrinking never gets there")
	eq(G.SecondsLeft(100, 400, nil), nil)
end)

test("Export.CSV quotes commas, quotes and blanks", function()
	local s = ns.Export.CSV({ "A", "B" }, { { 1, 'say "hi", ok' }, { nil, 2 } })
	eq(s, 'A,B\n1,"say ""hi"", ok"\n,2')
end)

test("Export.Text pads columns and right-aligns numbers", function()
	local s = ns.Export.Text({ "Item", "N" }, { { "Linen", 5 }, { "Silk", 120 } }, { false, true })
	eq(s, "Item     N\n-----  ---\nLinen    5\nSilk   120")
end)

test("PriceDB.VariantKey tells item versions apart", function()
	local V = ns.PriceDB.VariantKey
	eq(V("|cff1eff00|Hitem:15210:0:0:0:0:0:0:0:60:0:0:0:0|h[Raider's Shortsword]|h|r"), nil, "plain item")
	eq(V("|Hitem:15210:0:0:0:0:0:-19:12345:60:0:0:0:0|h"), "15210s-19", "suffix; unique ID and level ignored")
	eq(V("|Hitem:15210:0:0:0:0:0:-19:999:42:0:0:0:0|h"), "15210s-19", "same version, other copy")
	eq(V("item:100::::::::60::::2:7:3"), "100b3.7", "bonus IDs sorted")
	eq(V(nil), nil)
end)

test("Sync encodes prices and keeps only newer, sensible ones", function()
	local S = ns.Sync
	local items = S.Decode(S.Encode({ { 5, "100,90,3,1000" }, { 7, "50,40,1,2000" } }))
	eq(#items, 2)
	eq(items[1].id, 5)
	eq(items[2].seen, 2000)
	local now = 10000
	local old = { market = 100, seen = 500 }
	eq(S.Accept(old, { market = 120, seen = 600 }, now), true)
	eq(S.Accept(old, { market = 120, seen = 500 }, now), false, "not newer")
	eq(S.Accept(old, { market = 600, seen = 600 }, now), false, "more than 5x the local price")
	eq(S.Accept(old, { market = 19, seen = 600 }, now), false, "less than a fifth")
	eq(S.Accept(nil, { market = 19, seen = 600 }, now), true, "new item")
	eq(S.Accept(nil, { market = 19, seen = now + 7200 }, now), false, "clock in the future")
	local sel = S.Select({ [3] = "1,1,1,100", [4] = "1,1,1,900", [2] = "1,1,1,950" }, 500, 1000)
	eq(#sel, 2)
	eq(sel[1][1], 2, "sorted by item")
end)

-- ------------------------------------------------------------------ report
print(string.format("%d passed, %d failed", passed, #failed))
for _, f in ipairs(failed) do
	print("FAIL " .. f)
end
return #failed
