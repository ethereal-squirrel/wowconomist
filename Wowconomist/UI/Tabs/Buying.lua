-- Buying tab: shopping list editor, deal settings and safety checks.
local _, ns = ...
local Skin, Widgets, Money, MF = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame

local function build(c)
	local profile = ns.DB.profile

	local left = Skin:Panel(c)
	left:SetPoint("TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", 0, 0)
	left:SetWidth(560)

	c.listDD = Widgets:Dropdown(left, 160, function()
		local o = ns.Buying:ListNames()
		if #o == 0 then
			o = { { "", "No lists yet" } }
		end
		return o
	end, function()
		return ns.Buying:Current() or ""
	end, function(v)
		if v ~= "" then
			ns.Buying:SetCurrent(v)
		end
	end)
	c.listDD:SetPoint("TOPLEFT", 8, -8)
	local newName = Skin:EditBox(left, 120)
	newName:SetPoint("LEFT", c.listDD, "RIGHT", 10, 0)
	local create = Skin:Button(left, "New list", 80, 22)
	create:SetPoint("LEFT", newName, "RIGHT", 6, 0)
	create:SetScript("OnClick", function()
		ns.Buying:CreateList(newName:GetText())
		newName:SetText("")
	end)
	local del = Skin:Button(left, "Delete list", 90, 22)
	del:SetPoint("LEFT", create, "RIGHT", 6, 0)
	del:SetScript("OnClick", function()
		local name = ns.Buying:Current()
		if name then
			ns.Buying:DeleteList(name)
		end
	end)

	-- Item editor row.
	local il = Skin:Text(left, "small")
	il:SetPoint("TOPLEFT", 10, -40)
	il:SetText("Item (Shift-click)")
	c.itemBox = Widgets:ItemBox(left, 190)
	c.itemBox:SetPoint("TOPLEFT", 8, -54)
	local ml = Skin:Text(left, "small")
	ml:SetPoint("TOPLEFT", 210, -40)
	ml:SetText("Max price each")
	c.maxBox = Skin:EditBox(left, 100)
	c.maxBox:SetPoint("TOPLEFT", 208, -54)
	local ql = Skin:Text(left, "small")
	ql:SetPoint("TOPLEFT", 318, -40)
	ql:SetText("Target (0 = any)")
	c.qtyBox = Skin:EditBox(left, 70)
	c.qtyBox:SetPoint("TOPLEFT", 316, -54)
	local save = Skin:Button(left, "Add / update", 96, 22)
	save:SetPoint("TOPLEFT", 394, -53)
	save:SetScript("OnClick", function()
		local name = ns.Buying:Current()
		if not name then
			ns.Buying:CreateList("Shopping")
			name = ns.Buying:Current()
		end
		local id = c.itemBox:GetItemID()
		local max = Money.Parse(c.maxBox:GetText())
		if not id then
			ns.WC:Print("Item not recognised. Shift-click an item into the box.")
			return
		end
		if not max or max <= 0 then
			-- Default to the market price when no maximum is given.
			max = ns.Rules:Reference(id)
			if not max then
				ns.WC:Print("Enter a maximum price, e.g. 1g 50s.")
				return
			end
		end
		ns.Buying:SetItem(name, id, max, tonumber(c.qtyBox:GetText()) or 0)
		c.itemBox:SetText("")
		c.maxBox:SetText("")
		c.qtyBox:SetText("")
	end)
	local remove = Skin:Button(left, "Remove", 60, 22)
	remove:SetPoint("LEFT", save, "RIGHT", 4, 0)
	remove:SetScript("OnClick", function()
		local id = c.itemBox:GetItemID()
		local name = ns.Buying:Current()
		if id and name then
			ns.Buying:RemoveItem(name, id)
			c.itemBox:SetText("")
		end
	end)

	c.items = Widgets:Table(left, {
		{ title = "Item", width = 230, icon = function(r) return MF.ItemIcon(r.itemID) end, text = function(r) return MF.ItemName(r.itemID) end,
			sort = function(r) return C_Item.GetItemNameByID(r.itemID) or "" end },
		{ title = "Max each", width = 90, align = "RIGHT", text = function(r) return Money.Format(r.max, { short = true }) end, sort = function(r) return r.max end },
		{ title = "Market", width = 90, align = "RIGHT", text = function(r) return Money.Format(ns.Rules:Reference(r.itemID), { short = true }) end },
		{ title = "Target", width = 50, align = "RIGHT", text = function(r) return r.qty > 0 and tostring(r.qty) or "any" end },
		{ title = "Have", width = 40, align = "RIGHT", text = function(r) return tostring(C_Item.GetItemCount(r.itemID, true) or 0) end },
	})
	c.items:SetPoint("TOPLEFT", 6, -86)
	c.items:SetPoint("BOTTOMRIGHT", -6, 6)

	-- Right: deals and safety settings.
	local right = Skin:Panel(c)
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
	right:SetPoint("BOTTOMRIGHT", 0, 0)
	local y = -8
	local function header(text)
		local h = Skin:Text(right, "header")
		h:SetPoint("TOPLEFT", 10, y)
		h:SetText(text)
		y = y - 24
	end
	local function numField(label, get, set, fmt)
		local l = Skin:Text(right, "normal")
		l:SetPoint("TOPLEFT", 14, y - 3)
		l:SetText(label)
		local e = Skin:EditBox(right, 80)
		e:SetPoint("TOPLEFT", 200, y)
		e:SetText(fmt(get()))
		e:SetScript("OnEditFocusLost", function(box)
			set(box:GetText())
			box:SetText(fmt(get()))
		end)
		y = y - 26
	end
	local function check(label, tbl, key)
		local cb = Skin:Check(right, label, function()
			return tbl[key]
		end, function(v)
			tbl[key] = v
		end)
		cb:SetPoint("TOPLEFT", 10, y)
		y = y - 26
	end
	header("Deals")
	numField("Below % of market", function()
		return profile.deals.pct
	end, function(t)
		local v = tonumber(t)
		if v and v > 0 and v < 100 then
			profile.deals.pct = v / 100
		end
	end, function(v)
		return tostring(math.floor(v * 100 + 0.5))
	end)
	numField("Minimum profit each", function()
		return profile.deals.minProfit
	end, function(t)
		local v = Money.Parse(t)
		if v then
			profile.deals.minProfit = v
		end
	end, Money.Plain)
	check("Include items below vendor price", profile.deals, "vendorFlips")
	check("Alert in chat when a deal appears", profile.deals, "alerts")
	check("Play a sound with alerts", profile.deals, "sound")
	y = y - 10
	header("Safety (one extra click)")
	numField("Purchases over (gold)", function()
		return profile.safety.spendGold
	end, function(t)
		local v = tonumber(t)
		if v and v >= 0 then
			profile.safety.spendGold = v
		end
	end, tostring)
	numField("Prices over % of market", function()
		return profile.safety.overMarket
	end, function(t)
		local v = tonumber(t)
		if v and v > 0 then
			profile.safety.overMarket = v / 100
		end
	end, function(v)
		return tostring(math.floor(v * 100 + 0.5))
	end)
end

local function refresh(c)
	c.listDD:Refresh()
	local name = ns.Buying:Current()
	local rows = {}
	for itemID, it in pairs(name and ns.DB.profile.shopping.lists[name] or {}) do
		rows[#rows + 1] = { itemID = itemID, max = it.max, qty = it.qty or 0, onClick = function(r)
			local _, link = C_Item.GetItemInfo(r.itemID)
			c.itemBox:SetText(link or tostring(r.itemID))
			c.maxBox:SetText(Money.Plain(r.max))
			c.qtyBox:SetText(tostring(r.qty))
		end }
	end
	c.items:SetData(rows, name and "Empty list. Shift-click an item into the box, set a max price, then Add." or "Create a list with New list.")
end

ns.MainFrame:RegisterTab("Buying", { build = build, refresh = refresh })
