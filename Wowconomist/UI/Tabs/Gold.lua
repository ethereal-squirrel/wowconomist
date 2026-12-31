-- Gold tab: gold or net worth chart, income/expense by category, recent transactions, goals and export.
local _, ns = ...
local Skin, Widgets, Money, MF, Ledger, L = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.Ledger, ns.L

local function build(c)
	c.range, c.char = "week", ""
	local rangeDD = Widgets:Dropdown(c, 140, MF.TIMEFRAMES, function()
		return c.range
	end, function(v)
		c.range = v
		MF:Refresh()
	end)
	rangeDD:SetPoint("TOPLEFT", 4, -2)
	local charDD = Widgets:Dropdown(c, 200, MF.CharOptions, function()
		return c.char
	end, function(v)
		c.char = v
		MF:Refresh()
	end)
	charDD:SetPoint("LEFT", rangeDD, "RIGHT", 8, 0)

	c.view = "gold"
	local viewDD = Widgets:Dropdown(c, 120, { { "gold", L["Gold"] }, { "worth", L["Net worth"] } }, function()
		return c.view
	end, function(v)
		c.view = v
		MF:Refresh()
	end)
	viewDD:SetPoint("LEFT", charDD, "RIGHT", 8, 0)

	local export = Skin:Button(c, L["Export"], 70, 22)
	export:SetPoint("TOPRIGHT", -2, -2)
	export:SetScript("OnClick", function()
		local from, to = MF.Range(c.range)
		ns.Export:Open("ledger", from, to, c.char ~= "" and c.char or nil)
	end)
	local goals = Skin:Button(c, L["Goals"], 70, 22)
	goals:SetPoint("RIGHT", export, "LEFT", -6, 0)
	goals:SetScript("OnClick", function()
		ns.GoalsFrame:Toggle()
	end)

	c.summary = Skin:Text(c, "small")
	c.summary:SetPoint("LEFT", viewDD, "RIGHT", 12, 0)
	c.summary:SetPoint("RIGHT", goals, "LEFT", -8, 0)
	c.summary:SetWordWrap(true)

	local chartPanel = Skin:Panel(c)
	chartPanel:SetPoint("TOPLEFT", 0, -30)
	chartPanel:SetPoint("TOPRIGHT", 0, -30)
	chartPanel:SetHeight(200)
	c.chart = Widgets:Chart(chartPanel)
	c.chart:SetPoint("TOPLEFT", 4, -4)
	c.chart:SetPoint("BOTTOMRIGHT", -4, 4)

	local catPanel = Skin:Panel(c)
	catPanel:SetPoint("TOPLEFT", chartPanel, "BOTTOMLEFT", 0, -6)
	catPanel:SetPoint("BOTTOMLEFT", 0, 0)
	catPanel:SetWidth(300)
	c.cats = Widgets:Table(catPanel, {
		{ title = "Category", width = 160, text = function(r) return r.label end, sort = function(r) return r.label end },
		{ title = "Amount", width = 110, align = "RIGHT", text = function(r) return Money.Format(r.copper, { short = true }) end, sort = function(r) return r.copper end },
	})
	c.cats:SetPoint("TOPLEFT", 6, -6)
	c.cats:SetPoint("BOTTOMRIGHT", -6, 6)
	c.cats:SortBy(2, true)

	local recentPanel = Skin:Panel(c)
	recentPanel:SetPoint("TOPLEFT", catPanel, "TOPRIGHT", 6, 0)
	recentPanel:SetPoint("BOTTOMRIGHT", 0, 0)
	c.recent = Widgets:Table(recentPanel, {
		{ title = "When", width = 90, text = function(r) return date("%m-%d %H:%M", r.ts) end, sort = function(r) return r.ts end },
		{ title = "Category", width = 120, text = function(r) return Ledger.LABEL[r.cat] or r.cat end, sort = function(r) return r.cat end },
		{ title = "Item", width = 150, text = function(r) return r.itemID and ((r.qty and r.qty > 1 and (r.qty .. "x ") or "") .. MF.ItemName(r.itemID)) or "" end },
		{ title = "Amount", width = 100, align = "RIGHT", text = function(r) return Money.Format(r.copper, { short = true }) end, sort = function(r) return r.copper end },
	})
	c.recent:SetPoint("TOPLEFT", 6, -6)
	c.recent:SetPoint("BOTTOMRIGHT", -6, 6)
	c.recent:SortBy(1, true)
end

local function refresh(c)
	local from, to = MF.Range(c.range)
	local charKey = c.char ~= "" and c.char or nil
	local byCat, income, expense, recent = Ledger:Summary(from, to, charKey, 500)
	local worth = ns.Inventory:Worth(charKey)
	c.summary:SetText(string.format(L["Income %s   Spent %s   Net %s\nNet worth %s"],
		Money.Format(income, { short = true }), Money.Format(expense, { short = true }), Money.Format(income - expense, { short = true }),
		Money.Format(worth.total, { short = true })))

	local catRows = {}
	for cat, copper in pairs(byCat) do
		catRows[#catRows + 1] = { label = Ledger.LABEL[cat] or cat, copper = copper }
	end
	c.cats:SetData(catRows, "No transactions in this period.")
	c.recent:SetData(recent, "No transactions in this period.")

	if from == 0 then
		-- All time: start at the earliest balance point.
		local earliest = to
		for key, ch in pairs(ns.DB:AllChars()) do
			if not charKey or key == charKey then
				local series = ch[c.view == "worth" and "worth" or "gold"]
				local first = series and series[1]
				local ts = first and tonumber(first:match("^(%d+)"))
				if ts and ts < earliest then
					earliest = ts
				end
			end
		end
		from = earliest
	end
	local points = Ledger:Series(c.view == "worth" and "worth" or "gold", from, to, 80, charKey)
	local span = to - from
	c.chart:SetPoints(points, function(v)
		return Money.Format(v, { short = true })
	end, function(t)
		return date(span > 2 * 86400 and "%m-%d" or "%H:%M", t)
	end, c.view == "worth" and L["Net worth history builds up as you play. Open your bank and mailbox once on each character."]
		or L["Gold history builds up as you play."])
end

ns.MainFrame:RegisterTab("Gold", { build = build, refresh = refresh })
