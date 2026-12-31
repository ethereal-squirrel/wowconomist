-- Buying: shopping lists with a maximum price and a target quantity, bulk buy
-- cheapest first, and safety checks on large or overpriced purchases.
--   profile.shopping.lists[name][itemID] = { max = copper per unit, qty = target (0 = no limit) }
local _, ns = ...
local Money = ns.Money

local Buying = {}
ns.Buying = Buying

-- ------------------------------------------------------------------ pure planning (unit-tested)
-- Commodity: how many to buy at or below maxUnit, cheapest first, never from yourself.
-- need nil = no limit. Returns qty, total, worstUnit.
function Buying.PlanCommodity(listings, maxUnit, need)
	local qty, total, worst = 0, 0, nil
	for _, l in ipairs(listings or {}) do
		if l.unit > maxUnit then
			break
		end
		if not l.own then
			local take = l.qty
			if need then
				take = math.min(take, need - qty)
			end
			if take <= 0 then
				break
			end
			qty = qty + take
			total = total + take * l.unit
			worst = l.unit
		end
	end
	return qty, total, worst
end

-- Items: whole auctions at or below maxUnit per unit, cheapest first, until need is met (nil = no limit).
function Buying.PlanItems(listings, maxUnit, need)
	local out, got = {}, 0
	for _, l in ipairs(listings or {}) do
		if l.unit > maxUnit then
			break
		end
		if need and got >= need then
			break
		end
		if not l.own and l.auctionID and l.buyout then
			out[#out + 1] = l
			got = got + l.qty
		end
	end
	return out, got
end

-- Pure: the safety reason for a purchase, or nil when it needs no extra click.
function Buying.SafetyReason(total, unit, market, safety)
	if safety.spendGold and safety.spendGold > 0 and total > safety.spendGold * 10000 then
		return "this spends " .. Money.Plain(total)
	end
	if market and market > 0 and safety.overMarket and unit > market * safety.overMarket then
		return string.format("%d%% of market price", math.floor(unit / market * 100 + 0.5))
	end
	return nil
end

-- ------------------------------------------------------------------ lists
local function lists()
	return ns.DB.profile.shopping.lists
end

function Buying:ListNames()
	local out = {}
	for _, name in ipairs(ns.Compat.SortedKeys(lists())) do
		out[#out + 1] = { name, name }
	end
	return out
end

function Buying:Current()
	local s = ns.DB.profile.shopping
	if not s.current or not lists()[s.current] then
		s.current = next(lists())
	end
	return s.current
end

function Buying:SetCurrent(name)
	ns.DB.profile.shopping.current = name
	ns.WC:SendMessage("WC_SHOPPING_UPDATED")
end

function Buying:CreateList(name)
	name = name and strtrim(name) or ""
	if name == "" then
		return
	end
	lists()[name] = lists()[name] or {}
	self:SetCurrent(name)
end

function Buying:DeleteList(name)
	lists()[name] = nil
	if ns.DB.profile.shopping.current == name then
		ns.DB.profile.shopping.current = nil
	end
	ns.WC:SendMessage("WC_SHOPPING_UPDATED")
end

function Buying:SetItem(listName, itemID, max, qty)
	local l = lists()[listName]
	if not l then
		return
	end
	l[itemID] = { max = max, qty = qty or 0 }
	ns.WC:SendMessage("WC_SHOPPING_UPDATED")
end

function Buying:RemoveItem(listName, itemID)
	local l = lists()[listName]
	if l then
		l[itemID] = nil
		ns.WC:SendMessage("WC_SHOPPING_UPDATED")
	end
end

-- ------------------------------------------------------------------ queueing buys
local function owned(itemID)
	return C_Item.GetItemCount(itemID, true) or 0
end

-- Search one item and queue buys at or below maxUnit. need nil = no limit.
function Buying:BuyItem(itemID, maxUnit, need, onDone)
	ns.Search:Queue(itemID, function(res)
		local queued = 0
		if res then
			local market = ns.Rules:Reference(itemID)
			local safety = ns.DB.profile.safety
			local name = ns.MainFrame.ItemName(itemID)
			if res.commodity then
				local qty, total, worst = Buying.PlanCommodity(res.listings, maxUnit, need)
				if qty > 0 then
					ns.ActionQueue:Add({
						kind = "buyCommodity", itemID = itemID, qty = qty, maxUnit = maxUnit, expectedUnit = worst,
						safety = Buying.SafetyReason(total, worst, market, safety),
						label = string.format("Buy %d %s for ~%s (max %s each)", qty, name, Money.Plain(total), Money.Plain(maxUnit)),
					})
					queued = 1
				end
			else
				local picks = Buying.PlanItems(res.listings, maxUnit, need)
				for _, l in ipairs(picks) do
					ns.ActionQueue:Add({
						kind = "buyItem", itemID = itemID, auctionID = l.auctionID, buyout = l.buyout,
						safety = Buying.SafetyReason(l.buyout, l.unit, market, safety),
						label = string.format("Buy %s%s for %s", l.qty > 1 and (l.qty .. "x ") or "", l.link or name, Money.Plain(l.buyout)),
					})
					queued = queued + 1
				end
			end
		end
		if onDone then
			onDone(queued, res ~= nil)
		end
	end)
end

function Buying:RunList(name)
	name = name or self:Current()
	local l = name and lists()[name]
	if not l or not next(l) then
		ns.WC:Print("That shopping list is empty.")
		return
	end
	if not ns.Scanner.ahOpen then
		ns.WC:Print("Open the auction house first.")
		return
	end
	local items, left, total, failed = {}, 0, 0, 0
	for itemID, it in pairs(l) do
		local need = nil
		if it.qty and it.qty > 0 then
			need = it.qty - owned(itemID)
		end
		if need == nil or need > 0 then
			items[#items + 1] = { itemID, it.max, need }
		end
	end
	if #items == 0 then
		ns.WC:Print("You already have the target amount of everything on '" .. name .. "'.")
		return
	end
	left = #items
	self.running = left
	ns.WC:SendMessage("WC_SHOPPING_UPDATED")
	for _, x in ipairs(items) do
		self:BuyItem(x[1], x[2], x[3], function(queued, ok)
			left = left - 1
			total = total + queued
			if not ok then
				failed = failed + 1
			end
			self.running = left > 0 and left or nil
			if left == 0 then
				ns.WC:Print(string.format("Shopping list '%s': %d purchases queued%s. Click the action button once per step.",
					name, total, failed > 0 and string.format(" (%d searches timed out)", failed) or ""))
			end
			ns.WC:SendMessage("WC_SHOPPING_UPDATED")
		end)
	end
end
