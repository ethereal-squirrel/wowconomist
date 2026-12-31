-- Inventory tab: everything your characters own (bags, bank, mail, auctions), searchable, with
-- net worth per character or for the whole account.
local _, ns = ...
local Skin, Widgets, Money, MF, L = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.L
local Inventory = ns.Inventory

local function build(c)
	c.char, c.filter = "", ""
	local search = Skin:EditBox(c, 180)
	search:SetPoint("TOPLEFT", 6, -2)
	local hint = Skin:Text(c, "dim")
	hint:SetPoint("LEFT", search, "RIGHT", 8, 0)
	hint:SetText(L["Search"])
	search:SetScript("OnTextChanged", function(e)
		hint:SetShown(e:GetText() == "")
		c.filter = e:GetText():lower()
		if c.timer then
			c.timer:Cancel()
		end
		c.timer = C_Timer.NewTimer(0.3, function()
			MF:Refresh()
		end)
	end)
	local charDD = Widgets:Dropdown(c, 200, MF.CharOptions, function()
		return c.char
	end, function(v)
		c.char = v
		MF:Refresh()
	end)
	charDD:SetPoint("LEFT", search, "RIGHT", 70, 0)

	local export = Skin:Button(c, L["Export"], 80, 22)
	export:SetPoint("TOPRIGHT", -2, -2)
	export:SetScript("OnClick", function()
		ns.Export:Open("inventory", nil, nil, c.char ~= "" and c.char or nil)
	end)

	c.worth = Skin:Text(c, "normal")
	c.worth:SetPoint("TOPLEFT", 6, -30)
	c.worth:SetPoint("RIGHT", -6, 0)
	c.seen = Skin:Text(c, "dim")
	c.seen:SetPoint("TOPLEFT", c.worth, "BOTTOMLEFT", 0, -4)
	c.seen:SetPoint("RIGHT", -6, 0)

	local panel = Skin:Panel(c)
	panel:SetPoint("TOPLEFT", 0, -66)
	panel:SetPoint("BOTTOMRIGHT", 0, 0)
	c.table = Widgets:Table(panel, {
		{ title = L["Item"], width = 230, icon = function(r) return MF.ItemIcon(r.itemID) end,
			text = function(r) return MF.ItemName(r.itemID) end, sort = function(r) return r.plain end },
		{ title = L["Who"], width = 130, text = function(r) return r.who end },
		{ title = L["Bags"], width = 50, align = "RIGHT", text = function(r) return r.bags > 0 and tostring(r.bags) or "" end, sort = function(r) return r.bags end },
		{ title = L["Bank"], width = 50, align = "RIGHT", text = function(r) return r.bank > 0 and tostring(r.bank) or "" end, sort = function(r) return r.bank end },
		{ title = L["Mail"], width = 50, align = "RIGHT", text = function(r) return r.mail > 0 and tostring(r.mail) or "" end, sort = function(r) return r.mail end },
		{ title = L["AH"], width = 50, align = "RIGHT", text = function(r) return r.auctions > 0 and tostring(r.auctions) or "" end, sort = function(r) return r.auctions end },
		{ title = L["Total"], width = 55, align = "RIGHT", text = function(r) return tostring(r.total) end, sort = function(r) return r.total end },
		{ title = L["Value"], width = 100, align = "RIGHT", text = function(r) return r.value and Money.Format(r.value, { short = true }) or "|cff808080?|r" end, sort = function(r) return r.value or 0 end },
	})
	c.table:SetPoint("TOPLEFT", 6, -6)
	c.table:SetPoint("BOTTOMRIGHT", -6, 6)
	c.table:SortBy(8, true)
end

local function ago(ts)
	return ts and (ns.Value.Age(time() - ts) .. " " .. L["ago"]) or L["never"]
end

local function refresh(c)
	local charKey = c.char ~= "" and c.char or nil
	local w = Inventory:Worth(charKey)
	c.worth:SetText(string.format(L["Net worth %s  =  gold %s  +  items %s  +  auctions %s (after cut)"],
		Money.Format(w.total, { short = true }), Money.Format(w.gold, { short = true }),
		Money.Format(w.items, { short = true }), Money.Format(w.auctions, { short = true })))

	local chars = ns.DB:AllChars()
	if charKey then
		local ts = (chars[charKey] and chars[charKey].inv and chars[charKey].inv.ts) or {}
		c.seen:SetText(string.format(L["Last seen: bags %s, bank %s, mail %s, auctions %s.%s"],
			ago(ts.bags), ago(ts.bank), ago(ts.mail), ago(ts.auctions),
			w.unpriced > 0 and string.format(L[" %d items have no price."], w.unpriced) or ""))
	else
		c.seen:SetText(L["Banks, mail and auctions update when each character visits them."]
			.. (w.unpriced > 0 and string.format(L[" %d items have no price."], w.unpriced) or ""))
	end

	-- One row per item (all characters) or per item for the chosen character.
	local rows, byItem = {}, {}
	local fn = Inventory.ValueFn()
	for key, ch in pairs(chars) do
		if ch.inv and (not charKey or key == charKey) then
			local maps = {
				bags = Inventory.Unpack(ch.inv.bags), bank = Inventory.Unpack(ch.inv.bank),
				mail = Inventory.Unpack(ch.inv.mail),
			}
			local auctions = Inventory.UnpackAuctions(ch.inv.auctions)
			local function row(id)
				local r = byItem[id]
				if not r then
					r = { itemID = id, bags = 0, bank = 0, mail = 0, auctions = 0, total = 0, chars = {} }
					byItem[id] = r
				end
				r.chars[key] = true
				return r
			end
			for loc, m in pairs(maps) do
				for id, n in pairs(m) do
					local r = row(id)
					r[loc] = r[loc] + n
					r.total = r.total + n
				end
			end
			for id, a in pairs(auctions) do
				local r = row(id)
				r.auctions = r.auctions + a[1]
				r.total = r.total + a[1]
			end
		end
	end
	local filter = c.filter or ""
	for id, r in pairs(byItem) do
		local plain = C_Item.GetItemNameByID(id)
		if filter == "" or (plain and plain:lower():find(filter, 1, true)) then
			r.plain = plain or ""
			local names = {}
			for key in pairs(r.chars) do
				names[#names + 1] = key
			end
			table.sort(names)
			r.who = #names == 1 and names[1] or string.format(L["%d characters"], #names)
			if #names > 1 then
				r.tooltip = table.concat(names, ", ")
			end
			local unit = fn(id)
			r.value = unit and unit * r.total or nil
			rows[#rows + 1] = r
		end
	end
	c.table:SetData(rows, next(byItem) and L["No matches."] or L["Nothing recorded yet. Open your bags, bank and mailbox once on each character."])
end

ns.MainFrame:RegisterTab("Inventory", { build = build, refresh = refresh })
