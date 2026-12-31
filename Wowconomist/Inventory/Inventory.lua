-- Inventory across characters and net worth.
-- Each character's items are saved when the game shows them: bags at any time, the bank while it is
-- open, mail while the mailbox is open, and auctions when the auction house lists them.
--   char.inv = { bags = "id:n,...", bank = "...", mail = "...", auctions = "id:qty:buyout,...",
--                mailMoney = copper, ts = { bags = t, bank = t, mail = t, auctions = t } }
--   char.worth = { "ts:copper", ... }   net worth over time (at most one point per 10 minutes)
-- Net worth = gold (including gold waiting in the mail) + items at their Wowconomist value +
-- auctions at their buyout after the AH cut.
local _, ns = ...
local Compat = ns.Compat

local Inventory = {}
ns.Inventory = Inventory

Inventory.LOCATIONS = { "bags", "bank", "mail", "auctions" }
Inventory.WORTH_STEP = 600

-- ------------------------------------------------------------------ pure helpers (unit-tested)
-- map[itemID] = count  <->  "id:n,id:n" (sorted by itemID so saved data stays stable)
function Inventory.Pack(map)
	local ids = {}
	for id, n in pairs(map) do
		if n and n > 0 then
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	local parts = {}
	for i, id in ipairs(ids) do
		parts[i] = id .. ":" .. map[id]
	end
	return table.concat(parts, ",")
end

function Inventory.Unpack(s)
	local map = {}
	for id, n in string.gmatch(s or "", "(%d+):(%d+)") do
		map[tonumber(id)] = (map[tonumber(id)] or 0) + tonumber(n)
	end
	return map
end

-- map[itemID] = { qty, buyout total }  <->  "id:qty:buyout,..."
function Inventory.PackAuctions(map)
	local ids = {}
	for id in pairs(map) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	local parts = {}
	for i, id in ipairs(ids) do
		parts[i] = id .. ":" .. map[id][1] .. ":" .. map[id][2]
	end
	return table.concat(parts, ",")
end

function Inventory.UnpackAuctions(s)
	local map = {}
	for id, q, b in string.gmatch(s or "", "(%d+):(%d+):(%d+)") do
		id = tonumber(id)
		local e = map[id] or { 0, 0 }
		e[1], e[2] = e[1] + tonumber(q), e[2] + tonumber(b)
		map[id] = e
	end
	return map
end

-- Net worth of one character. valueFn(itemID) -> copper per unit or nil.
-- Returns { total, gold, items, auctions, unpriced } (unpriced = item kinds with no value).
function Inventory.WorthOf(inv, money, valueFn, cut)
	local out = { gold = (money or 0) + ((inv and inv.mailMoney) or 0), items = 0, auctions = 0, unpriced = 0 }
	if inv then
		local seen = {}
		for _, loc in ipairs({ "bags", "bank", "mail" }) do
			for id, n in pairs(Inventory.Unpack(inv[loc])) do
				local v = valueFn(id)
				if v then
					out.items = out.items + v * n
				elseif not seen[id] then
					seen[id] = true
					out.unpriced = out.unpriced + 1
				end
			end
		end
		local buyout = 0
		for _, e in pairs(Inventory.UnpackAuctions(inv.auctions)) do
			buyout = buyout + e[2]
		end
		out.auctions = math.floor(buyout * (1 - (cut or 0)) + 0.5)
	end
	out.total = out.gold + out.items + out.auctions
	return out
end

-- Where one item is, per character: { { char, bags, bank, mail, auctions, total }, ... }, largest first.
-- live (optional) replaces one character's bags/bank with live counts ({ char = key, bags = n, bank = n })
-- and puts that character first.
function Inventory.Owners(chars, itemID, live)
	local out = {}
	for key, c in pairs(chars) do
		local inv = c.inv
		if inv or (live and live.char == key) then
			local e = { char = key, bags = 0, bank = 0, mail = 0, auctions = 0 }
			if inv then
				e.bags = Inventory.Unpack(inv.bags)[itemID] or 0
				e.bank = Inventory.Unpack(inv.bank)[itemID] or 0
				e.mail = Inventory.Unpack(inv.mail)[itemID] or 0
				local a = Inventory.UnpackAuctions(inv.auctions)[itemID]
				e.auctions = a and a[1] or 0
			end
			if live and live.char == key then
				e.bags, e.bank = live.bags, live.bank
			end
			e.total = e.bags + e.bank + e.mail + e.auctions
			if e.total > 0 then
				out[#out + 1] = e
			end
		end
	end
	local me = live and live.char
	table.sort(out, function(a, b)
		if (a.char == me) ~= (b.char == me) then
			return a.char == me
		end
		if a.total ~= b.total then
			return a.total > b.total
		end
		return a.char < b.char
	end)
	return out
end

-- "bags 3, bank 2, mail 1, AH 4" for the parts that are not zero.
function Inventory.WhereText(e)
	local parts = {}
	for _, p in ipairs({ { "bags", "bags" }, { "bank", "bank" }, { "mail", "mail" }, { "auctions", "AH" } }) do
		if (e[p[1]] or 0) > 0 then
			parts[#parts + 1] = ns.L[p[2]] .. " " .. e[p[1]]
		end
	end
	return table.concat(parts, ", ")
end

-- Where one item is across all characters, with this character's bags and bank read live.
function Inventory:OwnersOf(itemID)
	local all = C_Item.GetItemCount(itemID, true) or 0
	local bags = C_Item.GetItemCount(itemID, false) or 0
	return Inventory.Owners(ns.DB:AllChars(), itemID, { char = Compat.CharKey(), bags = bags, bank = math.max(0, all - bags) })
end

-- ------------------------------------------------------------------ capture
local frame = CreateFrame("Frame")
local bankOpen, mailOpen = false, false
local BAGS, BANK

local function bagLists()
	if BAGS then
		return BAGS, BANK
	end
	BAGS, BANK = {}, {}
	local seenBag, seenBank = {}, {}
	local function add(list, seen, id)
		if id and not seen[id] then
			seen[id] = true
			list[#list + 1] = id
		end
	end
	local E = Enum and Enum.BagIndex
	if type(E) == "table" then
		for name, id in pairs(E) do
			if type(id) == "number" then
				if name == "Backpack" or name:match("^Bag_%d") or name == "ReagentBag" then
					add(BAGS, seenBag, id)
				elseif name == "Bank" or name:match("^BankBag_%d") or name == "Reagentbank" or name:match("^CharacterBankTab_%d") then
					add(BANK, seenBank, id)
				end
			end
		end
	end
	if #BAGS == 0 then
		for id = 0, (NUM_BAG_SLOTS or 4) do
			add(BAGS, seenBag, id)
		end
	end
	if #BANK == 0 then
		add(BANK, seenBank, -1)
		local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
		for id = first, first + (NUM_BANKBAGSLOTS or 7) - 1 do
			add(BANK, seenBank, id)
		end
	end
	return BAGS, BANK
end

local function readContainers(list)
	local map = {}
	for _, bag in ipairs(list) do
		local n = C_Container.GetContainerNumSlots(bag) or 0
		for slot = 1, n do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and info.stackCount then
				map[info.itemID] = (map[info.itemID] or 0) + info.stackCount
			end
		end
	end
	return map
end

function Inventory:Inv()
	local c = ns.DB:Char()
	c.inv = c.inv or { ts = {} }
	c.inv.ts = c.inv.ts or {}
	return c.inv, c
end

local function changed()
	if Inventory.worthTimer then
		Inventory.worthTimer:Cancel()
	end
	Inventory.worthTimer = C_Timer.NewTimer(5, function()
		Inventory.worthTimer = nil
		Compat.SafeCall("net worth", Inventory.RecordWorth, Inventory)
	end)
	ns.WC:SendMessage("WC_INVENTORY_UPDATED")
end

function Inventory:ReadBags()
	local bags = bagLists()
	local inv = self:Inv()
	inv.bags = Inventory.Pack(readContainers(bags))
	inv.ts.bags = time()
	changed()
end

function Inventory:ReadBank()
	if not bankOpen then
		return
	end
	local _, bank = bagLists()
	local inv = self:Inv()
	inv.bank = Inventory.Pack(readContainers(bank))
	inv.ts.bank = time()
	changed()
end

function Inventory:ReadMail()
	if not mailOpen or not GetInboxNumItems then
		return
	end
	local map, money = {}, 0
	local maxAtt = ATTACHMENTS_MAX_RECEIVE or 16
	for i = 1, GetInboxNumItems() do
		local _, _, _, _, m, cod, _, hasItem = GetInboxHeaderInfo(i)
		if m and not Compat.IsSecret(m) then
			money = money + m
		end
		if hasItem and (cod or 0) == 0 then
			for a = 1, maxAtt do
				local _, itemID, _, count = GetInboxItem(i, a)
				if itemID and count then
					map[itemID] = (map[itemID] or 0) + count
				end
			end
		end
	end
	local inv = self:Inv()
	inv.mail = Inventory.Pack(map)
	inv.mailMoney = money
	inv.ts.mail = time()
	changed()
end

function Inventory:ReadAuctions()
	if not (C_AuctionHouse and C_AuctionHouse.GetNumOwnedAuctions) then
		return
	end
	local active = Enum.AuctionStatus and Enum.AuctionStatus.Active or 0
	local map = {}
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a and a.status == active and a.itemKey and a.itemKey.itemID then
			local id = a.itemKey.itemID
			local e = map[id] or { 0, 0 }
			e[1] = e[1] + (a.quantity or 1)
			e[2] = e[2] + (a.buyoutAmount or 0)
			map[id] = e
		end
	end
	local inv = self:Inv()
	inv.auctions = Inventory.PackAuctions(map)
	inv.ts.auctions = time()
	changed()
end

-- ------------------------------------------------------------------ net worth
function Inventory.ValueFn()
	local cache = {}
	return function(id)
		local v = cache[id]
		if v == nil then
			v = ns.Value:Get(id) or false
			cache[id] = v
		end
		return v or nil
	end
end

-- Net worth of one character (charKey) or the whole account (nil).
function Inventory:Worth(charKey)
	local cut = ns.DB.profile.pricing.ahCut
	local fn = Inventory.ValueFn()
	local sum = { total = 0, gold = 0, items = 0, auctions = 0, unpriced = 0 }
	for key, c in pairs(ns.DB:AllChars()) do
		if not charKey or key == charKey then
			local w = Inventory.WorthOf(c.inv, c.money, fn, cut)
			for k, v in pairs(w) do
				sum[k] = sum[k] + v
			end
		end
	end
	return sum
end

function Inventory:RecordWorth()
	local c = ns.DB:Char()
	if not c.inv then
		return
	end
	c.money = GetMoney()
	local w = Inventory.WorthOf(c.inv, c.money, Inventory.ValueFn(), ns.DB.profile.pricing.ahCut)
	c.worth = c.worth or {}
	local series, now = c.worth, time()
	local last = series[#series]
	local lastTs = last and tonumber(last:match("^(%d+)"))
	if lastTs and now - lastTs < Inventory.WORTH_STEP then
		series[#series] = now .. ":" .. w.total
	else
		series[#series + 1] = now .. ":" .. w.total
	end
end

-- ------------------------------------------------------------------ events
function Inventory:Enable()
	for _, ev in ipairs({
		"BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED",
		"PLAYERREAGENTBANKSLOTS_CHANGED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE",
		"OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
		"PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
	}) do
		Compat.SafeRegister(frame, ev)
	end
	local bagTimer
	frame:SetScript("OnEvent", function(_, event, arg1)
		if event == "BAG_UPDATE_DELAYED" then
			-- Fires in bursts while looting: read once things settle.
			if bagTimer then
				bagTimer:Cancel()
			end
			bagTimer = C_Timer.NewTimer(1, function()
				bagTimer = nil
				Compat.SafeCall("inventory bags", self.ReadBags, self)
				if bankOpen then
					Compat.SafeCall("inventory bank", self.ReadBank, self)
				end
			end)
		elseif event == "BANKFRAME_OPENED" then
			bankOpen = true
			C_Timer.After(0.5, function()
				Compat.SafeCall("inventory bank", self.ReadBank, self)
			end)
		elseif event == "BANKFRAME_CLOSED" then
			bankOpen = false
		elseif event == "PLAYERBANKSLOTS_CHANGED" or event == "PLAYERREAGENTBANKSLOTS_CHANGED" then
			Compat.SafeCall("inventory bank", self.ReadBank, self)
		elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
			local name = Compat.EnumName(Enum.PlayerInteractionType, arg1)
			if name == "Banker" then
				bankOpen = event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
				if bankOpen then
					C_Timer.After(0.5, function()
						Compat.SafeCall("inventory bank", self.ReadBank, self)
					end)
				end
			end
		elseif event == "MAIL_SHOW" then
			mailOpen = true
		elseif event == "MAIL_CLOSED" then
			mailOpen = false
		elseif event == "MAIL_INBOX_UPDATE" then
			mailOpen = true
			Compat.SafeCall("inventory mail", self.ReadMail, self)
		elseif event == "OWNED_AUCTIONS_UPDATED" then
			Compat.SafeCall("inventory auctions", self.ReadAuctions, self)
		elseif event == "AUCTION_HOUSE_SHOW" then
			-- Ask for this character's auctions once the auction house has settled.
			C_Timer.After(2, function()
				if ns.Scanner.ahOpen and C_AuctionHouse.QueryOwnedAuctions then
					C_AuctionHouse.QueryOwnedAuctions({})
				end
			end)
		end
	end)
	C_Timer.After(3, function()
		Compat.SafeCall("inventory bags", self.ReadBags, self)
	end)
	ns.WC:RegisterMessage("WC_MONEY", changed)
end
