-- Prices tab: searchable list of every priced item, the price history of the clicked item, scans
-- (full, one category, one shopping list), export and guild sharing status.
local _, ns = ...
local Skin, Widgets, Money, MF, L = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.L
local Compat = ns.Compat

local function categoryMenu(btn)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(btn, function(_, root)
		local cats = ns.Scanner:Categories()
		if not ns.Scanner.ahOpen or #cats == 0 then
			root:CreateTitle(L["Open the auction house first."])
			return
		end
		for _, cat in ipairs(cats) do
			local function scan(name, filters)
				return function()
					Compat.SafeCall("category scan", ns.Scanner.StartCategory, ns.Scanner, name, filters)
				end
			end
			if #cat.subs == 0 then
				root:CreateButton(cat.name, scan(cat.name, cat.filters))
			else
				local e = root:CreateButton(cat.name)
				e:CreateButton(string.format(L["All %s"], cat.name), scan(cat.name, cat.filters))
				for _, sub in ipairs(cat.subs) do
					e:CreateButton(sub.name, scan(cat.name .. " - " .. sub.name, sub.filters))
				end
			end
		end
	end)
end

local function listMenu(btn)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		return
	end
	MenuUtil.CreateContextMenu(btn, function(_, root)
		local names = Compat.SortedKeys(ns.DB.profile.shopping.lists)
		if #names == 0 then
			root:CreateTitle(L["No shopping lists yet (Buying tab)."])
			return
		end
		for _, name in ipairs(names) do
			root:CreateButton(name, function()
				Compat.SafeCall("list scan", ns.Scanner.ScanList, ns.Scanner, name)
			end)
		end
	end)
end

local function build(c)
	local search = Skin:EditBox(c, 200)
	search:SetPoint("TOPLEFT", 6, -2)
	local hint = Skin:Text(c, "dim")
	hint:SetPoint("LEFT", search, "RIGHT", 8, 0)
	hint:SetText(L["Search item names"])
	search:SetScript("OnTextChanged", function(e)
		hint:SetShown(e:GetText() == "")
		c.filter = e:GetText():lower()
		if c.refreshTimer then
			c.refreshTimer:Cancel()
		end
		c.refreshTimer = C_Timer.NewTimer(0.3, function()
			c:Populate()
		end)
	end)

	local export = Skin:Button(c, L["Export"], 70, 22)
	export:SetPoint("TOPRIGHT", -2, -2)
	export:SetScript("OnClick", function()
		ns.Export:Open("prices")
	end)
	local list = Skin:Button(c, L["Scan list"] .. "  |cff808080v|r", 100, 22)
	list:SetPoint("RIGHT", export, "LEFT", -6, 0)
	list:SetScript("OnClick", listMenu)
	local cat = Skin:Button(c, L["Scan category"] .. "  |cff808080v|r", 130, 22)
	cat:SetPoint("RIGHT", list, "LEFT", -6, 0)
	cat:SetScript("OnClick", categoryMenu)
	local scan = Skin:Button(c, L["Full scan"], 90, 22)
	scan:SetPoint("RIGHT", cat, "LEFT", -6, 0)
	scan:SetScript("OnClick", function()
		Compat.SafeCall("full scan", ns.Scanner.StartFull, ns.Scanner)
	end)

	-- Price history of the clicked item
	local chartPanel = Skin:Panel(c)
	chartPanel:SetPoint("BOTTOMLEFT", 0, 38)
	chartPanel:SetPoint("BOTTOMRIGHT", 0, 38)
	chartPanel:SetHeight(130)
	c.chartTitle = Skin:Text(chartPanel, "small")
	c.chartTitle:SetPoint("TOPLEFT", 8, -6)
	c.chart = Widgets:Chart(chartPanel)
	c.chart:SetPoint("TOPLEFT", 4, -20)
	c.chart:SetPoint("BOTTOMRIGHT", -4, 4)

	local panel = Skin:Panel(c)
	panel:SetPoint("TOPLEFT", 0, -30)
	panel:SetPoint("BOTTOMRIGHT", chartPanel, "TOPRIGHT", 0, 6)
	local cols = {
		{ title = L["Item"], width = 280, icon = function(r) return MF.ItemIcon(r.itemID) end,
			text = function(r) return r.name end, sort = function(r) return r.plain end },
		{ title = L["Market"], width = 85, align = "RIGHT", text = function(r) return Money.Format(r.market, { short = true }) end, sort = function(r) return r.market end },
		{ title = L["Lowest"], width = 85, align = "RIGHT", text = function(r) return Money.Format(r.min, { short = true }) end, sort = function(r) return r.min end },
		{ title = L["Listed"], width = 50, align = "RIGHT", text = function(r) return tostring(r.qty) end, sort = function(r) return r.qty end },
		{ title = L["Age"], width = 40, align = "RIGHT", text = function(r) return ns.Value.Age(r.age) end, sort = function(r) return -r.age end },
		{ title = L["Vendor"], width = 75, align = "RIGHT", text = function(r) return r.vendor and Money.Format(r.vendor, { short = true }) or "" end, sort = function(r) return r.vendor or 0 end },
		{ title = L["Value"], width = 85, align = "RIGHT", text = function(r) return Money.Format(r.value, { short = true }) end, sort = function(r) return r.value or 0 end },
	}
	local tbl = Widgets:Table(panel, cols, 18)
	tbl:SetPoint("TOPLEFT", 6, -6)
	tbl:SetPoint("BOTTOMRIGHT", -6, 6)
	tbl:SortBy(4, true)
	c.table = tbl

	c.count = Skin:Text(c, "dim")
	c.count:SetPoint("BOTTOMLEFT", 4, 20)
	c.sync = Skin:Text(c, "dim")
	c.sync:SetPoint("BOTTOMLEFT", 4, 4)
	c.status = Skin:Text(c, "small")
	c.status:SetPoint("BOTTOMRIGHT", -4, 20)
	c.status:SetJustifyH("RIGHT")

	function c:ShowHistory(itemID)
		self.historyItem = itemID
		local _, _, _, points = ns.PriceDB:Averages(itemID)
		local pts = {}
		for _, p in ipairs(points or {}) do
			pts[#pts + 1] = { p[1] * 86400, p[2] }
		end
		self.chartTitle:SetText(string.format(L["Price history: %s (AH market, daily)"], MF.ItemName(itemID)))
		self.chart:SetPoints(pts, function(v)
			return Money.Format(v, { short = true })
		end, function(t)
			return date("%m-%d", t)
		end, L["Not enough history for this item yet: it builds up one point per day."])
	end

	function c:Populate()
		local rows, filter, now = {}, self.filter or "", time()
		local total = 0
		local function onClick(r)
			c:ShowHistory(r.itemID)
		end
		for itemID in ns.PriceDB:Each() do
			total = total + 1
			local p = ns.PriceDB:Get(itemID)
			local plain = C_Item.GetItemNameByID(itemID)
			if p and (filter == "" or (plain and plain:lower():find(filter, 1, true))) then
				local value, _, _, vendor = ns.Value:Get(itemID)
				rows[#rows + 1] = {
					itemID = itemID, name = MF.ItemName(itemID), plain = plain or "", market = p.market,
					min = p.min, qty = p.qty, age = now - p.seen, vendor = vendor,
					value = value, onClick = onClick,
				}
			end
			-- Cap the unfiltered list; searching narrows it down.
			if filter == "" and #rows >= 2000 then
				break
			end
		end
		self.table:SetData(rows, total == 0 and L["No prices yet. Open the auction house and press Full scan."] or L["No matches."])
		self.count:SetText(string.format(L["%d items priced%s. Click an item for its price history."], total,
			(filter == "" and #rows < total) and L[" (showing 2000, search to narrow)"] or ""))
		if not self.historyItem then
			self.chartTitle:SetText(L["Price history"])
			self.chart:SetPoints({}, tostring, tostring, L["Click an item to see its price history."])
		end
	end
end

local function refresh(c)
	c.status:SetText(ns.Scanner:StatusText())
	c.sync:SetText(ns.Sync and ns.Sync:StatusText() or "")
	if ns.Scanner.state == "idle" then
		c:Populate()
		if c.historyItem then
			c:ShowHistory(c.historyItem)
		end
	end
end

ns.MainFrame:RegisterTab("Prices", { build = build, refresh = refresh })
