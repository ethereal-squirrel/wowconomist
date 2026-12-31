-- Selling: sellable bag items, live price checks, post queue and cancel scan.
-- Items you tick for posting are remembered (profile.selling.items[itemID] = rule name).
local _, ns = ...
local Compat = ns.Compat
local Money = ns.Money
local Rules = ns.Rules

local Selling = {}
ns.Selling = Selling

Selling.FRESH = 300 -- live search results older than this are re-checked before posting
Selling.entries = {} -- current bag snapshot
Selling.results = {} -- itemID -> search result (with .at)
Selling.owned = {} -- last cancel scan: { auctionID, itemID, qty, unit, ... }

local function changed()
	ns.WC:SendMessage("WC_SELLING_UPDATED")
end

local function isCommodity(loc)
	local status = C_AuctionHouse.GetItemCommodityStatus(loc)
	return Enum.ItemCommodityStatus and status == Enum.ItemCommodityStatus.Commodity
end

-- Snapshot of bag items the auction house accepts. Commodities merge per itemID; other items stay per slot.
function Selling:ScanBags()
	local entries, byCommodity = {}, {}
	for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound then
				local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
				local ok, valid = pcall(C_AuctionHouse.IsSellItemValid, loc, false)
				if ok and valid then
					local commodity = isCommodity(loc)
					if commodity and byCommodity[info.itemID] then
						local e = byCommodity[info.itemID]
						e.qty = e.qty + (info.stackCount or 1)
					else
						local e = {
							itemID = info.itemID, commodity = commodity, qty = info.stackCount or 1, bag = bag, slot = slot,
							itemKey = C_AuctionHouse.GetItemKeyFromItem(loc), link = info.hyperlink,
						}
						entries[#entries + 1] = e
						if commodity then
							byCommodity[info.itemID] = e
						end
					end
				end
			end
		end
	end
	self.entries = entries
	self:Suggest()
	changed()
	return entries
end

-- Distinct ticked items currently in the bags.
function Selling:TickedCount()
	local n, seen = 0, {}
	for _, e in ipairs(self.entries) do
		if not seen[e.itemID] and self:IsIncluded(e.itemID) then
			seen[e.itemID] = true
			n = n + 1
		end
	end
	return n
end

function Selling:IsIncluded(itemID)
	return ns.DB.profile.selling.items[itemID] ~= nil
end

function Selling:ToggleInclude(itemID)
	local items = ns.DB.profile.selling.items
	items[itemID] = (not items[itemID]) and "Default" or nil
	changed()
end

-- Fill e.price / e.reason for every entry from the live result (or the price database until checked).
function Selling:Suggest()
	local cut = ns.DB.profile.pricing.ahCut
	for _, e in ipairs(self.entries) do
		local rule, ruleName = Rules:ForItem(e.itemID)
		local res = self.results[e.itemID]
		local vendor = ns.Value:Vendor(e.itemID)
		local ref = Rules:Reference(e.itemID)
		e.explain = function()
			return Rules.Explain(ruleName, rule, ref, vendor, cut, res and res.listings, res ~= nil, e.price, e.reason)
		end
		if res then
			e.price, e.reason = Rules.Price(rule, ref, vendor, cut, res.listings)
			e.live = true
			local lowest
			for _, l in ipairs(res.listings) do
				if not l.own then
					lowest = l.unit
					break
				end
			end
			e.lowest = lowest
		else
			e.price, e.reason = ref and math.floor(ref * rule.normal) or nil, ref and "not checked yet" or "no price data"
			e.live = false
			e.lowest = nil
		end
	end
end

-- Live price check for the ticked items (or the given itemIDs).
function Selling:CheckPrices(itemIDs, onDone)
	local wanted, seen = {}, {}
	for _, e in ipairs(self.entries) do
		if not seen[e.itemID] and ((itemIDs and itemIDs[e.itemID]) or (not itemIDs and self:IsIncluded(e.itemID))) then
			seen[e.itemID] = true
			wanted[#wanted + 1] = e
		end
	end
	if #wanted == 0 then
		ns.WC:Print("Nothing to check: tick items to post first.")
		return
	end
	local left = #wanted
	self.checking = left
	changed()
	for _, e in ipairs(wanted) do
		ns.Search:Queue(e.itemID, function(res)
			if res then
				res.at = time()
				self.results[e.itemID] = res
			end
			left = left - 1
			self.checking = left > 0 and left or nil
			self:Suggest()
			changed()
			if left == 0 and onDone then
				onDone()
			end
		end, e.itemKey)
	end
end

local function durationLabel(d)
	for _, x in ipairs(Rules.DURATIONS) do
		if x[1] == d then
			return x[2]
		end
	end
	return "?"
end

-- Queue posts for ticked items. Checks prices first when results are missing or stale.
function Selling:QueuePosts()
	self:ScanBags() -- queue from what is in the bags now, not an older snapshot
	local stale = {}
	local now = time()
	for _, e in ipairs(self.entries) do
		if self:IsIncluded(e.itemID) then
			local res = self.results[e.itemID]
			if not res or now - res.at > Selling.FRESH then
				stale[e.itemID] = true
			end
		end
	end
	if next(stale) then
		ns.WC:Print("Checking current prices first...")
		self:CheckPrices(stale, function()
			self:QueuePostsNow()
		end)
		return
	end
	self:QueuePostsNow()
end

function Selling:QueuePostsNow()
	local added, skipped, perItem = 0, 0, {}
	for _, e in ipairs(self.entries) do
		if self:IsIncluded(e.itemID) and self.results[e.itemID] then
			local rule = Rules:ForItem(e.itemID)
			if e.price then
				local name = ns.MainFrame.ItemName(e.itemID)
				if e.commodity then
					local qty = e.qty
					if rule.postCap and rule.postCap > 0 then
						qty = math.min(qty, rule.postCap)
					end
					ns.ActionQueue:Add({
						kind = "post", itemID = e.itemID, commodity = true, bag = e.bag, slot = e.slot, qty = qty,
						unit = e.price, duration = rule.duration,
						label = string.format("Post %d %s @ %s (%s)", qty, name, Money.Plain(e.price), durationLabel(rule.duration)),
					})
					added = added + 1
				else
					perItem[e.itemID] = (perItem[e.itemID] or 0) + 1
					if not (rule.postCap and rule.postCap > 0 and perItem[e.itemID] > rule.postCap) then
						local buyout = e.price * e.qty
						ns.ActionQueue:Add({
							kind = "post", itemID = e.itemID, commodity = false, bag = e.bag, slot = e.slot, qty = e.qty,
							buyout = buyout, duration = rule.duration,
							label = string.format("Post %s%s @ %s (%s)", e.qty > 1 and (e.qty .. "x ") or "", e.link or name,
								Money.Plain(buyout), durationLabel(rule.duration)),
						})
						added = added + 1
					end
				end
			else
				skipped = skipped + 1
			end
		end
	end
	ns.WC:Print(string.format("Queued %d posts%s. Click the action button (or your keybinding) once per post.",
		added, skipped > 0 and string.format(", %d skipped (below minimum or no price)", skipped) or ""))
end

-- ------------------------------------------------------------------ cancel scan
local cancelFrame = CreateFrame("Frame")

function Selling:CancelScan()
	if not ns.Scanner.ahOpen then
		ns.WC:Print("Open the auction house first.")
		return
	end
	self.cancelScanning = true
	changed()
	Compat.SafeRegister(cancelFrame, "OWNED_AUCTIONS_UPDATED")
	cancelFrame:SetScript("OnEvent", function()
		cancelFrame:UnregisterAllEvents()
		Compat.SafeCall("cancel scan", self.ReadOwned, self)
	end)
	C_AuctionHouse.QueryOwnedAuctions({})
	C_Timer.After(10, function()
		if self.cancelScanning and not self.ownedRead then
			cancelFrame:UnregisterAllEvents()
			self.cancelScanning = false
			ns.WC:Print("Cancel scan: your auctions did not load. Try again.")
			changed()
		end
	end)
	self.ownedRead = false
end

function Selling:ReadOwned()
	self.ownedRead = true
	local owned, byItem = {}, {}
	local active = Enum.AuctionStatus and Enum.AuctionStatus.Active or 0
	for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
		local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
		if a and a.status == active and a.buyoutAmount and a.itemKey then
			local o = { auctionID = a.auctionID, itemID = a.itemKey.itemID, itemKey = a.itemKey, qty = a.quantity or 1, buyout = a.buyoutAmount, link = a.itemLink }
			owned[#owned + 1] = o
			byItem[o.itemID] = byItem[o.itemID] or o.itemKey
		end
	end
	self.owned = owned
	local ids = {}
	for itemID in pairs(byItem) do
		ids[#ids + 1] = itemID
	end
	if #ids == 0 then
		self.cancelScanning = false
		ns.WC:Print("Cancel scan: you have no active auctions with a buyout.")
		changed()
		return
	end
	local left = #ids
	local queued = 0
	local cut = ns.DB.profile.pricing.ahCut
	for _, itemID in ipairs(ids) do
		ns.Search:Queue(itemID, function(res)
			left = left - 1
			if res then
				res.at = time()
				self.results[itemID] = res
				for _, o in ipairs(owned) do
					if o.itemID == itemID then
						-- Owned commodity auctions report the unit price; items report the whole buyout.
						o.unit = res.commodity and o.buyout or (o.buyout / o.qty)
						local undercut, by = Rules.Undercut(o.unit, res.listings)
						o.undercut = undercut
						if undercut then
							-- Only cancel when reposting would still be allowed by the rule.
							local price = Rules.Price(Rules:ForItem(itemID), Rules:Reference(itemID), ns.Value:Vendor(itemID), cut, res.listings)
							if price then
								ns.ActionQueue:Add({
									kind = "cancel", auctionID = o.auctionID, itemID = itemID,
									label = string.format("Cancel %s%s (yours %s, now %s)", o.qty > 1 and (o.qty .. "x ") or "",
										o.link or ns.MainFrame.ItemName(itemID), Money.Plain(o.unit), Money.Plain(by)),
								})
								queued = queued + 1
							end
						end
					end
				end
			end
			if left == 0 then
				self.cancelScanning = false
				ns.WC:Print(string.format("Cancel scan done: %d auctions checked, %d cancels queued.", #owned, queued))
				changed()
			end
		end, byItem[itemID])
	end
end

-- Keep the bag list current while the auction house is open: posting, buying, looting or moving
-- items changes the bags. BAG_UPDATE_DELAYED fires once per batch; a short delay merges bursts.
local bagFrame = CreateFrame("Frame")
local bagPending = false
Compat.SafeRegister(bagFrame, "BAG_UPDATE_DELAYED")
bagFrame:SetScript("OnEvent", function()
	if bagPending or not (ns.Scanner and ns.Scanner.ahOpen) then
		return
	end
	bagPending = true
	C_Timer.After(0.3, function()
		bagPending = false
		if ns.Scanner.ahOpen then
			Compat.SafeCall("sell bag scan", Selling.ScanBags, Selling)
		end
	end)
end)
