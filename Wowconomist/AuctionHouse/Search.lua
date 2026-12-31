-- Throttled item search queue (used by posting, cancelling and buying).
-- One C_AuctionHouse.SendSearchQuery at a time, sent when the server's throttle allows (searches do
-- not need a hardware event, confirmed in game). Results come back as a plain listing table:
--   { itemID, commodity = true|false|nil, listings = { { unit, qty, own, auctionID, buyout }, ... } }
-- sorted cheapest first, or nil on timeout / auction house closed.
local _, ns = ...
local Compat = ns.Compat

local Search = {}
ns.Search = Search

Search.TIMEOUT = 6

local queue, current = {}, nil
local frame = CreateFrame("Frame")

local SORT = nil
local function sorts()
	if not SORT then
		local order = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0
		SORT = { { sortOrder = order, reverseSort = false } }
	end
	return SORT
end

function Search:Pending()
	return #queue + (current and 1 or 0)
end

-- itemKey is optional (use it for bag items with item levels: C_AuctionHouse.GetItemKeyFromItem).
function Search:Queue(itemID, callback, itemKey)
	queue[#queue + 1] = { itemID = itemID, itemKey = itemKey, callback = callback }
	self:Pump()
end

function Search:Clear()
	local pending = queue
	queue = {}
	local cur = current
	current = nil
	if cur then
		Compat.SafeCall("search callback", cur.callback, nil)
	end
	for _, q in ipairs(pending) do
		Compat.SafeCall("search callback", q.callback, nil)
	end
	ns.WC:SendMessage("WC_SEARCH_PROGRESS")
end

local function finish(result)
	local cur = current
	current = nil
	if cur then
		if result then
			result.itemID = cur.itemID
		end
		Compat.SafeCall("search callback", cur.callback, result)
	end
	ns.WC:SendMessage("WC_SEARCH_PROGRESS")
	C_Timer.After(0.05, function()
		Search:Pump()
	end)
end

function Search:Pump()
	if current or #queue == 0 or not ns.Scanner.ahOpen then
		return
	end
	local AH = C_AuctionHouse
	if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then
		return -- AUCTION_HOUSE_THROTTLED_SYSTEM_READY or the ticker will call again
	end
	current = table.remove(queue, 1)
	local key = current.itemKey or AH.MakeItemKey(current.itemID)
	current.sentAt = GetTime()
	local token = current
	AH.SendSearchQuery(key, sorts(), true)
	C_Timer.After(Search.TIMEOUT, function()
		if current == token then
			finish(nil)
		end
	end)
end

local function sortListings(l)
	table.sort(l, function(a, b)
		return a.unit < b.unit
	end)
	return l
end

local function readCommodity(itemID)
	local AH = C_AuctionHouse
	local listings = {}
	for i = 1, AH.GetNumCommoditySearchResults(itemID) or 0 do
		local r = AH.GetCommoditySearchResultInfo(itemID, i)
		if r and r.unitPrice and r.quantity and r.quantity > 0 then
			listings[#listings + 1] = {
				unit = r.unitPrice, qty = r.quantity, own = r.containsOwnerItem and true or false, auctionID = r.auctionID,
			}
		end
	end
	return { commodity = true, listings = sortListings(listings) }
end

local function readItem(itemKey)
	local AH = C_AuctionHouse
	local listings = {}
	for i = 1, AH.GetNumItemSearchResults(itemKey) or 0 do
		local r = AH.GetItemSearchResultInfo(itemKey, i)
		if r and r.buyoutAmount and r.buyoutAmount > 0 then
			local qty = r.quantity or 1
			listings[#listings + 1] = {
				unit = r.buyoutAmount / qty, qty = qty, own = r.containsOwnerItem and true or false,
				auctionID = r.auctionID, buyout = r.buyoutAmount, link = r.itemLink,
			}
		end
	end
	return { commodity = false, listings = sortListings(listings) }
end

function Search:Enable()
	for _, ev in ipairs({
		"COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
		"AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW",
	}) do
		Compat.SafeRegister(frame, ev)
	end
	frame:SetScript("OnEvent", function(_, event, arg)
		if event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
			if current and arg == current.itemID then
				finish(readCommodity(arg))
			end
		elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
			if current and type(arg) == "table" and arg.itemID == current.itemID then
				finish(readItem(arg))
			end
		elseif event == "AUCTION_HOUSE_CLOSED" then
			Search:Clear()
		else
			Search:Pump()
		end
	end)
	C_Timer.NewTicker(0.5, function()
		Search:Pump()
	end)
end
