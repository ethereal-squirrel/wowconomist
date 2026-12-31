-- One queue, one big button: posts, cancels and purchases, one click each.
-- Posting, cancelling and buying need a hardware event, so every step is one click (or one press of
-- the "Wowconomist: next action" keybinding). Each click runs the current action and then waits for
-- the server's answer before the next click is accepted.
--
-- Action fields: kind = "post" | "cancel" | "buyCommodity" | "buyItem", label, itemID, plus:
--   post:         commodity, bag, slot, qty, unit (commodity) or buyout (item), duration
--   cancel:       auctionID
--   buyCommodity: qty, maxUnit, expectedUnit
--   buyItem:      auctionID, buyout
--   any:          safety = "reason" -> one extra click to acknowledge before it runs
local _, ns = ...
local Compat = ns.Compat
local Money = ns.Money

local Q = {}
ns.ActionQueue = Q

Q.TIMEOUT = 12
Q.actions = {}
Q.state = "idle" -- idle | busy | confirm

local frame = CreateFrame("Frame")

local function changed()
	ns.WC:SendMessage("WC_QUEUE_CHANGED")
end

function Q:Add(action)
	action.status = "pending"
	self.actions[#self.actions + 1] = action
	changed()
	return action
end

function Q:Clear()
	if self.state == "busy" then
		ns.WC:Print("Wait for the current action to finish before clearing.")
		return
	end
	if self.state == "confirm" then
		local a = self:Current()
		if a and a.kind == "buyCommodity" and a.phase == "quote" then
			pcall(C_AuctionHouse.CancelCommoditiesPurchase)
		end
	end
	wipe(self.actions)
	self.state = "idle"
	changed()
end

function Q:RemoveDone()
	local keep = {}
	for _, a in ipairs(self.actions) do
		if a.status == "pending" or a == self:Current() then
			keep[#keep + 1] = a
		end
	end
	self.actions = keep
	changed()
end

function Q:Current()
	for _, a in ipairs(self.actions) do
		if a.status == "pending" then
			return a
		end
	end
	return nil
end

function Q:Counts()
	local c = { pending = 0, done = 0, failed = 0, skipped = 0 }
	for _, a in ipairs(self.actions) do
		c[a.status] = (c[a.status] or 0) + 1
	end
	return c
end

-- ------------------------------------------------------------------ per-kind behaviour
local function location(a)
	if a.bag and a.slot and C_Container.GetContainerItemID(a.bag, a.slot) == a.itemID then
		return ItemLocation:CreateFromBagAndSlot(a.bag, a.slot)
	end
	-- The item moved: find it again.
	for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			if C_Container.GetContainerItemID(bag, slot) == a.itemID then
				local info = C_Container.GetContainerItemInfo(bag, slot)
				if info and not info.isLocked then
					a.bag, a.slot = bag, slot
					return ItemLocation:CreateFromBagAndSlot(bag, slot)
				end
			end
		end
	end
	return nil
end

local KINDS = {}

KINDS.post = {
	start = function(a)
		local loc = location(a)
		if not loc then
			return "failed", "item is no longer in your bags"
		end
		a.loc = loc
		if a.commodity then
			C_AuctionHouse.PostCommodity(loc, a.duration, a.qty, a.unit)
		else
			C_AuctionHouse.PostItem(loc, a.duration, a.qty, nil, a.buyout)
		end
		return "busy"
	end,
	confirm = function(a)
		if a.commodity then
			C_AuctionHouse.ConfirmPostCommodity(a.loc, a.duration, a.qty, a.unit)
		else
			C_AuctionHouse.ConfirmPostItem(a.loc, a.duration, a.qty, nil, a.buyout)
		end
		return "busy"
	end,
	events = {
		AUCTION_HOUSE_AUCTION_CREATED = function(a)
			ns.DB:LogAuction(a.itemID, a.qty, "posted", a.commodity and a.unit or a.buyout)
			return "done"
		end,
		AUCTION_HOUSE_POST_WARNING = function(a)
			return "confirm", "The game warns this price is unusual. Click again to post anyway."
		end,
	},
}

KINDS.cancel = {
	start = function(a)
		C_AuctionHouse.CancelAuction(a.auctionID)
		return "busy"
	end,
	events = {
		AUCTION_CANCELED = function(a, auctionID)
			if auctionID == nil or auctionID == a.auctionID then
				return "done"
			end
		end,
	},
}

KINDS.buyCommodity = {
	start = function(a)
		a.phase = "quote"
		C_AuctionHouse.StartCommoditiesPurchase(a.itemID, a.qty)
		return "busy"
	end,
	confirm = function(a)
		a.phase = "buy"
		C_AuctionHouse.ConfirmCommoditiesPurchase(a.itemID, a.qty)
		return "busy"
	end,
	events = {
		COMMODITY_PRICE_UPDATED = function(a, unitPrice, totalPrice)
			if a.phase ~= "quote" then
				return nil
			end
			if unitPrice and a.maxUnit and unitPrice > a.maxUnit then
				pcall(C_AuctionHouse.CancelCommoditiesPurchase)
				return "skipped", "price rose to " .. Money.Plain(unitPrice) .. " each"
			end
			a.quoteTotal = totalPrice
			return "confirm", string.format("Quote: %s for %d (%s each). Click to buy.",
				Money.Plain(totalPrice), a.qty, Money.Plain(unitPrice))
		end,
		COMMODITY_PRICE_UNAVAILABLE = function()
			return "failed", "price unavailable (listings gone)"
		end,
		COMMODITY_PURCHASE_SUCCEEDED = function(a)
			if a.phase == "buy" then
				return "done"
			end
		end,
		COMMODITY_PURCHASE_FAILED = function()
			return "failed", "purchase failed"
		end,
	},
}

KINDS.buyItem = {
	start = function(a)
		C_AuctionHouse.PlaceBid(a.auctionID, a.buyout)
		return "busy"
	end,
	events = {
		AUCTION_HOUSE_PURCHASE_COMPLETED = function(a, auctionID)
			if auctionID == nil or auctionID == a.auctionID then
				return "done"
			end
		end,
	},
}

-- ------------------------------------------------------------------ state machine
local function settle(a, result, note)
	if result == "busy" then
		Q.state = "busy"
		Q.busySince = GetTime()
		local token = a
		C_Timer.After(Q.TIMEOUT, function()
			if Q.state == "busy" and Q:Current() == token and Q.busySince and GetTime() - Q.busySince >= Q.TIMEOUT - 0.1 then
				settle(token, "failed", "no response from the server")
			end
		end)
	elseif result == "confirm" then
		Q.state = "confirm"
		a.note = note
	elseif result then
		a.status = result -- done | failed | skipped
		a.note = note
		Q.state = "idle"
		if result ~= "done" then
			ns.WC:Print(string.format("%s: %s (%s)", result == "failed" and "Failed" or "Skipped", a.label, note or "?"))
		end
	end
	changed()
end

function Q:Click()
	if not ns.Scanner.ahOpen then
		ns.WC:Print("Open the auction house first.")
		return
	end
	if self.state == "busy" then
		return -- waiting for the server; extra clicks are ignored
	end
	local a = self:Current()
	if not a then
		-- Nothing waiting: first clear finished lines, then offer to queue the ticked items.
		local c = self:Counts()
		if c.done + c.failed + c.skipped > 0 then
			self:RemoveDone()
		elseif ns.Selling:TickedCount() > 0 then
			ns.Selling:QueuePosts()
			if ns.AHPanel and ns.AHPanel.Show then
				ns.AHPanel:Show("Queue")
			end
		end
		return
	end
	local kind = KINDS[a.kind]
	if self.state == "confirm" then
		if a.safety and not a.safetyAck then
			a.safetyAck = true
			self.state = "idle"
			a.note = nil
		elseif kind.confirm then
			local ok, result, note = pcall(kind.confirm, a)
			settle(a, ok and result or "failed", ok and note or tostring(result))
			return
		end
	end
	if a.safety and not a.safetyAck then
		settle(a, "confirm", "Check: " .. a.safety .. ". Click again to go ahead.")
		return
	end
	local ok, result, note = pcall(kind.start, a)
	settle(a, ok and result or "failed", ok and note or tostring(result))
end

-- Skip the current action without running it.
function Q:Skip()
	local a = self:Current()
	if not a or self.state == "busy" then
		return
	end
	if a.kind == "buyCommodity" and a.phase == "quote" and self.state == "confirm" then
		pcall(C_AuctionHouse.CancelCommoditiesPurchase)
	end
	settle(a, "skipped", "skipped by you")
end

function Q:ButtonText()
	local a = self:Current()
	if not a then
		local c = self:Counts()
		if c.done + c.failed + c.skipped > 0 then
			return string.format("Done (%d ok, %d failed, %d skipped): click to clear", c.done, c.failed, c.skipped)
		end
		local n = ns.Selling:TickedCount()
		if n > 0 then
			return string.format("Queue %d ticked %s for posting", n, n == 1 and "item" or "items")
		end
		return "Queue empty"
	end
	if self.state == "busy" then
		return "Waiting for server..."
	elseif self.state == "confirm" then
		return "Confirm: " .. a.label
	end
	return a.label
end

local function onEvent(_, event, ...)
	if Q.state == "idle" then
		return
	end
	local a = Q:Current()
	if not a then
		return
	end
	if event == "UI_ERROR_MESSAGE" then
		if Q.state == "busy" then
			local _, message = ...
			settle(a, "failed", message and tostring(message) or "error")
		end
		return
	end
	if event == "AUCTION_HOUSE_CLOSED" then
		if a.kind == "buyCommodity" and a.phase == "quote" then
			pcall(C_AuctionHouse.CancelCommoditiesPurchase)
		end
		Q.state = "idle"
		a.phase = nil
		changed()
		return
	end
	local h = KINDS[a.kind].events[event]
	if h then
		local ok, result, note = pcall(h, a, ...)
		if ok and result then
			settle(a, result, note)
		elseif not ok then
			settle(a, "failed", tostring(result))
		end
	end
end

function Q:Enable()
	local events = { UI_ERROR_MESSAGE = true, AUCTION_HOUSE_CLOSED = true }
	for _, k in pairs(KINDS) do
		for ev in pairs(k.events) do
			events[ev] = true
		end
	end
	for ev in pairs(events) do
		Compat.SafeRegister(frame, ev)
	end
	frame:SetScript("OnEvent", function(...)
		Compat.SafeCall("action queue", onEvent, ...)
	end)
end

-- Keybinding target (Bindings.xml). A key press is a hardware event, like a click.
BINDING_HEADER_WOWCONOMIST = "Wowconomist"
BINDING_NAME_WOWCONOMIST_ACTION = "Run next auction action"
function WowconomistAction()
	Compat.SafeCall("next action", Q.Click, Q)
end
