-- Side panel docked to the right of the auction house: Sell, Buy, Deals and Queue views, plus the
-- big action button that runs one queued action per click.
local _, ns = ...
local Skin, Widgets, Money, MF = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame
local Q = ns.ActionQueue

local Panel = {}
ns.AHPanel = Panel

Panel.views = { "Sell", "Buy", "Deals", "Queue" }

local function itemCell(r)
	return r.link or MF.ItemName(r.itemID)
end

local function buildSell(v)
	local refresh = Skin:Button(v, "Bags", 54, 20)
	refresh:SetPoint("TOPLEFT", 0, 0)
	refresh:SetScript("OnClick", function()
		ns.Selling:ScanBags()
	end)
	local check = Skin:Button(v, "Check prices", 90, 20)
	check:SetPoint("LEFT", refresh, "RIGHT", 4, 0)
	check:SetScript("OnClick", function()
		ns.Selling:CheckPrices()
	end)
	local post = Skin:Button(v, "Queue posts", 90, 20)
	post:SetPoint("LEFT", check, "RIGHT", 4, 0)
	post:SetScript("OnClick", function()
		ns.Selling:QueuePosts()
		Panel:Show("Queue")
	end)
	local cancel = Skin:Button(v, "Cancel scan", 90, 20)
	cancel:SetPoint("LEFT", post, "RIGHT", 4, 0)
	cancel:SetScript("OnClick", function()
		ns.Selling:CancelScan()
	end)
	v.status = Skin:Text(v, "dim")
	v.status:SetPoint("TOPLEFT", 2, -26)
	v.status:SetPoint("TOPRIGHT", -2, -26)
	v.table = Widgets:Table(v, {
		{ title = "Post", width = 30, text = function(r) return ns.Selling:IsIncluded(r.itemID) and "|cff33ff99[x]|r" or "|cff808080[ ]|r" end },
		{ title = "Item", width = 110, text = itemCell, sort = function(r) return C_Item.GetItemNameByID(r.itemID) or "" end },
		{ title = "Qty", width = 32, align = "RIGHT", text = function(r) return tostring(r.qty) end, sort = function(r) return r.qty end },
		{ title = "Lowest", width = 62, align = "RIGHT", text = function(r) return r.lowest and Money.Format(r.lowest, { short = true }) or "" end },
		{ title = "Post at", width = 66, align = "RIGHT",
			text = function(r) return r.price and ((r.live and "" or "|cff808080~|r") .. Money.Format(r.price, { short = true })) or "|cffff6060skip|r" end },
	}, 18)
	v.table:SetPoint("TOPLEFT", 0, -42)
	v.table:SetPoint("BOTTOMRIGHT", 0, 0)
	function v:Refresh()
		local rows = {}
		for _, e in ipairs(ns.Selling.entries) do
			e.tooltip = nil
			e.onClick = function(r)
				ns.Selling:ToggleInclude(r.itemID)
			end
			rows[#rows + 1] = e
		end
		self.table:SetData(rows, "No sellable items. Press Bags to look again.")
		local s = ns.Selling
		if s.checking then
			self.status:SetText("Checking prices... " .. s.checking .. " left")
		elseif s.cancelScanning then
			self.status:SetText("Checking your auctions for undercuts...")
		else
			self.status:SetText("Click a row to tick it for posting. |cff808080~|r = estimate until checked.")
		end
	end
end

local function buildBuy(v)
	v.listDD = Widgets:Dropdown(v, 150, function()
		local o = ns.Buying:ListNames()
		if #o == 0 then
			o = { { "", "No lists yet" } }
		end
		return o
	end, function()
		return ns.Buying:Current() or ""
	end, function(val)
		if val ~= "" then
			ns.Buying:SetCurrent(val)
		end
	end)
	v.listDD:SetPoint("TOPLEFT", 0, 0)
	local run = Skin:Button(v, "Buy list", 80, 20)
	run:SetPoint("LEFT", v.listDD, "RIGHT", 4, 0)
	run:SetScript("OnClick", function()
		ns.Buying:RunList()
		Panel:Show("Queue")
	end)
	local edit = Skin:Button(v, "Edit lists", 80, 20)
	edit:SetPoint("LEFT", run, "RIGHT", 4, 0)
	edit:SetScript("OnClick", function()
		MF:Open("Buying")
	end)
	v.status = Skin:Text(v, "dim")
	v.status:SetPoint("TOPLEFT", 2, -28)
	v.table = Widgets:Table(v, {
		{ title = "Item", width = 146, text = itemCell, sort = function(r) return C_Item.GetItemNameByID(r.itemID) or "" end },
		{ title = "Max", width = 70, align = "RIGHT", text = function(r) return Money.Format(r.max, { short = true }) end },
		{ title = "Target", width = 44, align = "RIGHT", text = function(r) return r.qty > 0 and tostring(r.qty) or "any" end },
		{ title = "Have", width = 40, align = "RIGHT", text = function(r) return tostring(r.have) end },
	}, 18)
	v.table:SetPoint("TOPLEFT", 0, -44)
	v.table:SetPoint("BOTTOMRIGHT", 0, 0)
	function v:Refresh()
		self.listDD:Refresh()
		local name = ns.Buying:Current()
		local rows = {}
		for itemID, it in pairs(name and ns.DB.profile.shopping.lists[name] or {}) do
			rows[#rows + 1] = { itemID = itemID, max = it.max, qty = it.qty or 0, have = C_Item.GetItemCount(itemID, true) or 0,
				onClick = function()
					ns.Buying:BuyItem(itemID, it.max, (it.qty or 0) > 0 and math.max(0, it.qty - (C_Item.GetItemCount(itemID, true) or 0)) or nil)
					Panel:Show("Queue")
				end }
		end
		self.table:SetData(rows, name and "This list is empty. Use Edit lists." or "No shopping lists yet. Use Edit lists.")
		self.status:SetText(ns.Buying.running and ("Searching... " .. ns.Buying.running .. " left") or "Click an item to buy just that one.")
	end
end

local function buildDeals(v)
	local refresh = Skin:Button(v, "Refresh", 70, 20)
	refresh:SetPoint("TOPLEFT", 0, 0)
	refresh:SetScript("OnClick", function()
		ns.Deals:Recompute()
	end)
	v.status = Skin:Text(v, "dim")
	v.status:SetPoint("LEFT", refresh, "RIGHT", 8, 0)
	v.table = Widgets:Table(v, {
		{ title = "Item", width = 126, text = itemCell, sort = function(r) return C_Item.GetItemNameByID(r.itemID) or "" end },
		{ title = "Lowest", width = 62, align = "RIGHT", text = function(r) return Money.Format(r.min, { short = true }) end, sort = function(r) return r.min end },
		{ title = "Profit", width = 62, align = "RIGHT", text = function(r) return Money.Format(r.profit, { short = true }) end, sort = function(r) return r.profit end },
		{ title = "Why", width = 50, text = function(r) return r.kind == "vendor" and "vendor" or (math.floor(r.min / r.market * 100 + 0.5) .. "%") end },
	}, 18)
	v.table:SetPoint("TOPLEFT", 0, -26)
	v.table:SetPoint("BOTTOMRIGHT", 0, 0)
	v.table:SortBy(3, true)
	function v:Refresh()
		local rows = {}
		for _, d in ipairs(ns.Deals.list) do
			d.onClick = function(r)
				ns.Deals:Buy(r)
				Panel:Show("Queue")
			end
			rows[#rows + 1] = d
		end
		self.table:SetData(rows, "No deals in the current prices. Run a full scan, or loosen the deal settings.")
		self.status:SetText(#rows .. " deals. Click one to search and queue it.")
	end
end

local STATUS = {
	pending = "|cffffffff>|r", done = "|cff33ff99ok|r", failed = "|cffff6060x|r", skipped = "|cff808080-|r",
}

local function buildQueue(v)
	local clearDone = Skin:Button(v, "Clear finished", 100, 20)
	clearDone:SetPoint("TOPLEFT", 0, 0)
	clearDone:SetScript("OnClick", function()
		Q:RemoveDone()
	end)
	local clearAll = Skin:Button(v, "Clear all", 80, 20)
	clearAll:SetPoint("LEFT", clearDone, "RIGHT", 4, 0)
	clearAll:SetScript("OnClick", function()
		Q:Clear()
	end)
	v.table = Widgets:Table(v, {
		{ title = "", width = 22, text = function(r) return r == Q:Current() and "|cffffd100>>|r" or STATUS[r.status] or "" end },
		{ title = "Action", width = 284, text = function(r) return r.label .. (r.note and ("  |cff808080" .. r.note .. "|r") or "") end },
	}, 18)
	v.table:SetPoint("TOPLEFT", 0, -26)
	v.table:SetPoint("BOTTOMRIGHT", 0, 0)
	function v:Refresh()
		local rows = {}
		for _, a in ipairs(Q.actions) do
			a.tooltip = a.label .. (a.note and ("\n" .. a.note) or "")
			rows[#rows + 1] = a
		end
		self.table:SetData(rows, "Nothing queued.")
	end
end

local BUILDERS = { Sell = buildSell, Buy = buildBuy, Deals = buildDeals, Queue = buildQueue }

function Panel:Build()
	local ah = _G.AuctionHouseFrame
	local f = CreateFrame("Frame", "WowconomistAHPanel", ah, "BackdropTemplate")
	f:SetWidth(360)
	f:SetPoint("TOPLEFT", ah, "TOPRIGHT", 2, 0)
	f:SetPoint("BOTTOMLEFT", ah, "BOTTOMRIGHT", 2, 0)
	f:SetFrameStrata(ah:GetFrameStrata())
	f:EnableMouse(true)
	f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
	f:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
	f:SetBackdropBorderColor(0.3, 0.3, 0.35, 1)

	local title = Skin:Text(f, "header")
	title:SetPoint("TOPLEFT", 8, -8)
	title:SetText("Wowconomist")
	local hide = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	hide:SetSize(22, 22)
	hide:SetPoint("TOPRIGHT", -2, -2)
	hide:SetScript("OnClick", function()
		ns.DB.profile.ahPanelHidden = true
		f:Hide()
		Panel:EnsureToggle()
	end)

	f.tabs, f.views = {}, {}
	local x = 8
	for _, name in ipairs(self.views) do
		local b = Skin:Button(f, name, 78, 22)
		b:SetPoint("TOPLEFT", x, -28)
		b:SetScript("OnClick", function()
			self:Show(name)
		end)
		f.tabs[name] = b
		x = x + 84
		local v = CreateFrame("Frame", nil, f)
		v:SetPoint("TOPLEFT", 8, -56)
		v:SetPoint("BOTTOMRIGHT", -8, 70)
		v:Hide()
		f.views[name] = v
	end

	-- The big button: one click = one action. A keybinding does the same (Key Bindings > AddOns).
	local go = Skin:Button(f, "Queue empty", 344, 34)
	go:SetPoint("BOTTOMLEFT", 8, 30)
	go:SetScript("OnClick", function()
		ns.Compat.SafeCall("next action", Q.Click, Q)
	end)
	go:SetScript("OnEnter", function(btn)
		local a = Q:Current()
		GameTooltip:SetOwner(btn, "ANCHOR_TOP")
		GameTooltip:AddLine(Q:ButtonText(), 1, 1, 1, true)
		if a and a.note then
			GameTooltip:AddLine(a.note, 1, 0.82, 0, true)
		end
		if not a then
			GameTooltip:AddLine("Tick items in Sell, then click here to queue them. Each later click posts one.", 0.7, 0.7, 0.7, true)
		end
		GameTooltip:AddLine("One click runs one action. You can bind a key to this in Key Bindings > AddOns > Wowconomist.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	go:SetScript("OnLeave", GameTooltip_Hide)
	f.go = go
	local skip = Skin:Button(f, "Skip", 70, 20)
	skip:SetPoint("BOTTOMLEFT", 8, 6)
	skip:SetScript("OnClick", function()
		Q:Skip()
	end)
	f.counts = Skin:Text(f, "dim")
	f.counts:SetPoint("LEFT", skip, "RIGHT", 10, 0)

	self.frame = f
	local function refresh()
		self:Refresh()
	end
	for _, m in ipairs({ "WC_QUEUE_CHANGED", "WC_SELLING_UPDATED", "WC_SHOPPING_UPDATED", "WC_DEALS_UPDATED", "WC_SEARCH_PROGRESS" }) do
		ns.WC:RegisterMessage(m, refresh)
	end
	ns.WC:RegisterMessage("WC_ITEM_NAMES", function()
		if f:IsShown() then
			self:Refresh()
		end
	end)
	self:Show(self.current or "Sell")
	ns.Selling:ScanBags()
end

function Panel:Show(name)
	local f = self.frame
	self.current = name
	for n, v in pairs(f.views) do
		local on = n == name
		f.tabs[n]:SetSelected(on)
		if on and not v.built then
			v.built = true
			BUILDERS[n](v)
		end
		v:SetShown(on)
	end
	self:Refresh()
end

function Panel:Refresh()
	local f = self.frame
	if not f or not f:IsShown() then
		return
	end
	local v = f.views[self.current]
	if v and v.Refresh then
		ns.Compat.SafeCall("AH panel", v.Refresh, v)
	end
	f.go:SetText(Q:ButtonText())
	local c = Q:Counts()
	local searching = ns.Search:Pending()
	f.counts:SetText(string.format("%d queued, %d done%s", c.pending, c.done, searching > 0 and (", " .. searching .. " searching") or ""))
end

-- Small button on the AH to bring the panel back after hiding it.
function Panel:EnsureToggle()
	if self.toggle then
		self.toggle:Show()
		return
	end
	local b = Skin:Button(_G.AuctionHouseFrame, "Wowconomist", 100, 22)
	b:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 2, 0)
	b:SetScript("OnClick", function()
		ns.DB.profile.ahPanelHidden = false
		b:Hide()
		self.frame:Show()
		self:Refresh()
	end)
	self.toggle = b
end

function Panel:Enable()
	ns.WC:RegisterMessage("WC_AH_SHOW", function()
		ns.Compat.SafeCall("AH panel", function()
			if not self.frame then
				self:Build()
			end
			if ns.DB.profile.ahPanelHidden then
				self.frame:Hide()
				self:EnsureToggle()
			else
				self.frame:Show()
				ns.Selling:ScanBags()
				self:Refresh()
			end
		end)
	end)
end
