-- Deal finder and alerts. A deal is an item whose lowest listing is well below its
-- market value, or below what a vendor pays for it (a guaranteed flip).
local _, ns = ...
local Money = ns.Money

local Deals = {}
ns.Deals = Deals

Deals.MAX = 200
Deals.ALERT_EVERY = 600 -- seconds between alerts for the same item
Deals.list = {}

-- Pure (unit-tested). Returns kind ("cheap" | "vendor"), profit per unit, or nil.
--  market, minUnit: from the price database; vendor: vendor sell price; cut: AH cut fraction
--  cfg: { pct, minProfit, vendorFlips }
function Deals.Check(market, minUnit, vendor, cut, cfg)
	if not minUnit or minUnit <= 0 then
		return nil
	end
	local best, kind = 0, nil
	if cfg.vendorFlips and vendor and vendor > minUnit then
		best, kind = vendor - minUnit, "vendor"
	end
	if market and minUnit <= market * cfg.pct then
		local profit = math.floor(market * (1 - (cut or 0))) - minUnit
		if profit > best then
			best, kind = profit, "cheap"
		end
	end
	if kind and best >= (cfg.minProfit or 0) then
		return kind, best
	end
	return nil
end

local function check(itemID, p)
	local cfg = ns.DB.profile.deals
	local vendor = ns.Value:Vendor(itemID)
	if p.qty == 0 then
		return nil
	end
	return Deals.Check(p.market, p.min, vendor and vendor > 0 and vendor or nil, ns.DB.profile.pricing.ahCut, cfg)
end

function Deals:Recompute()
	local out = {}
	for itemID in ns.PriceDB:Each() do
		local p = ns.PriceDB:Get(itemID)
		if p then
			local kind, profit = check(itemID, p)
			if kind then
				out[#out + 1] = { itemID = itemID, kind = kind, profit = profit, min = p.min, market = p.market, qty = p.qty, seen = p.seen }
			end
		end
	end
	table.sort(out, function(a, b)
		return a.profit > b.profit
	end)
	for i = #out, Deals.MAX + 1, -1 do
		out[i] = nil
	end
	self.list = out
	ns.WC:SendMessage("WC_DEALS_UPDATED")
	return out
end

local lastAlert = {}

local function alert(itemID, kind, profit, p)
	if not ns.DB.profile.deals.alerts then
		return
	end
	local now = time()
	if lastAlert[itemID] and now - lastAlert[itemID] < Deals.ALERT_EVERY then
		return
	end
	lastAlert[itemID] = now
	local _, link = C_Item.GetItemInfo(itemID)
	ns.WC:Print(string.format("|cff33ff99Deal:|r %s at %s (%s, profit about %s each)", link or ns.MainFrame.ItemName(itemID),
		Money.Format(p.min), kind == "vendor" and "below vendor price" or (math.floor(p.min / p.market * 100 + 0.5) .. "% of market"),
		Money.Format(profit)))
	if ns.DB.profile.deals.sound then
		pcall(PlaySound, SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081)
	end
end

function Deals:Enable()
	local pending = false
	ns.WC:RegisterMessage("WC_PRICES_UPDATED", function(_, itemID)
		if itemID then
			-- A single item from a search: alert straight away if it is a deal.
			local p = ns.PriceDB:Get(itemID)
			if p then
				local kind, profit = check(itemID, p)
				if kind then
					alert(itemID, kind, profit, p)
				end
			end
		end
		if not pending then
			pending = true
			C_Timer.After(2, function()
				pending = false
				ns.Compat.SafeCall("deals", self.Recompute, self)
			end)
		end
	end)
	ns.WC:RegisterMessage("WC_SCAN_PROGRESS", function()
		if ns.Scanner.state == "idle" and ns.Scanner.justFinished then
			ns.Scanner.justFinished = nil
			C_Timer.After(3, function()
				local list = self:Recompute()
				if #list > 0 and ns.DB.profile.deals.alerts then
					local top = list[1]
					Deals.WithItemLink(top.itemID, function(link)
						ns.WC:Print(string.format("%d deals found. Best: %s, profit about %s each. See the Deals list.",
							#list, link, Money.Format(top.profit)))
					end)
				end
			end)
		end
	end)
end

-- Calls fn with the item's chat link once the game has loaded it (or its plain name after 5 s).
function Deals.WithItemLink(itemID, fn)
	local done = false
	local function finish(link)
		if not done then
			done = true
			fn(link or ns.MainFrame.ItemName(itemID))
		end
	end
	local _, link = C_Item.GetItemInfo(itemID)
	if link then
		return finish(link)
	end
	if Item and Item.CreateFromItemID then
		local item = Item:CreateFromItemID(itemID)
		item:ContinueOnItemLoad(function()
			finish(item:GetItemLink())
		end)
	else
		C_Item.RequestLoadItemDataByID(itemID)
	end
	C_Timer.After(5, function()
		local _, l = C_Item.GetItemInfo(itemID)
		finish(l)
	end)
end

-- Search the item now and queue a buy of everything at or below the deal threshold.
function Deals:Buy(d)
	local cfg = ns.DB.profile.deals
	local maxUnit
	if d.kind == "vendor" then
		local vendor = ns.Value:Vendor(d.itemID) or 0
		maxUnit = vendor - 1
	else
		maxUnit = math.floor(d.market * cfg.pct)
	end
	ns.Buying:BuyItem(d.itemID, maxUnit, nil, function(queued, ok)
		if not ok then
			ns.WC:Print("Search timed out. Try again.")
		elseif queued == 0 then
			ns.WC:Print("That deal is gone.")
		else
			ns.WC:Print("Deal queued. Click the action button to buy.")
		end
	end)
end
