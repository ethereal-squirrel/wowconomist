-- Gold tracking: balance series and a categorised transaction ledger.
-- Each money change is classified from the open interaction (merchant, mail, AH, ...) plus short-lived
-- hints set by hooks (repair, AH purchase/post, mail money taken with its invoice, loot/quest money).
--   char.gold        = { "ts:copper", ... }            balance series
--   char.ledger      = { "ts|cat|copper|itemID|qty" }   detailed rows (last 90 days)
--   char.ledgerDaily = { "day|cat|copper" }            older rows rolled up by Condense
local _, ns = ...
local Compat = ns.Compat

local Ledger = {}
ns.Ledger = Ledger

Ledger.CATEGORIES = {
	{ "vendor_sell", "Vendor sales" },
	{ "vendor_buy", "Vendor purchases" },
	{ "repair", "Repairs" },
	{ "ah_sale", "AH sales" },
	{ "ah_purchase", "AH purchases" },
	{ "ah_deposit", "AH deposits" },
	{ "ah_refund", "AH refunds" },
	{ "loot_gold", "Looted gold" },
	{ "quest", "Quest rewards" },
	{ "mail_in", "Mail received" },
	{ "mail_out", "Mail sent / postage" },
	{ "trade", "Player trades" },
	{ "training", "Training" },
	{ "flight", "Flight paths" },
	{ "guildbank", "Guild bank" },
	{ "bank", "Bank" },
	{ "other", "Other" },
}
Ledger.LABEL = {}
for _, c in ipairs(Ledger.CATEGORIES) do
	Ledger.LABEL[c[1]] = c[2]
end

local HINT_TTL = 3

local function fresh(h, now)
	return h and (now - h.ts) <= HINT_TTL
end

-- Pure classifier (unit-tested). Returns cat, itemID, qty.
--  interaction: Enum.PlayerInteractionType name or nil
--  hints: { lootMoney, quest, repair, purchase, deposit, mail } each { ts = ..., itemID, qty, invoiceType }
function Ledger.Classify(delta, interaction, hints, now)
	if delta > 0 and fresh(hints.lootMoney, now) then
		return "loot_gold"
	end
	if delta > 0 and fresh(hints.quest, now) then
		return "quest"
	end
	if interaction == "Merchant" then
		if delta < 0 then
			return fresh(hints.repair, now) and "repair" or "vendor_buy"
		end
		return "vendor_sell"
	elseif interaction == "Auctioneer" then
		if delta < 0 then
			if fresh(hints.deposit, now) then
				return "ah_deposit", hints.deposit.itemID, hints.deposit.qty
			end
			local p = fresh(hints.purchase, now) and hints.purchase
			return "ah_purchase", p and p.itemID, p and p.qty
		end
		return "ah_refund"
	elseif interaction == "MailInfo" then
		if delta > 0 then
			local m = fresh(hints.mail, now) and hints.mail
			if m and m.invoiceType == "seller" then
				return "ah_sale", m.itemID, m.qty
			elseif m and m.invoiceType == "buyer" then
				return "ah_refund", m.itemID, m.qty
			end
			return "mail_in"
		end
		return "mail_out"
	elseif interaction == "TradePartner" then
		return "trade"
	elseif interaction == "Trainer" then
		return "training"
	elseif interaction == "TaxiNode" then
		return "flight"
	elseif interaction == "GuildBanker" then
		return "guildbank"
	elseif interaction == "Banker" or interaction == "AccountBanker" then
		return "bank"
	end
	return "other"
end

-- ------------------------------------------------------------------ runtime
local frame = CreateFrame("Frame")
local hints = {}
local interaction

local function hint(name, data)
	data = data or {}
	data.ts = GetTime()
	hints[name] = data
end

local function itemFromLocation(loc)
	local ok, id = pcall(C_Item.GetItemID, loc)
	return ok and id or nil
end

function Ledger:Enable()
	self.char = ns.DB:Char()
	-- Learn names of items posted before names were remembered, so their sale mail can be matched.
	local seen = {}
	for _, row in ipairs(self.char.ledger) do
		local _, cat, _, itemID = Ledger.ParseRow(row)
		if cat == "ah_deposit" and itemID and not seen[itemID] then
			seen[itemID] = true
			ns.Value:RememberName(itemID)
		end
	end
	self.lastMoney = GetMoney()
	self.char.money = self.lastMoney
	self:AddGoldPoint(self.lastMoney, true)

	for _, ev in ipairs({
		"PLAYER_MONEY", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
		"QUEST_TURNED_IN", "CHAT_MSG_MONEY", "LOOT_READY", "LOOT_CLOSED",
	}) do
		Compat.SafeRegister(frame, ev)
	end
	frame:SetScript("OnEvent", function(_, event, ...)
		Compat.SafeCall("ledger " .. event, self.OnEvent, self, event, ...)
	end)

	-- Hooks that tell us what a money change was for.
	if RepairAllItems then
		hooksecurefunc("RepairAllItems", function()
			hint("repair")
		end)
	end
	if TakeInboxMoney then
		hooksecurefunc("TakeInboxMoney", function(i)
			self:HintMail(i)
		end)
	end
	if AutoLootMailItem then
		hooksecurefunc("AutoLootMailItem", function(i)
			self:HintMail(i)
		end)
	end
	local AH = C_AuctionHouse
	if AH then
		if AH.ConfirmCommoditiesPurchase then
			hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function(itemID, qty)
				hint("purchase", { itemID = itemID, qty = qty })
			end)
		end
		if AH.PlaceBid then
			hooksecurefunc(AH, "PlaceBid", function(auctionID)
				local info = AH.GetAuctionInfoByID and AH.GetAuctionInfoByID(auctionID)
				hint("purchase", { itemID = info and info.itemKey and info.itemKey.itemID, qty = info and info.quantity or 1 })
			end)
		end
		if AH.PostItem then
			hooksecurefunc(AH, "PostItem", function(loc, _, qty)
				local itemID = itemFromLocation(loc)
				ns.Value:RememberName(itemID)
				hint("deposit", { itemID = itemID, qty = qty })
			end)
		end
		if AH.PostCommodity then
			hooksecurefunc(AH, "PostCommodity", function(loc, _, qty)
				local itemID = itemFromLocation(loc)
				ns.Value:RememberName(itemID)
				hint("deposit", { itemID = itemID, qty = qty })
			end)
		end
	end
end

-- Read the invoice before the mail's money is taken (the hook runs right after the call is issued).
function Ledger:HintMail(i)
	local data = {}
	if GetInboxInvoiceInfo then
		local invoiceType, itemName, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
		if invoiceType and not Compat.IsSecret(invoiceType) then
			data.invoiceType = invoiceType
			data.qty = count
			data.itemID = ns.Value:ItemIDByName(itemName)
		end
	end
	hint("mail", data)
end

function Ledger:OnEvent(event, arg1)
	if event == "PLAYER_MONEY" then
		local now = GetMoney()
		if Compat.IsSecret(now) then
			return
		end
		local delta = now - (self.lastMoney or now)
		self.lastMoney = now
		self.char.money = now
		if delta ~= 0 then
			local cat, itemID, qty = Ledger.Classify(delta, interaction, hints, GetTime())
			self:Record(cat, delta, itemID, qty)
			-- The coin chat message can arrive just after the money: remember an unexplained gain.
			self.lastOther = (cat == "other" and delta > 0) and { row = #self.char.ledger, delta = delta, t = GetTime() } or nil
			self:AddGoldPoint(now)
			ns.WC:SendMessage("WC_MONEY", cat, delta)
		end
	elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
		interaction = Compat.EnumName(Enum.PlayerInteractionType, arg1)
	elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
		if interaction == Compat.EnumName(Enum.PlayerInteractionType, arg1) then
			-- Money from the last action can arrive just after the window closes.
			local closing = interaction
			C_Timer.After(1, function()
				if interaction == closing then
					interaction = nil
				end
			end)
		end
	elseif event == "QUEST_TURNED_IN" then
		hint("quest")
	elseif event == "CHAT_MSG_MONEY" then
		hint("lootMoney")
		local lo = self.lastOther
		if lo and GetTime() - lo.t <= 1.5 then
			self.lastOther = nil
			local rows = self.char.ledger
			if rows[lo.row] then
				rows[lo.row] = rows[lo.row]:gsub("|other|", "|loot_gold|", 1)
			end
			ns.WC:SendMessage("WC_MONEY", "loot_gold", lo.delta)
		end
	elseif event == "LOOT_READY" then
		for slot = 1, GetNumLootItems() do
			if GetLootSlotType(slot) == Enum.LootSlotType.Money then
				hint("lootMoney")
				hints.lootMoney.ts = GetTime() + 60 -- valid while the loot window is open
			end
		end
	elseif event == "LOOT_CLOSED" then
		if hints.lootMoney then
			hints.lootMoney.ts = math.min(hints.lootMoney.ts, GetTime())
		end
	end
end

function Ledger:Record(cat, copper, itemID, qty)
	local rows = self.char.ledger
	rows[#rows + 1] = string.format("%d|%s|%d|%s|%s", time(), cat, copper, itemID or "", qty or "")
end

-- At most one balance point per minute (the latest wins).
function Ledger:AddGoldPoint(copper, force)
	local series = self.char.gold
	local now = time()
	local last = series[#series]
	local lastTs = last and tonumber(last:match("^(%d+)"))
	if lastTs and now - lastTs < 60 and not force then
		series[#series] = now .. ":" .. copper
	else
		series[#series + 1] = now .. ":" .. copper
	end
end

-- ------------------------------------------------------------------ queries
function Ledger.ParseRow(s)
	local ts, cat, copper, itemID, qty = string.match(s, "^(%d+)|([%w_]+)|(%-?%d+)|(%d*)|(%d*)$")
	if not ts then
		return nil
	end
	return tonumber(ts), cat, tonumber(copper), tonumber(itemID), tonumber(qty)
end

local function charsFor(charKey)
	local all = ns.DB:AllChars()
	if charKey then
		return { [charKey] = all[charKey] }
	end
	return all
end

-- Totals per category in [from, to]; charKey nil = whole account.
-- Returns byCat = { cat = copper }, income, expense, recent (newest first, up to `limit` rows).
function Ledger:Summary(from, to, charKey, limit)
	local byCat, income, expense, recent = {}, 0, 0, {}
	for key, c in pairs(charsFor(charKey)) do
		for _, s in ipairs(c.ledger or {}) do
			local ts, cat, copper, itemID, qty = Ledger.ParseRow(s)
			if ts and ts >= from and ts <= to then
				byCat[cat] = (byCat[cat] or 0) + copper
				if copper > 0 then
					income = income + copper
				else
					expense = expense - copper
				end
				recent[#recent + 1] = { ts = ts, cat = cat, copper = copper, itemID = itemID, qty = qty, char = key }
			end
		end
		for _, s in ipairs(c.ledgerDaily or {}) do
			local day, cat, copper = string.match(s, "^(%d+)|([%w_]+)|(%-?%d+)$")
			local ts = day and tonumber(day) * 86400
			if ts and ts >= from and ts <= to then
				copper = tonumber(copper)
				byCat[cat] = (byCat[cat] or 0) + copper
				if copper > 0 then
					income = income + copper
				else
					expense = expense - copper
				end
			end
		end
	end
	table.sort(recent, function(a, b)
		return a.ts > b.ts
	end)
	if limit then
		for i = #recent, limit + 1, -1 do
			recent[i] = nil
		end
	end
	return byCat, income, expense, recent
end

local function parseSeries(series)
	local out = {}
	for i, s in ipairs(series or {}) do
		local ts, copper = string.match(s, "^(%d+):(%-?%d+)$")
		out[i] = { tonumber(ts), tonumber(copper) }
	end
	return out
end

-- Balance at time t from a parsed series (last point at or before t), or nil.
function Ledger.ValueAt(points, t)
	local lo, hi, best = 1, #points, nil
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if points[mid][1] <= t then
			best = points[mid][2]
			lo = mid + 1
		else
			hi = mid - 1
		end
	end
	return best
end

-- Gold over time sampled into `buckets` points: { {t, copper}, ... }. charKey nil = account total.
function Ledger:GoldSeries(from, to, buckets, charKey)
	return self:Series("gold", from, to, buckets, charKey)
end

-- Any "ts:copper" series saved per character (gold, worth), sampled the same way.
function Ledger:Series(field, from, to, buckets, charKey)
	local parsed = {}
	for _, c in pairs(charsFor(charKey)) do
		parsed[#parsed + 1] = parseSeries(c[field])
	end
	local out = {}
	local step = (to - from) / math.max(buckets - 1, 1)
	for b = 0, buckets - 1 do
		local t = from + step * b
		local total, any = 0, false
		for _, points in ipairs(parsed) do
			local v = Ledger.ValueAt(points, t)
			if v then
				total = total + v
				any = true
			end
		end
		if any then
			out[#out + 1] = { t, total }
		end
	end
	return out
end
