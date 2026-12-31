-- Export: prices, the gold ledger, earnings, sessions and inventory as CSV or plain text, shown in a
-- window to copy from (addons cannot write files). Money is exported in copper in CSV, so
-- spreadsheets can add it up, and as "12g 34s 56c" in text.
local _, ns = ...
local Compat = ns.Compat

local Export = {}
ns.Export = Export

-- ------------------------------------------------------------------ pure formatting (unit-tested)
local function csvField(v)
	v = v == nil and "" or tostring(v)
	if v:find('[,"\n]') then
		v = '"' .. v:gsub('"', '""') .. '"'
	end
	return v
end

-- headers = { "Item", ... }; rows = { { ... }, ... } of plain values.
function Export.CSV(headers, rows)
	local out = {}
	local line = {}
	for i, h in ipairs(headers) do
		line[i] = csvField(h)
	end
	out[1] = table.concat(line, ",")
	for _, r in ipairs(rows) do
		line = {}
		for i = 1, #headers do
			line[i] = csvField(r[i])
		end
		out[#out + 1] = table.concat(line, ",")
	end
	return table.concat(out, "\n")
end

-- Columns padded to the widest value; numbers (and money) right-aligned.
function Export.Text(headers, rows, rightAlign)
	local widths = {}
	for i, h in ipairs(headers) do
		widths[i] = #h
	end
	local cells = {}
	for r, row in ipairs(rows) do
		cells[r] = {}
		for i = 1, #headers do
			local v = row[i] == nil and "" or tostring(row[i])
			cells[r][i] = v
			widths[i] = math.max(widths[i], #v)
		end
	end
	local function fmt(values)
		local parts = {}
		for i = 1, #headers do
			local v = values[i]
			local pad = string.rep(" ", widths[i] - #v)
			parts[i] = (rightAlign and rightAlign[i]) and (pad .. v) or (v .. pad)
		end
		return (table.concat(parts, "  "):gsub("%s+$", ""))
	end
	local out = { fmt(headers) }
	local rule = {}
	for i = 1, #headers do
		rule[i] = string.rep("-", widths[i])
	end
	out[2] = fmt(rule)
	for _, row in ipairs(cells) do
		out[#out + 1] = fmt(row)
	end
	return table.concat(out, "\n")
end

-- ------------------------------------------------------------------ data sets
-- Each returns headers, rows (money in copper), and which columns hold money.
-- Names the game has not loaded yet are asked for; the window fills them in as they arrive.
local missingNames = 0
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if name then
		return name
	end
	missingNames = missingNames + 1
	if ns.MainFrame and ns.MainFrame.ItemName then
		ns.MainFrame.ItemName(id)
	elseif C_Item.RequestLoadItemDataByID then
		C_Item.RequestLoadItemDataByID(id)
	end
	return "item " .. id
end

local SETS = {}

SETS.prices = {
	label = "Prices",
	build = function()
		local headers = { "ItemID", "Item", "Market", "Lowest", "Listed", "LastSeen", "Vendor", "Value" }
		local rows = {}
		for id in ns.PriceDB:Each() do
			local p = ns.PriceDB:Get(id)
			if p then
				local value, _, _, vendor = ns.Value:Get(id)
				rows[#rows + 1] = { id, itemName(id), p.market, p.min, p.qty, date("%Y-%m-%d %H:%M", p.seen), vendor, value }
			end
		end
		table.sort(rows, function(a, b)
			return a[1] < b[1]
		end)
		return headers, rows, { [3] = true, [4] = true, [7] = true, [8] = true }
	end,
}

SETS.ledger = {
	label = "Gold ledger",
	build = function(from, to, charKey)
		local headers = { "When", "Character", "Category", "ItemID", "Item", "Qty", "Amount" }
		local _, _, _, recent = ns.Ledger:Summary(from, to, charKey)
		local rows = {}
		for _, r in ipairs(recent) do
			rows[#rows + 1] = { date("%Y-%m-%d %H:%M", r.ts), r.char, ns.Ledger.LABEL[r.cat] or r.cat, r.itemID,
				r.itemID and itemName(r.itemID) or nil, r.qty, r.copper }
		end
		return headers, rows, { [7] = true }
	end,
}

SETS.earnings = {
	label = "Earnings",
	build = function(from, to, charKey)
		local headers = { "ItemID", "Item", "Qty", "Value" }
		local s = ns.Earnings:Summary(from, to, charKey)
		local rows = {}
		if s.gold > 0 then
			rows[1] = { 0, "Gold", nil, s.gold }
		end
		for id, it in pairs(s.items) do
			rows[#rows + 1] = { id, itemName(id), it.qty, math.floor(it.value + 0.5) }
		end
		table.sort(rows, function(a, b)
			return (a[4] or 0) > (b[4] or 0)
		end)
		return headers, rows, { [4] = true }
	end,
}

SETS.sessions = {
	label = "Sessions",
	build = function()
		local headers = { "Name", "Character", "Zone", "Started", "Minutes", "Gold", "Total", "PerHour" }
		local rows = {}
		for _, s in ipairs(ns.DB.global.sessions or {}) do
			local t = ns.Sessions:Totals(s)
			rows[#rows + 1] = { s.name, s.char, s.zone, date("%Y-%m-%d %H:%M", s.start), math.floor(t.elapsed / 60),
				t.gold or 0, math.floor(t.total + 0.5), t.perHour }
		end
		return headers, rows, { [6] = true, [7] = true, [8] = true }
	end,
}

SETS.inventory = {
	label = "Inventory",
	build = function(_, _, charKey)
		local headers = { "Character", "ItemID", "Item", "Bags", "Bank", "Mail", "Auctions", "Total", "Value" }
		local rows = {}
		local fn = ns.Inventory.ValueFn()
		for key, c in pairs(ns.DB:AllChars()) do
			if c.inv and (not charKey or key == charKey) then
				local ids = {}
				local maps = {
					bags = ns.Inventory.Unpack(c.inv.bags), bank = ns.Inventory.Unpack(c.inv.bank),
					mail = ns.Inventory.Unpack(c.inv.mail), auctions = ns.Inventory.UnpackAuctions(c.inv.auctions),
				}
				for _, m in pairs(maps) do
					for id in pairs(m) do
						ids[id] = true
					end
				end
				for id in pairs(ids) do
					local a = maps.auctions[id]
					local bags, bank, mail, ah = maps.bags[id] or 0, maps.bank[id] or 0, maps.mail[id] or 0, a and a[1] or 0
					local total = bags + bank + mail + ah
					local unit = fn(id)
					rows[#rows + 1] = { key, id, itemName(id), bags, bank, mail, ah, total, unit and unit * total or nil }
				end
			end
		end
		table.sort(rows, function(a, b)
			if a[1] ~= b[1] then
				return a[1] < b[1]
			end
			return (a[9] or 0) > (b[9] or 0)
		end)
		return headers, rows, { [9] = true }
	end,
}

Export.SETS = SETS
Export.ORDER = { "prices", "ledger", "earnings", "sessions", "inventory" }

-- Text for a data set. format = "csv" | "text".
function Export:Build(set, format, from, to, charKey)
	local def = SETS[set]
	if not def then
		return ""
	end
	missingNames = 0
	local headers, rows, money = def.build(from or 0, to or time(), charKey)
	Export.missingNames = missingNames
	if format == "text" then
		local right = {}
		for r = 1, #rows do
			for i in pairs(money) do
				if rows[r][i] then
					rows[r][i] = ns.Money.Plain(rows[r][i])
				end
			end
		end
		for i = 1, #headers do
			right[i] = money[i] or (rows[1] and type(rows[1][i]) == "number") or false
		end
		return Export.Text(headers, rows, right), #rows
	end
	return Export.CSV(headers, rows), #rows
end

-- ------------------------------------------------------------------ window
function Export:Open(set, from, to, charKey)
	local L = ns.L
	if not self.frame then
		local Skin, Widgets = ns.Skin, ns.Widgets
		local f = Skin:Window("WowconomistExport", 640, 460, L["Export"])
		f:SetFrameStrata("DIALOG")
		f.set, f.format = "prices", "csv"
		local setDD = Widgets:Dropdown(f, 150, function()
			local opts = {}
			for _, k in ipairs(Export.ORDER) do
				opts[#opts + 1] = { k, L[SETS[k].label] }
			end
			return opts
		end, function()
			return f.set
		end, function(v)
			f.set = v
			self:Fill()
		end)
		setDD:SetPoint("TOPLEFT", 18, -44)
		local fmtDD = Widgets:Dropdown(f, 110, { { "csv", "CSV" }, { "text", L["Text"] } }, function()
			return f.format
		end, function(v)
			f.format = v
			self:Fill()
		end)
		fmtDD:SetPoint("LEFT", setDD, "RIGHT", 8, 0)
		f.info = Skin:Text(f, "dim")
		f.info:SetPoint("LEFT", fmtDD, "RIGHT", 12, 0)
		f.info:SetPoint("RIGHT", f, "RIGHT", -20, 0)

		local panel = Skin:Panel(f)
		panel:SetPoint("TOPLEFT", 16, -72)
		panel:SetPoint("BOTTOMRIGHT", -16, 16)
		local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 8, -8)
		scroll:SetPoint("BOTTOMRIGHT", -28, 8)
		local edit = CreateFrame("EditBox", nil, scroll)
		edit:SetMultiLine(true)
		edit:SetAutoFocus(false)
		edit:SetFontObject(ChatFontNormal)
		edit:SetWidth(560)
		edit:SetScript("OnEscapePressed", function()
			f:Hide()
		end)
		-- Read-only: typing puts the export back.
		edit:SetScript("OnTextChanged", function(e, user)
			if user and f.text then
				e:SetText(f.text)
				e:HighlightText()
			end
		end)
		scroll:SetScrollChild(edit)
		f.edit = edit
		f.setDD, f.fmtDD = setDD, fmtDD
		self.frame = f
		-- Refill once missing item names arrive, while some are still missing.
		ns.WC:RegisterMessage("WC_ITEM_NAMES", function()
			if f:IsShown() and (Export.missingNames or 0) > 0 then
				Compat.SafeCall("export", self.Fill, self)
			end
		end)
	end
	local f = self.frame
	f.set = set or f.set
	f.from, f.to, f.charKey = from, to, charKey
	f.setDD:Refresh()
	f:Show()
	self:Fill()
end

-- Exports bigger than this are cut short: an edit box with megabytes of text freezes the client.
Export.MAX_CHARS = 400000

function Export:Fill()
	local f = self.frame
	local text, n = self:Build(f.set, f.format, f.from, f.to, f.charKey)
	local cut = #text > Export.MAX_CHARS
	if cut then
		text = text:sub(1, Export.MAX_CHARS):gsub("\n[^\n]*$", "")
	end
	f.text = text
	f.edit:SetText(text)
	f.edit:HighlightText()
	f.edit:SetFocus()
	local where = (f.charKey and (f.charKey .. ", ") or "")
	local loading = (Export.missingNames or 0) > 0
		and string.format(ns.L[" Loading %d item names..."], Export.missingNames) or ""
	f.info:SetText(string.format(ns.L["%s%d rows. Press Ctrl+C to copy.%s"], where, n or 0,
		cut and ns.L[" Too long: cut short, use search or a shorter period."] or loading))
end

-- /wc export [set]
function Export:Slash(rest)
	local set = (rest or ""):lower()
	if set ~= "" and not SETS[set] then
		ns.WC:Print(ns.L["usage: /wc export prices|ledger|earnings|sessions|inventory"])
		return
	end
	Compat.SafeCall("export", self.Open, self, set ~= "" and set or nil)
end
