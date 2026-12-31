-- Mailbox helper: "Collect all" takes money and items one mail at a time, skipping cash-on-
-- delivery mail, and logs auction outcomes (sold / expired / cancelled / won) for sell-through.
-- Money taken is classified by the gold ledger's own mail hooks.
local _, ns = ...
local Compat = ns.Compat
local Money = ns.Money

local Mailbox = {}
ns.Mailbox = Mailbox

Mailbox.MAX_STEPS = 300

-- "Auction expired: %s" -> "^Auction expired: (.+)$"
local function toPattern(fmt)
	if type(fmt) ~= "string" then
		return nil
	end
	local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end

function Mailbox.Patterns(globals)
	globals = globals or _G
	return {
		sold = toPattern(globals.AUCTION_SOLD_MAIL_SUBJECT),
		expired = toPattern(globals.AUCTION_EXPIRED_MAIL_SUBJECT),
		cancelled = toPattern(globals.AUCTION_REMOVED_MAIL_SUBJECT),
		won = toPattern(globals.AUCTION_WON_MAIL_SUBJECT),
		outbid = toPattern(globals.AUCTION_OUTBID_MAIL_SUBJECT),
	}
end

-- Pure (unit-tested): what kind of auction mail is this? Returns kind or nil.
function Mailbox.Classify(subject, invoiceType, patterns)
	if invoiceType == "seller" then
		return "sold"
	end
	if type(subject) ~= "string" then
		return nil
	end
	for _, kind in ipairs({ "sold", "expired", "cancelled", "won", "outbid" }) do
		local p = patterns[kind]
		if p and subject:match(p) then
			return kind
		end
	end
	return nil
end

local frame = CreateFrame("Frame")
local run

local function freeSlots()
	if C_Container.CalculateTotalNumberOfFreeBagSlots then
		return C_Container.CalculateTotalNumberOfFreeBagSlots()
	end
	local n = 0
	for bag = 0, (NUM_BAG_SLOTS or 4) do
		n = n + (C_Container.GetContainerNumFreeSlots(bag) or 0)
	end
	return n
end

local function logMail(i, header)
	local subject, money = header.subject, header.money
	local invoiceType, itemName, _, _, _, _, _, _, _, count = GetInboxInvoiceInfo(i)
	local kind = Mailbox.Classify(subject, invoiceType, run.patterns)
	if not kind then
		return
	end
	local itemID, qty
	if kind == "sold" then
		itemID = ns.Value:ItemIDByName(itemName)
		qty = count
	else
		local _, id, _, c = GetInboxItem(i, 1)
		itemID, qty = id, c
	end
	if itemID then
		ns.DB:LogAuction(itemID, qty or 1, kind, kind == "sold" and money or 0)
	end
	run.counts[kind] = (run.counts[kind] or 0) + 1
end

local function header(i)
	local _, _, sender, subject, money, cod, daysLeft, hasItem = GetInboxHeaderInfo(i)
	return { sender = sender, subject = subject, money = money or 0, cod = cod or 0, daysLeft = daysLeft, hasItem = hasItem }
end

local function finish(reason)
	if not run then
		return
	end
	local gained = GetMoney() - run.startMoney
	local parts = {}
	for _, k in ipairs({ "sold", "expired", "cancelled", "won", "outbid" }) do
		if run.counts[k] then
			parts[#parts + 1] = run.counts[k] .. " " .. k
		end
	end
	ns.WC:Print(string.format("Mail collected: %s, %d mails with items%s.%s", Money.Format(gained), run.items,
		#parts > 0 and (" (" .. table.concat(parts, ", ") .. ")") or "", reason and (" " .. reason) or ""))
	if run.ticker then
		run.ticker:Cancel()
	end
	run = nil
	ns.WC:SendMessage("WC_MAIL_UPDATED")
end

local function step()
	if not run then
		return
	end
	if C_Mail.IsCommandPending and C_Mail.IsCommandPending() then
		return
	end
	run.steps = run.steps + 1
	if run.steps > Mailbox.MAX_STEPS then
		finish("Stopped after too many steps.")
		return
	end
	local bagsFull = freeSlots() == 0
	-- Highest index first, so taking a mail does not shift the ones still to do.
	for i = GetInboxNumItems(), 1, -1 do
		local h = header(i)
		local key = string.format("%s|%s|%s|%s", tostring(h.sender), tostring(h.subject), tostring(h.money), tostring(h.daysLeft))
		if h.cod == 0 and not run.done[key] and (h.money > 0 or (h.hasItem and not bagsFull)) then
			run.done[key] = true
			logMail(i, h)
			if h.hasItem and not bagsFull then
				run.items = run.items + 1
				AutoLootMailItem(i)
			else
				TakeInboxMoney(i)
			end
			return
		end
	end
	finish(bagsFull and "Your bags are full; some items were left." or nil)
end

function Mailbox:CollectAll()
	if run then
		return
	end
	run = { startMoney = GetMoney(), items = 0, steps = 0, done = {}, counts = {}, patterns = Mailbox.Patterns() }
	run.ticker = C_Timer.NewTicker(0.35, function()
		Compat.SafeCall("collect mail", step)
	end)
	ns.WC:SendMessage("WC_MAIL_UPDATED")
end

function Mailbox:Busy()
	return run ~= nil
end

function Mailbox:EnsureButton()
	if self.button or not _G.MailFrame then
		return
	end
	local b = ns.Skin:Button(MailFrame, "Collect all", 100, 22)
	b:SetPoint("BOTTOMRIGHT", MailFrame, "TOPRIGHT", 0, 2)
	b:SetScript("OnClick", function()
		Compat.SafeCall("collect mail", Mailbox.CollectAll, Mailbox)
	end)
	b:SetScript("OnEnter", function(btn)
		GameTooltip:SetOwner(btn, "ANCHOR_TOP")
		GameTooltip:AddLine("Wowconomist: collect all")
		GameTooltip:AddLine("Takes money and items from every mail except cash on delivery, and logs auction sales and expiries.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	ns.WC:RegisterMessage("WC_MAIL_UPDATED", function()
		b:SetText(run and "Collecting..." or "Collect all")
	end)
	self.button = b
end

function Mailbox:Enable()
	Compat.SafeRegister(frame, "MAIL_SHOW")
	Compat.SafeRegister(frame, "MAIL_CLOSED")
	frame:SetScript("OnEvent", function(_, event)
		if event == "MAIL_SHOW" then
			Compat.SafeCall("mail button", Mailbox.EnsureButton, Mailbox)
		elseif event == "MAIL_CLOSED" and run then
			finish("Mailbox closed.")
		end
	end)
end
