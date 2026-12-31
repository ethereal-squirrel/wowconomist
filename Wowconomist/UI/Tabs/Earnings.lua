-- Earnings tab: totals for a timeframe or a saved session, by source and by item; session list.
local _, ns = ...
local Skin, Widgets, Money, MF, Earnings, Sessions = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.Earnings, ns.Sessions

local function build(c)
	c.range, c.char, c.session = "today", "", nil
	local rangeDD = Widgets:Dropdown(c, 140, MF.TIMEFRAMES, function()
		return c.session and "" or c.range
	end, function(v)
		c.range, c.session = v, nil
		MF:Refresh()
	end)
	rangeDD:SetPoint("TOPLEFT", 4, -2)
	c.rangeDD = rangeDD
	local charDD = Widgets:Dropdown(c, 200, MF.CharOptions, function()
		return c.char
	end, function(v)
		c.char = v
		MF:Refresh()
	end)
	charDD:SetPoint("LEFT", rangeDD, "RIGHT", 8, 0)
	c.charDD = charDD

	c.startBtn = Skin:Button(c, "Start session", 110, 22)
	c.startBtn:SetPoint("TOPRIGHT", -2, -2)
	c.startBtn:SetScript("OnClick", function()
		if Sessions:Active() then
			Sessions:Stop()
		else
			Sessions:Start()
			ns.HUD:Show()
		end
	end)
	c.pauseBtn = Skin:Button(c, "Pause", 70, 22)
	c.pauseBtn:SetPoint("RIGHT", c.startBtn, "LEFT", -6, 0)
	c.pauseBtn:SetScript("OnClick", function()
		Sessions:TogglePause()
	end)
	local export = Skin:Button(c, ns.L["Export"], 70, 22)
	export:SetPoint("RIGHT", c.pauseBtn, "LEFT", -6, 0)
	export:SetScript("OnClick", function()
		-- A saved session exports the session list; a timeframe exports the items earned in it.
		if c.session then
			ns.Export:Open("sessions")
		else
			local from, to = MF.Range(c.range)
			ns.Export:Open("earnings", from, to, c.char ~= "" and c.char or nil)
		end
	end)

	c.header = Skin:Text(c, "title")
	c.header:SetPoint("TOPLEFT", 6, -34)
	c.sub = Skin:Text(c, "small")
	c.sub:SetPoint("TOPLEFT", c.header, "BOTTOMLEFT", 0, -4)

	local srcPanel = Skin:Panel(c)
	srcPanel:SetPoint("TOPLEFT", 0, -78)
	srcPanel:SetSize(300, 170)
	c.sources = Widgets:Table(srcPanel, {
		{ title = "Source", width = 140, text = function(r) return r.label end, sort = function(r) return r.label end },
		{ title = "Value", width = 90, align = "RIGHT", text = function(r) return Money.Format(r.value, { short = true }) end, sort = function(r) return r.value end },
		{ title = "%", width = 36, align = "RIGHT", text = function(r) return r.pct end, sort = function(r) return r.value end },
	})
	c.sources:SetPoint("TOPLEFT", 6, -6)
	c.sources:SetPoint("BOTTOMRIGHT", -6, 6)
	c.sources:SortBy(2, true)

	local sessPanel = Skin:Panel(c)
	sessPanel:SetPoint("TOPLEFT", srcPanel, "BOTTOMLEFT", 0, -6)
	sessPanel:SetPoint("BOTTOMLEFT", 0, 0)
	sessPanel:SetWidth(300)
	c.sessions = Widgets:Table(sessPanel, {
		{ title = "Session", width = 120, text = function(r) return r.name end, sort = function(r) return r.start end },
		{ title = "Time", width = 54, align = "RIGHT", text = function(r) return Sessions.Duration(r.elapsed) end, sort = function(r) return r.elapsed end },
		{ title = "Per hour", width = 84, align = "RIGHT", text = function(r) return Money.Format(r.perHour, { short = true }) end, sort = function(r) return r.perHour end },
	})
	c.sessions:SetPoint("TOPLEFT", 6, -6)
	c.sessions:SetPoint("BOTTOMRIGHT", -6, 6)
	c.sessions:SortBy(1, true)

	local itemPanel = Skin:Panel(c)
	itemPanel:SetPoint("TOPLEFT", srcPanel, "TOPRIGHT", 6, 0)
	itemPanel:SetPoint("BOTTOMRIGHT", 0, 0)
	c.items = Widgets:Table(itemPanel, {
		{ title = "Item", width = 260, icon = function(r) return r.itemID > 0 and MF.ItemIcon(r.itemID) or "Interface\\Icons\\INV_Misc_Coin_01" end,
			text = function(r) return r.itemID > 0 and MF.ItemName(r.itemID) or "Gold" end, sort = function(r) return r.plain end },
		{ title = "Qty", width = 60, align = "RIGHT", text = function(r) return r.itemID > 0 and tostring(r.qty) or "" end, sort = function(r) return r.qty end },
		{ title = "Value", width = 110, align = "RIGHT", text = function(r) return Money.Format(r.value, { short = true }) end, sort = function(r) return r.value end },
	})
	c.items:SetPoint("TOPLEFT", 6, -6)
	c.items:SetPoint("BOTTOMRIGHT", -6, 6)
	c.items:SortBy(3, true)
end

local function sourceRows(sources, total)
	local rows = {}
	for src, value in pairs(sources) do
		rows[#rows + 1] = {
			label = Earnings.LABEL[src] or src, value = value,
			pct = total > 0 and string.format("%d%%", value / total * 100 + 0.5) or "",
		}
	end
	return rows
end

local function refresh(c)
	local active = Sessions:Active()
	c.startBtn:SetText(active and "Stop session" or "Start session")
	c.pauseBtn:SetShown(active ~= nil)
	c.pauseBtn:SetText(active and active.pausedAt and "Resume" or "Pause")
	c.rangeDD:Refresh()

	-- Session list (active first).
	local list = {}
	local function addSession(s, isActive)
		local t = Sessions:Totals(s)
		list[#list + 1] = {
			name = (isActive and "|cff33ff99* |r" or "") .. s.name, start = s.start, elapsed = t.elapsed, perHour = t.perHour,
			tooltip = string.format("%s\n%s, %s\nTotal %s", s.name, date("%Y-%m-%d %H:%M", s.start), s.char or "", Money.Plain(t.total)),
			onClick = function()
				c.session = s
				refresh(c)
			end,
		}
	end
	if active then
		addSession(active, true)
	end
	for _, s in ipairs(ns.DB.global.sessions) do
		if c.char == "" or s.char == c.char then
			addSession(s)
		end
	end
	c.sessions:SetData(list, "No sessions yet. Press Start session before you farm.")

	local itemRows = {}
	if c.session then
		local s = c.session
		local t = Sessions:Totals(s)
		c.header:SetText(Money.Format(t.total) .. "  |cff808080" .. s.name .. "|r")
		c.sub:SetText(string.format("%s  |  %s per hour  |  started %s",
			Sessions.Duration(t.elapsed), Money.Format(t.perHour, { short = true }), date("%Y-%m-%d %H:%M", s.start)))
		for _, top in ipairs(t.top) do
			itemRows[#itemRows + 1] = { itemID = top[1], qty = top[2], value = top[3], plain = C_Item.GetItemNameByID(top[1]) or "" }
		end
		if s.gold > 0 then
			itemRows[#itemRows + 1] = { itemID = 0, qty = s.gold, value = s.gold, plain = "" }
		end
		local srcTotal = 0
		for _, v in pairs(s.sources) do
			srcTotal = srcTotal + v
		end
		c.sources:SetData(sourceRows(s.sources, srcTotal))
	else
		local from, to = MF.Range(c.range)
		local sum = Earnings:Summary(from, to, c.char ~= "" and c.char or nil)
		c.header:SetText(Money.Format(sum.total))
		local mode = ns.DB.profile.earnings.valueMode == "atLoot" and "valued at loot time" or "valued at today's prices"
		c.sub:SetText(string.format("Looted gold %s  |  %s%s", Money.Format(sum.gold, { short = true }), mode,
			sum.unpriced > 0 and ("  |  |cffffcc00" .. sum.unpriced .. (sum.unpriced == 1 and " item" or " items") .. " without a price (hidden)|r") or ""))
		for itemID, it in pairs(sum.items) do
			if it.value > 0 then -- 0c items (not priced yet) are hidden
				itemRows[#itemRows + 1] = { itemID = itemID, qty = it.qty, value = it.value, plain = C_Item.GetItemNameByID(itemID) or "" }
			end
		end
		if sum.gold > 0 then
			itemRows[#itemRows + 1] = { itemID = 0, qty = sum.gold, value = sum.gold, plain = "" }
		end
		c.sources:SetData(sourceRows(sum.sources, sum.total), "Nothing looted in this period.")
	end
	c.items:SetData(itemRows, "Nothing looted yet.")
end

ns.MainFrame:RegisterTab("Earnings", { build = build, refresh = refresh })
