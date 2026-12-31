-- Auction house scanning: full scans and passive capture.
--  * Full scan: C_AuctionHouse.ReplicateItems, once per 15 min (server limit). The update event
--    fires ~57k times while item data streams in, so the handler only stamps a time; a ticker
--    starts the budgeted read after 2 s of quiet. Listings are aggregated per itemID during the read.
--  * Passive capture: commodity/item searches and browse results the player runs by hand.
--  * Category scan: browse one auction house category page by page (lowest price per item).
--  * List scan: search every item on a shopping list.
--  Full scans and item searches also price item versions (random suffixes, bonus IDs) separately.
--  Forever does not give addons seller names, so there are no seller counts.
local _, ns = ...
local Compat = ns.Compat
local Stats = ns.Stats

local Scanner = {}
ns.Scanner = Scanner

Scanner.COOLDOWN = 15 * 60
Scanner.state = "idle" -- idle | waiting | reading | merging
Scanner.ahOpen = false

local frame = CreateFrame("Frame")
local handlers = {}

local function msg(...)
	ns.WC:SendMessage("WC_SCAN_PROGRESS", ...)
end

function Scanner:Enable()
	for _, ev in ipairs({
		"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE",
		"COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
		"AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
	}) do
		Compat.SafeRegister(frame, ev)
	end
	frame:SetScript("OnEvent", function(_, event, ...)
		local h = handlers[event]
		if h then
			h(...)
		end
	end)
end

function Scanner:CooldownLeft()
	local last = ns.DB:Realm().lastFullScan or 0
	return math.max(0, Scanner.COOLDOWN - (time() - last))
end

function Scanner:StatusText()
	if self.state == "waiting" then
		local secs = math.floor(GetTime() - (self.waitStart or GetTime()))
		local expected = ns.DB:Realm().lastScanListings
		if (self.received or 0) > 0 then
			if expected and expected > 0 then
				return string.format("Downloading listings: %d of about %d (%d:%02d)", self.received, expected, math.floor(secs / 60), secs % 60)
			end
			return string.format("Downloading listings: %d so far (%d:%02d)", self.received, math.floor(secs / 60), secs % 60)
		end
		return string.format("Waiting for the server (%d:%02d). Gives up after 3 minutes.", math.floor(secs / 60), secs % 60)
	elseif self.state == "reading" then
		return string.format("Reading listings... %d%%", self.progress or 0)
	elseif self.state == "merging" then
		return string.format("Updating prices... %d%%", self.progress or 0)
	end
	if self.category then
		return string.format(ns.L["Scanning %s: %d items so far"], self.category.name, self.category.count or 0)
	elseif self.listScan then
		return string.format(ns.L["Searching %s: %d items left"], self.listScan.name, self.listScan.left)
	end
	local left = self:CooldownLeft()
	local realm = ns.DB:Realm()
	local last = realm.lastFullScan and realm.lastFullScan > 0 and ns.Value.Age(time() - realm.lastFullScan) or "never"
	if left > 0 then
		return string.format("Last full scan %s ago. Next in %d:%02d.", last, math.floor(left / 60), left % 60)
	end
	return "Last full scan: " .. last .. (last ~= "never" and " ago" or "") .. ". Ready."
end

-- ------------------------------------------------------------------ full scan
function Scanner:StartFull()
	if not self.ahOpen then
		ns.WC:Print("Open the auction house to scan.")
		return
	end
	if self.state ~= "idle" or self.category then
		ns.WC:Print("A scan is already running.")
		return
	end
	if ns.DB:NeedsServerType() then
		ns.WC:Print("Choose this character's server type first: each type has its own auction house.")
		ns.ServerType:Prompt()
		return
	end
	local left = self:CooldownLeft()
	if left > 0 then
		ns.WC:Print(string.format("Full scan available in %d:%02d (server allows one every 15 minutes).", math.floor(left / 60), left % 60))
		return
	end
	self.state = "waiting"
	self.lastEventAt = nil
	self.waitStart = GetTime()
	self.received, self.lastCount, self.lastGrowth = 0, -1, GetTime()
	ns.DB:Realm().lastFullScan = time()
	C_AuctionHouse.ReplicateItems()
	ns.WC:Print("Full scan started. Keep the auction house open (about a minute).")
	msg()
	-- Poll how many listings the client holds: progress for the button, and a way to finish even if
	-- the update event never comes (e.g. the listing was already loaded by an earlier request).
	if self.ticker then
		self.ticker:Cancel()
	end
	self.ticker = C_Timer.NewTicker(0.5, function(t)
		Compat.SafeCall("full scan wait", Scanner.PollWait, Scanner, t)
	end)
end

Scanner.WAIT_LIMIT = 180 -- seconds without any listings before giving up
Scanner.SETTLE = 2 -- seconds the listing count must stay the same before reading

function Scanner:PollWait(t)
	if self.state ~= "waiting" then
		t:Cancel()
		self.ticker = nil
		return
	end
	local now = GetTime()
	local n = C_AuctionHouse.GetNumReplicateItems() or 0
	if n ~= self.lastCount then
		self.lastCount, self.lastGrowth = n, now
	end
	self.received = n
	msg()
	local quietFor = now - math.max(self.lastGrowth, self.lastEventAt or 0)
	if n > 0 and quietFor >= Scanner.SETTLE then
		t:Cancel()
		self.ticker = nil
		self:ReadReplicate()
	elseif n == 0 and now - self.waitStart >= Scanner.WAIT_LIMIT then
		t:Cancel()
		self.ticker = nil
		self.state = "idle"
		ns.WC:Print("Full scan: no data from the server. If another addon (such as TSM) ran a full scan in the last 15 minutes, the server ignores new requests until then. Try again later.")
		msg()
	end
end

function handlers.REPLICATE_ITEM_LIST_UPDATE()
	-- Fires tens of thousands of times during a scan: keep it trivial. The ticker does the rest.
	if Scanner.state == "waiting" then
		Scanner.lastEventAt = GetTime()
	end
end

function Scanner:ReadReplicate()
	self.state = "reading"
	self.progress = 0
	local n = C_AuctionHouse.GetNumReplicateItems()
	local agg = {} -- itemID -> { units = {}, qtys = {}, gear = bool, var = { key -> {units, qtys} } }
	local getInfo = C_AuctionHouse.GetReplicateItemInfo
	local getLink = C_AuctionHouse.GetReplicateItemLink
	local lastPct = -1
	Compat.Budgeted(0, n - 1, function(i)
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = getInfo(i)
		if itemID and buyout and buyout > 0 and count and count > 0 then
			local a = agg[itemID]
			if not a then
				local classID = select(6, C_Item.GetItemInfoInstant(itemID))
				a = { units = {}, qtys = {}, gear = classID == 2 or classID == 4 }
				agg[itemID] = a
			end
			a.units[#a.units + 1] = buyout / count
			a.qtys[#a.qtys + 1] = count
			-- Weapons and armour come in versions (suffixes): price each version too.
			local key = a.gear and getLink and ns.PriceDB.VariantKey(getLink(i))
			if key then
				a.var = a.var or {}
				local v = a.var[key]
				if not v then
					v = { units = {}, qtys = {} }
					a.var[key] = v
				end
				v.units[#v.units + 1] = buyout / count
				v.qtys[#v.qtys + 1] = count
			end
		end
		local pct = math.floor(i / math.max(n, 1) * 100)
		if pct ~= lastPct and pct % 5 == 0 then
			lastPct = pct
			self.progress = pct
			msg()
		end
	end, function()
		self:MergeFull(agg, n)
	end, 10)
end

function Scanner:MergeFull(agg, listings)
	self.state = "merging"
	self.progress = 0
	local ids = {}
	for itemID in pairs(agg) do
		ids[#ids + 1] = itemID
	end
	local seen = time()
	local PriceDB = ns.PriceDB
	PriceDB:Store().sellers = nil -- seller counts from 0.4.0 test builds
	Compat.Budgeted(1, #ids, function(k)
		local itemID = ids[k]
		local a = agg[itemID]
		local market, minUnit, qty = Stats.Market(a.units, a.qtys)
		if market then
			PriceDB:Set(itemID, market, math.floor(minUnit + 0.5), qty, seen)
		end
		for key, v in pairs(a.var or {}) do
			local vm, vmin, vq = Stats.Market(v.units, v.qtys)
			if vm then
				PriceDB:SetVariant(key, vm, math.floor(vmin + 0.5), vq, seen)
			end
		end
		agg[itemID] = nil
		if k % 500 == 0 then
			self.progress = math.floor(k / #ids * 100)
			msg()
		end
	end, function()
		-- Items we knew but did not see: zero supply.
		local absent = {}
		if #ids > 0 then -- an empty scan says nothing about supply
			for itemID in PriceDB:Each() do
				local p = PriceDB:Get(itemID)
				if p and p.seen < seen then
					absent[#absent + 1] = itemID
				end
			end
		end
		for _, itemID in ipairs(absent) do
			PriceDB:MarkAbsent(itemID)
		end
		self.state = "idle"
		self.progress = nil
		self.justFinished = true
		if listings > 0 then
			ns.DB:Realm().lastScanListings = listings
		end
		ns.WC:Print(string.format("Full scan done: %d listings, %d items priced.", listings, #ids))
		msg()
		ns.WC:SendMessage("WC_PRICES_UPDATED")
		ns.WC:SendMessage("WC_FULL_SCAN_DONE")
	end, 8)
end

-- Short text for the scan button: one figure that keeps moving through every stage.
function Scanner:ButtonText()
	if self.state == "waiting" then
		local expected = ns.DB:Realm().lastScanListings
		local got = self.received or 0
		if got > 0 and expected and expected > 0 then
			return string.format("Download %d%%", math.min(99, math.floor(got / expected * 100)))
		elseif got > 0 then
			return string.format("%dk listings", math.floor(got / 1000))
		end
		local secs = math.floor(GetTime() - (self.waitStart or GetTime()))
		return string.format("Waiting %d:%02d", math.floor(secs / 60), secs % 60)
	elseif self.state == "reading" then
		return string.format("Reading %d%%", self.progress or 0)
	elseif self.state == "merging" then
		return string.format("Pricing %d%%", self.progress or 0)
	end
	return "Full scan"
end

-- ------------------------------------------------------------------ AH frame button
function Scanner:EnsureAHButton()
	local ah = _G.AuctionHouseFrame
	if self.ahButton or not ah then
		return
	end
	local b = ns.Skin:Button(ah, "Full scan", 90, 22)
	b:SetPoint("TOPRIGHT", ah, "TOPRIGHT", -28, -1)
	b:SetFrameStrata("HIGH")
	b:SetScript("OnClick", function()
		Compat.SafeCall("full scan", Scanner.StartFull, Scanner)
	end)
	b:SetScript("OnEnter", function(btn)
		GameTooltip:SetOwner(btn, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("Wowconomist")
		GameTooltip:AddLine(Scanner:StatusText(), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	self.ahButton = b
	ns.WC:RegisterMessage("WC_SCAN_PROGRESS", function()
		b:SetText(Scanner:ButtonText())
		if GameTooltip:IsShown() and GameTooltip:GetOwner() == b then
			b:GetScript("OnEnter")(b) -- keep the open tooltip live
		end
	end)
end

-- ------------------------------------------------------------------ passive capture
function handlers.AUCTION_HOUSE_SHOW()
	Scanner.ahOpen = true
	Compat.SafeCall("AH button", Scanner.EnsureAHButton, Scanner)
	ns.WC:SendMessage("WC_AH_SHOW")
end

function handlers.AUCTION_HOUSE_CLOSED()
	Scanner.ahOpen = false
	if Scanner.category then
		Scanner:FinishCategory()
	end
	if Scanner.state == "waiting" then
		Scanner.state = "idle"
		if Scanner.ticker then
			Scanner.ticker:Cancel()
			Scanner.ticker = nil
		end
		ns.WC:Print("Full scan cancelled: auction house closed before data arrived.")
	end
	ns.WC:SendMessage("WC_AH_CLOSED")
end

local function mergeSingle(itemID, units, qtys)
	local market, minUnit, qty = Stats.Market(units, qtys)
	if market then
		ns.PriceDB:Set(itemID, market, math.floor(minUnit + 0.5), qty, time())
		ns.WC:SendMessage("WC_PRICES_UPDATED", itemID)
	end
end

function handlers.COMMODITY_SEARCH_RESULTS_UPDATED(itemID)
	if Compat.IsSecret(itemID) or not itemID then
		return
	end
	local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
	local units, qtys = {}, {}
	for i = 1, n do
		local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
		if r and r.unitPrice and r.quantity and r.quantity > 0 then
			units[#units + 1] = r.unitPrice
			qtys[#qtys + 1] = r.quantity
		end
	end
	if #units > 0 then
		mergeSingle(itemID, units, qtys)
	end
end

function handlers.ITEM_SEARCH_RESULTS_UPDATED(itemKey)
	if Compat.IsSecret(itemKey) or type(itemKey) ~= "table" or not itemKey.itemID then
		return
	end
	local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
	local units, qtys, var = {}, {}, {}
	for i = 1, n do
		local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
		local qty = r and r.quantity or 1
		if r and r.buyoutAmount and r.buyoutAmount > 0 then
			units[#units + 1] = r.buyoutAmount / qty
			qtys[#qtys + 1] = qty
			local key = ns.PriceDB.VariantKey(r.itemLink)
			if key then
				local v = var[key] or { units = {}, qtys = {} }
				var[key] = v
				v.units[#v.units + 1] = r.buyoutAmount / qty
				v.qtys[#v.qtys + 1] = qty
			end
		end
	end
	if #units > 0 then
		for key, v in pairs(var) do
			local vm, vmin, vq = Stats.Market(v.units, v.qtys)
			if vm then
				ns.PriceDB:SetVariant(key, vm, math.floor(vmin + 0.5), vq, time())
			end
		end
		mergeSingle(itemKey.itemID, units, qtys)
	end
end

-- Browse results carry only the minimum price and total quantity per item.
local function mergeBrowse(results)
	if type(results) ~= "table" then
		return 0
	end
	local now, n = time(), 0
	for _, r in ipairs(results) do
		local key = r.itemKey
		if key and key.itemID and r.minPrice and r.minPrice > 0 then
			local old = ns.PriceDB:Get(key.itemID)
			-- Keep the full-scan market value if it is recent; otherwise the minimum is our best estimate.
			local market = (old and now - old.seen < 6 * 3600) and old.market or r.minPrice
			ns.PriceDB:Set(key.itemID, market, r.minPrice, r.totalQuantity or 0, now)
			n = n + 1
		end
	end
	ns.WC:SendMessage("WC_PRICES_UPDATED")
	return n
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_UPDATED()
	local results = C_AuctionHouse.GetBrowseResults and C_AuctionHouse.GetBrowseResults()
	local n = mergeBrowse(results)
	if Scanner.category then
		Scanner:CategoryPage(type(results) == "table" and #results or n)
	end
end

function handlers.AUCTION_HOUSE_BROWSE_RESULTS_ADDED(added)
	mergeBrowse(added)
	if Scanner.category then
		local all = C_AuctionHouse.GetBrowseResults and C_AuctionHouse.GetBrowseResults()
		Scanner:CategoryPage(type(all) == "table" and #all or 0)
	end
end

-- ------------------------------------------------------------------ category scan
Scanner.CATEGORY_PAGES = 60 -- safety limit on "more results" requests

-- Blizzard's auction categories (loaded with the auction house window):
-- { { name, filters, subs = { { name, filters }, ... } }, ... }
function Scanner:Categories()
	local out = {}
	for _, cat in ipairs(type(_G.AuctionCategories) == "table" and _G.AuctionCategories or {}) do
		if cat.name and type(cat.filters) == "table" and #cat.filters > 0 then
			local e = { name = cat.name, filters = cat.filters, subs = {} }
			for _, sub in ipairs(cat.subCategories or {}) do
				if sub.name and type(sub.filters) == "table" and #sub.filters > 0 then
					e.subs[#e.subs + 1] = { name = sub.name, filters = sub.filters }
				end
			end
			out[#out + 1] = e
		end
	end
	return out
end

function Scanner:StartCategory(name, filters)
	if not self.ahOpen then
		ns.WC:Print(ns.L["Open the auction house to scan."])
		return
	end
	if self.state ~= "idle" or self.category then
		ns.WC:Print(ns.L["A scan is already running."])
		return
	end
	local order = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0
	self.category = { name = name, pages = 1, count = 0, started = GetTime() }
	C_AuctionHouse.SendBrowseQuery({
		searchString = "",
		sorts = { { sortOrder = order, reverseSort = false } },
		filters = {},
		itemClassFilters = filters,
	})
	ns.WC:Print(string.format(ns.L["Scanning %s..."], name))
	msg()
	-- Give up if the server goes quiet.
	C_Timer.NewTicker(2, function(t)
		local c = self.category
		if not c then
			t:Cancel()
		elseif GetTime() - (c.lastPage or c.started) > 15 then
			t:Cancel()
			self:FinishCategory()
		end
	end)
end

function Scanner:CategoryPage(count)
	local c = self.category
	if not c then
		return
	end
	c.count, c.lastPage = count, GetTime()
	msg()
	local full = C_AuctionHouse.HasFullBrowseResults and C_AuctionHouse.HasFullBrowseResults()
	if full or c.pages >= Scanner.CATEGORY_PAGES or not C_AuctionHouse.RequestMoreBrowseResults then
		self:FinishCategory()
		return
	end
	c.pages = c.pages + 1
	C_Timer.After(0.3, function()
		if self.category == c and self.ahOpen then
			C_AuctionHouse.RequestMoreBrowseResults()
		end
	end)
end

function Scanner:FinishCategory()
	local c = self.category
	if not c then
		return
	end
	self.category = nil
	ns.WC:Print(string.format(ns.L["%s: %d items priced (lowest price per item)."], c.name, c.count))
	msg()
end

-- ------------------------------------------------------------------ list scan
-- Search every item on a shopping list; the searches are captured like hand searches.
function Scanner:ScanList(listName)
	if not self.ahOpen then
		ns.WC:Print(ns.L["Open the auction house to scan."])
		return
	end
	local list = ns.DB.profile.shopping.lists[listName]
	local ids = {}
	for itemID in pairs(list or {}) do
		ids[#ids + 1] = itemID
	end
	if #ids == 0 then
		ns.WC:Print(string.format(ns.L["%s has no items."], tostring(listName)))
		return
	end
	local left, got = #ids, 0
	self.listScan = { name = listName, left = left }
	ns.WC:Print(string.format(ns.L["Searching %d items from %s..."], #ids, listName))
	for _, itemID in ipairs(ids) do
		ns.Search:Queue(itemID, function(result)
			left = left - 1
			if result and result.listings and #result.listings > 0 then
				got = got + 1
			end
			if self.listScan then
				self.listScan.left = left
			end
			msg()
			if left == 0 then
				self.listScan = nil
				ns.WC:Print(string.format(ns.L["%s: %d of %d items are listed and priced."], listName, got, #ids))
				msg()
			end
		end)
	end
end
