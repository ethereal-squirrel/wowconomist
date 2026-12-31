-- Reusable widgets: virtualised sortable table, line chart, dropdown.
local _, ns = ...
local function MF_ItemName(itemID)
	return ns.MainFrame and ns.MainFrame.ItemName(itemID) or ("item:" .. itemID)
end
local Skin = ns.Skin

local Widgets = {}
ns.Widgets = Widgets

local FLAT = "Interface\\Buttons\\WHITE8x8"

-- ------------------------------------------------------------------ dropdown
-- options: { {value, text}, ... }; get() -> value; set(value)
function Widgets:Dropdown(parent, width, options, get, set)
	local b = Skin:Button(parent, "", width, 22)
	local function textFor(v)
		for _, o in ipairs(type(options) == "function" and options() or options) do
			if o[1] == v then
				return o[2]
			end
		end
		return tostring(v)
	end
	function b:Refresh()
		self:SetText(textFor(get()) .. "  |cff808080v|r")
	end
	b:SetScript("OnClick", function(btn)
		local opts = type(options) == "function" and options() or options
		if MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(btn, function(_, root)
				for _, o in ipairs(opts) do
					root:CreateRadio(o[2], function()
						return get() == o[1]
					end, function()
						set(o[1])
						btn:Refresh()
					end)
				end
			end)
		else
			-- Fallback: cycle through the options.
			local cur, nextIdx = get(), 1
			for i, o in ipairs(opts) do
				if o[1] == cur then
					nextIdx = i % #opts + 1
				end
			end
			set(opts[nextIdx][1])
			btn:Refresh()
		end
	end)
	b:Refresh()
	return b
end

-- ------------------------------------------------------------------ item input
-- An edit box that accepts Shift-clicked item links, an item name (if cached) or an item ID.
local itemBoxes = {}
local linkHooked = false

local function insertLink(link)
	if type(link) ~= "string" then
		return
	end
	for box in pairs(itemBoxes) do
		if box:HasFocus() then
			box:SetText(link)
			return true
		end
	end
end

function Widgets:ItemBox(parent, width)
	local e = Skin:EditBox(parent, width)
	itemBoxes[e] = true
	if not linkHooked then
		linkHooked = true
		if ChatEdit_InsertLink then
			hooksecurefunc("ChatEdit_InsertLink", insertLink)
		end
		if ChatFrameUtil and ChatFrameUtil.InsertLink then
			hooksecurefunc(ChatFrameUtil, "InsertLink", insertLink)
		end
	end
	function e:GetItemID()
		local text = self:GetText()
		local id = ns.Compat.ItemIDFrom(text)
		if not id and text ~= "" then
			id = C_Item.GetItemInfoInstant(text)
		end
		return id
	end
	return e
end

-- ------------------------------------------------------------------ table
-- columns: { { key, title, width, align = "LEFT"|"RIGHT", text = fn(row) -> string, sort = fn(row) -> value, icon = fn(row) -> texture } }
-- Rows may carry itemID (hover shows the item tooltip) and onClick.
-- Pure (unit-tested): a sort value from a cell's displayed text, for columns without their own sort.
-- Colour codes and link wrappers are removed. Right-aligned columns hold numbers or money and sort
-- numerically (text that is neither, like "skip", sorts last); others sort by lowercase text.
function Widgets.SortValue(text, numeric)
	if type(text) ~= "string" then
		return text
	end
	local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
		:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
	plain = plain:gsub("^%s+", ""):gsub("%s+$", "")
	if numeric then
		local t = plain:gsub("^~", "")
		local neg = t:sub(1, 1) == "-"
		if neg then
			t = t:sub(2)
		end
		local n = tonumber((t:gsub(",", ""))) or ns.Money.Parse(t) -- nil when neither: sorts last
		if n and neg then
			n = -n
		end
		return n
	end
	return (plain:gsub("^%[", ""):lower())
end

function Widgets:Table(parent, columns, rowHeight)
	rowHeight = rowHeight or 18
	-- Every column sorts: by its own sort function, or by its displayed text.
	for _, col in ipairs(columns) do
		if not col.sort and col.text then
			local text, numeric = col.text, col.align == "RIGHT"
			col.sort = function(row)
				return Widgets.SortValue(text(row), numeric)
			end
		end
	end
	local t = CreateFrame("Frame", nil, parent)
	t.columns, t.data, t.offset, t.rows = columns, {}, 0, {}
	t.sortKey, t.sortDesc = nil, true

	-- Header
	local x = 4
	for i, col in ipairs(columns) do
		local h = CreateFrame("Button", nil, t)
		h:SetPoint("TOPLEFT", x, 0)
		h:SetSize(col.width, rowHeight)
		local fs = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetAllPoints()
		fs:SetJustifyH(col.align or "LEFT")
		fs:SetText(col.title)
		h.fs = fs
		h:SetScript("OnClick", function()
			if col.sort then
				if t.sortKey == i then
					t.sortDesc = not t.sortDesc
				else
					t.sortKey, t.sortDesc = i, col.align == "RIGHT"
				end
				t:Sort()
				t:Refresh()
			end
		end)
		col.header = h
		x = x + col.width + 6
	end
	local line = t:CreateTexture(nil, "ARTWORK")
	line:SetTexture(FLAT)
	line:SetVertexColor(1, 1, 1, 0.15)
	line:SetPoint("TOPLEFT", 0, -rowHeight)
	line:SetPoint("TOPRIGHT", -14, -rowHeight)
	line:SetHeight(1)

	-- Scroll bar
	local bar = CreateFrame("Slider", nil, t)
	bar:SetPoint("TOPRIGHT", 0, -rowHeight - 2)
	bar:SetPoint("BOTTOMRIGHT", 0, 0)
	bar:SetWidth(10)
	bar:SetOrientation("VERTICAL")
	bar:SetMinMaxValues(0, 0)
	bar:SetValueStep(1)
	bar:SetObeyStepOnDrag(true)
	local track = bar:CreateTexture(nil, "BACKGROUND")
	track:SetTexture(FLAT)
	track:SetAllPoints()
	track:SetVertexColor(1, 1, 1, 0.05)
	local thumb = bar:CreateTexture(nil, "OVERLAY")
	thumb:SetTexture(FLAT)
	thumb:SetVertexColor(Skin.colors.accent[1], Skin.colors.accent[2], Skin.colors.accent[3], 0.6)
	thumb:SetSize(10, 30)
	bar:SetThumbTexture(thumb)
	bar:SetScript("OnValueChanged", function(_, v)
		v = math.floor(v + 0.5)
		if v ~= t.offset then
			t.offset = v
			t:Refresh()
		end
	end)
	t.bar = bar
	t:EnableMouseWheel(true)
	t:SetScript("OnMouseWheel", function(_, delta)
		bar:SetValue(t.offset - delta * 3)
	end)

	t.empty = t:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	t.empty:SetPoint("TOPLEFT", 16, -rowHeight * 3)
	t.empty:SetPoint("TOPRIGHT", -32, -rowHeight * 3) -- inside the table and clear of the scroll bar, so long text wraps
	t.empty:SetJustifyH("CENTER")
	t.empty:SetWordWrap(true)
	t.empty:SetText("")

	local function makeRow(i)
		local r = CreateFrame("Button", nil, t)
		r:SetHeight(rowHeight)
		r:SetPoint("TOPLEFT", 0, -rowHeight * i - 2)
		r:SetPoint("TOPRIGHT", -14, -rowHeight * i - 2)
		local bg = r:CreateTexture(nil, "BACKGROUND")
		bg:SetTexture(FLAT)
		bg:SetAllPoints()
		bg:SetVertexColor(unpack(Skin.colors.row))
		bg:SetShown(i % 2 == 0)
		local hl = r:CreateTexture(nil, "HIGHLIGHT")
		hl:SetTexture(FLAT)
		hl:SetAllPoints()
		hl:SetVertexColor(unpack(Skin.colors.hover))
		r.cells = {}
		local cx = 4
		for c, col in ipairs(columns) do
			local cellX = cx
			if col.icon then
				local ic = r:CreateTexture(nil, "ARTWORK")
				ic:SetSize(rowHeight - 2, rowHeight - 2)
				ic:SetPoint("LEFT", cx, 0)
				r["icon" .. c] = ic
				cellX = cx + rowHeight
			end
			local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", cellX, 0)
			fs:SetWidth(col.width - (cellX - cx))
			fs:SetJustifyH(col.align or "LEFT")
			fs:SetWordWrap(false)
			r.cells[c] = fs
			cx = cx + col.width + 6
		end
		r:SetScript("OnEnter", function(row)
			local d = row.data
			if d and d.explain and not IsShiftKeyDown() then
				-- Rows that explain themselves show that first; Shift shows the item tooltip.
				GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
				GameTooltip:AddLine(d.itemID and MF_ItemName(d.itemID) or "Wowconomist")
				for _, line in ipairs(d.explain()) do
					GameTooltip:AddLine(line, 1, 1, 1, true)
				end
				GameTooltip:AddLine(d.explainHint or "Click to tick or untick. Hold Shift for the item tooltip.", 0.6, 0.6, 0.6, true)
				GameTooltip:Show()
			elseif row.data and row.data.itemID and row.data.itemID > 0 then
				GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
				GameTooltip:SetItemByID(row.data.itemID)
				GameTooltip:Show()
			elseif row.data and row.data.tooltip then
				GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
				GameTooltip:AddLine(row.data.tooltip, 1, 1, 1, true)
				GameTooltip:Show()
			end
		end)
		r:SetScript("OnLeave", GameTooltip_Hide)
		r:SetScript("OnClick", function(row)
			if row.data and row.data.onClick then
				row.data.onClick(row.data)
			end
		end)
		return r
	end

	function t:Layout()
		local visible = math.max(1, math.floor((self:GetHeight() - rowHeight - 2) / rowHeight))
		for i = #self.rows + 1, visible do
			self.rows[i] = makeRow(i)
		end
		for i, r in ipairs(self.rows) do
			r:SetShown(i <= visible)
		end
		self.visible = visible
		self:Refresh()
	end

	function t:Sort()
		local col = self.sortKey and self.columns[self.sortKey]
		if not col or not col.sort then
			return
		end
		local desc, key = self.sortDesc, col.sort
		-- Work out each row's value once (text-derived sorts format cells), then sort.
		local cache = {}
		for _, row in ipairs(self.data) do
			local v = key(row)
			cache[row] = (v == nil) and false or v
		end
		table.sort(self.data, function(a, b)
			local va, vb = cache[a], cache[b]
			if va == false then va = nil end
			if vb == false then vb = nil end
			if va ~= nil and vb ~= nil and type(va) ~= type(vb) then
				va, vb = tostring(va), tostring(vb) -- never compare a number with a string
			end
			if va == vb then
				return false
			end
			if va == nil then
				return false
			elseif vb == nil then
				return true
			end
			if desc then
				return va > vb
			end
			return va < vb
		end)
	end

	function t:SetData(rows, emptyText)
		self.data = rows or {}
		self.empty:SetText(#self.data == 0 and (emptyText or "Nothing to show yet.") or "")
		self:Sort()
		local maxOffset = math.max(0, #self.data - (self.visible or 1))
		self.bar:SetMinMaxValues(0, maxOffset)
		if self.offset > maxOffset then
			self.offset = maxOffset
		end
		self.bar:SetValue(self.offset)
		self:Refresh()
	end

	function t:SortBy(index, desc)
		self.sortKey, self.sortDesc = index, desc
	end

	function t:Refresh()
		for i = 1, (self.visible or 0) do
			local r = self.rows[i]
			local d = self.data[i + self.offset]
			r.data = d
			for c, col in ipairs(self.columns) do
				r.cells[c]:SetText(d and col.text(d) or "")
				if col.icon then
					r["icon" .. c]:SetTexture(d and col.icon(d) or nil)
				end
			end
			r:SetShown(d ~= nil)
		end
		for i, col in ipairs(self.columns) do
			local arrow = (self.sortKey == i) and (self.sortDesc and " v" or " ^") or ""
			col.header.fs:SetText(col.title .. arrow)
		end
	end

	t:SetScript("OnSizeChanged", function(self)
		self:Layout()
	end)
	return t
end

-- ------------------------------------------------------------------ chart
-- Simple line chart: points = { {x, y}, ... } with x ascending.
function Widgets:Chart(parent)
	local c = CreateFrame("Frame", nil, parent)
	c.lines, c.grid = {}, {}
	c.yLabels, c.xLabels = {}, {}
	local plot = CreateFrame("Frame", nil, c)
	plot:SetPoint("TOPLEFT", 60, -6)
	plot:SetPoint("BOTTOMRIGHT", -8, 18)
	c.plot = plot
	c.empty = c:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	c.empty:SetPoint("LEFT", 16, 0)
	c.empty:SetPoint("RIGHT", -16, 0)
	c.empty:SetJustifyH("CENTER")
	c.empty:SetWordWrap(true)

	for i = 1, 4 do
		local g = plot:CreateTexture(nil, "BACKGROUND")
		g:SetTexture(FLAT)
		g:SetVertexColor(1, 1, 1, 0.06)
		g:SetHeight(1)
		c.grid[i] = g
		local yl = c:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		yl:SetJustifyH("RIGHT")
		yl:SetWidth(56)
		c.yLabels[i] = yl
	end
	for i = 1, 3 do
		c.xLabels[i] = c:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	end

	local function line(i)
		local l = c.lines[i]
		if not l then
			l = plot:CreateLine(nil, "ARTWORK")
			l:SetThickness(2)
			l:SetColorTexture(Skin.colors.accent[1], Skin.colors.accent[2], Skin.colors.accent[3], 1)
			c.lines[i] = l
		end
		l:Show()
		return l
	end

	-- fmtY(value) -> string, fmtX(x) -> string
	function c:SetPoints(points, fmtY, fmtX, emptyText)
		for _, l in ipairs(self.lines) do
			l:Hide()
		end
		local n = #points
		self.empty:SetText(n < 2 and (emptyText or "Not enough data yet.") or "")
		for i = 1, 4 do
			self.yLabels[i]:SetShown(n >= 2)
			self.grid[i]:SetShown(n >= 2)
		end
		for i = 1, 3 do
			self.xLabels[i]:SetShown(n >= 2)
		end
		if n < 2 then
			return
		end
		local w, h = plot:GetWidth(), plot:GetHeight()
		local minX, maxX = points[1][1], points[n][1]
		local minY, maxY = math.huge, -math.huge
		for _, p in ipairs(points) do
			minY = math.min(minY, p[2])
			maxY = math.max(maxY, p[2])
		end
		if maxY == minY then
			maxY, minY = maxY + 1, math.max(0, minY - 1)
		end
		local pad = (maxY - minY) * 0.08
		minY, maxY = math.max(0, minY - pad), maxY + pad
		local function px(x)
			return (x - minX) / math.max(maxX - minX, 1) * w
		end
		local function py(y)
			return (y - minY) / (maxY - minY) * h
		end
		for i = 2, n do
			local l = line(i - 1)
			l:SetStartPoint("BOTTOMLEFT", plot, px(points[i - 1][1]), py(points[i - 1][2]))
			l:SetEndPoint("BOTTOMLEFT", plot, px(points[i][1]), py(points[i][2]))
		end
		for i = 1, 4 do
			local frac = (i - 1) / 3
			local y = h * frac
			self.grid[i]:ClearAllPoints()
			self.grid[i]:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, y)
			self.grid[i]:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, y)
			self.yLabels[i]:ClearAllPoints()
			self.yLabels[i]:SetPoint("RIGHT", plot, "BOTTOMLEFT", -4, y)
			self.yLabels[i]:SetText(fmtY(minY + (maxY - minY) * frac))
		end
		for i = 1, 3 do
			local frac = (i - 1) / 2
			self.xLabels[i]:ClearAllPoints()
			self.xLabels[i]:SetPoint("TOP", plot, "BOTTOMLEFT", w * frac, -2)
			self.xLabels[i]:SetText(fmtX(minX + (maxX - minX) * frac))
		end
	end
	return c
end

-- ------------------------------------------------------------------ sparkline
-- A small line with no axes: points = { {x, y}, ... }, x ascending. Redraws when resized, so it can
-- sit inside a tooltip whose width is only known after layout.
function Widgets:Sparkline(parent)
	local f = CreateFrame("Frame", nil, parent)
	f.lines = {}
	local function draw(self)
		for _, l in ipairs(self.lines) do
			l:Hide()
		end
		local pts = self.points
		local w, h = self:GetWidth(), self:GetHeight()
		-- In combat a tooltip's size can be secret: skip drawing rather than compare it.
		if not pts or #pts < 2 or ns.Compat.IsSecret(w) or ns.Compat.IsSecret(h) or w <= 0 or h <= 0 then
			return
		end
		local minX, maxX = pts[1][1], pts[#pts][1]
		local minY, maxY = math.huge, -math.huge
		for _, p in ipairs(pts) do
			minY, maxY = math.min(minY, p[2]), math.max(maxY, p[2])
		end
		if maxY == minY then
			minY, maxY = minY - 1, maxY + 1
		end
		for i = 2, #pts do
			local l = self.lines[i - 1]
			if not l then
				l = self:CreateLine(nil, "OVERLAY")
				l:SetThickness(1.5)
				self.lines[i - 1] = l
			end
			local up = pts[#pts][2] >= pts[1][2]
			l:SetColorTexture(up and 0.3 or 1, up and 0.9 or 0.45, up and 0.4 or 0.35, 1)
			local function xy(p)
				return (p[1] - minX) / math.max(maxX - minX, 1) * w, (p[2] - minY) / (maxY - minY) * h
			end
			local x1, y1 = xy(pts[i - 1])
			local x2, y2 = xy(pts[i])
			l:SetStartPoint("BOTTOMLEFT", self, x1, y1)
			l:SetEndPoint("BOTTOMLEFT", self, x2, y2)
			l:Show()
		end
	end
	function f:SetValues(points)
		self.points = points
		draw(self)
	end
	f:SetScript("OnSizeChanged", draw)
	return f
end
