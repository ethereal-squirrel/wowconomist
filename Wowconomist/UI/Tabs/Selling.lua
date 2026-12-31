-- Selling tab: pricing rules, which ticked item uses which rule, and the vendor list.
local _, ns = ...
local Skin, Widgets, Money, MF, Rules = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.Rules

local function pct(v)
	return tostring(math.floor((v or 0) * 100 + 0.5))
end

local function build(c)
	local profile = ns.DB.profile
	c.selectedRule = "Default"

	-- Left: ticked items and their rules.
	local left = Skin:Panel(c)
	left:SetPoint("TOPLEFT", 0, 0)
	left:SetPoint("BOTTOMLEFT", 0, 150)
	left:SetWidth(420)
	local lt = Skin:Text(left, "header")
	lt:SetPoint("TOPLEFT", 8, -8)
	lt:SetText("Items ticked for posting")
	c.items = Widgets:Table(left, {
		{ title = "Item", width = 240, icon = function(r) return MF.ItemIcon(r.itemID) end, text = function(r) return MF.ItemName(r.itemID) end,
			sort = function(r) return C_Item.GetItemNameByID(r.itemID) or "" end },
		{ title = "Rule", width = 120, text = function(r) return r.rule end, sort = function(r) return r.rule end },
	})
	c.items:SetPoint("TOPLEFT", 6, -28)
	c.items:SetPoint("BOTTOMRIGHT", -6, 34)
	local assign = Skin:Button(left, "Use selected rule", 130, 22)
	assign:SetPoint("BOTTOMLEFT", 8, 8)
	assign:SetScript("OnClick", function()
		if c.selectedItem then
			profile.selling.items[c.selectedItem] = c.selectedRule
			MF:Refresh()
		end
	end)
	local untick = Skin:Button(left, "Untick", 80, 22)
	untick:SetPoint("LEFT", assign, "RIGHT", 6, 0)
	untick:SetScript("OnClick", function()
		if c.selectedItem then
			profile.selling.items[c.selectedItem] = nil
			c.selectedItem = nil
			MF:Refresh()
		end
	end)
	c.selLabel = Skin:Text(left, "dim")
	c.selLabel:SetPoint("LEFT", untick, "RIGHT", 8, 0)

	-- Right: rule editor.
	local right = Skin:Panel(c)
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
	right:SetPoint("BOTTOMRIGHT", 0, 150)
	local rt = Skin:Text(right, "header")
	rt:SetPoint("TOPLEFT", 8, -8)
	rt:SetText("Pricing rule")
	c.ruleDD = Widgets:Dropdown(right, 150, function()
		return Rules:Names()
	end, function()
		return c.selectedRule
	end, function(v)
		c.selectedRule = v
		c:LoadRule()
	end)
	c.ruleDD:SetPoint("TOPLEFT", 110, -6)

	local y = -36
	local fields = {}
	local function field(label, key, kind)
		local l = Skin:Text(right, "normal")
		l:SetPoint("TOPLEFT", 12, y - 3)
		l:SetText(label)
		local e = Skin:EditBox(right, 80)
		e:SetPoint("TOPLEFT", 170, y)
		e:SetScript("OnEditFocusLost", function(box)
			local rule = profile.selling.rules[c.selectedRule]
			if not rule then
				return
			end
			if kind == "pct" then
				local v = tonumber(box:GetText())
				if v and v > 0 then
					rule[key] = v / 100
				end
			elseif kind == "money" then
				local v = ns.Money.Parse(box:GetText())
				if v then
					rule[key] = v
				end
			else
				local v = tonumber(box:GetText())
				if v and v >= 0 then
					rule[key] = math.floor(v)
				end
			end
			c:LoadRule()
		end)
		fields[key] = { box = e, kind = kind }
		y = y - 26
	end
	field("Minimum (% of market)", "min", "pct")
	field("Normal (% of market)", "normal", "pct")
	field("Maximum (% of market)", "max", "pct")
	field("Undercut by", "undercut", "money")
	field("Post at most (0 = all)", "postCap", "int")

	local dl = Skin:Text(right, "normal")
	dl:SetPoint("TOPLEFT", 12, y - 4)
	dl:SetText("Duration")
	c.durDD = Widgets:Dropdown(right, 120, Rules.DURATIONS, function()
		return (profile.selling.rules[c.selectedRule] or {}).duration
	end, function(v)
		profile.selling.rules[c.selectedRule].duration = v
	end)
	c.durDD:SetPoint("TOPLEFT", 170, y)
	y = y - 28
	local bl = Skin:Text(right, "normal")
	bl:SetPoint("TOPLEFT", 12, y - 4)
	bl:SetText("Market below minimum")
	c.belowDD = Widgets:Dropdown(right, 140, Rules.BELOW_MIN, function()
		return (profile.selling.rules[c.selectedRule] or {}).belowMin
	end, function(v)
		profile.selling.rules[c.selectedRule].belowMin = v
	end)
	c.belowDD:SetPoint("TOPLEFT", 170, y)
	y = y - 36

	local newName = Skin:EditBox(right, 120)
	newName:SetPoint("TOPLEFT", 12, y)
	local add = Skin:Button(right, "New rule", 80, 22)
	add:SetPoint("LEFT", newName, "RIGHT", 6, 0)
	add:SetScript("OnClick", function()
		local name = strtrim(newName:GetText() or "")
		if name ~= "" and not profile.selling.rules[name] then
			local copy = {}
			for k, v in pairs(profile.selling.rules[c.selectedRule] or profile.selling.rules.Default) do
				copy[k] = v
			end
			profile.selling.rules[name] = copy
			c.selectedRule = name
			newName:SetText("")
			c:LoadRule()
		end
	end)
	local del = Skin:Button(right, "Delete rule", 90, 22)
	del:SetPoint("LEFT", add, "RIGHT", 6, 0)
	del:SetScript("OnClick", function()
		if c.selectedRule ~= "Default" then
			for itemID, r in pairs(profile.selling.items) do
				if r == c.selectedRule then
					profile.selling.items[itemID] = "Default"
				end
			end
			profile.selling.rules[c.selectedRule] = nil
			c.selectedRule = "Default"
			c:LoadRule()
			MF:Refresh()
		end
	end)
	local note = Skin:Text(right, "dim")
	note:SetPoint("TOPLEFT", 12, y - 30)
	note:SetPoint("RIGHT", -12, 0)
	note:SetText("Prices never go below what a vendor pays after the AH cut. Tick items in the auction house panel (Sell view).")
	note:SetWordWrap(true)

	function c:LoadRule()
		local rule = profile.selling.rules[self.selectedRule] or profile.selling.rules.Default
		for key, f in pairs(fields) do
			if f.kind == "pct" then
				f.box:SetText(pct(rule[key]))
			elseif f.kind == "money" then
				f.box:SetText(Money.Plain(rule[key] or 0))
			else
				f.box:SetText(tostring(rule[key] or 0))
			end
		end
		self.ruleDD:Refresh()
		self.durDD:Refresh()
		self.belowDD:Refresh()
	end

	-- Bottom: vendor list.
	local vend = Skin:Panel(c)
	vend:SetPoint("TOPLEFT", left, "BOTTOMLEFT", 0, -6)
	vend:SetPoint("BOTTOMRIGHT", 0, 0)
	local vt = Skin:Text(vend, "header")
	vt:SetPoint("TOPLEFT", 8, -8)
	vt:SetText("Sold by the vendor helper (with greys)")
	local vbox = Widgets:ItemBox(vend, 200)
	vbox:SetPoint("TOPRIGHT", -100, -6)
	local vadd = Skin:Button(vend, "Add", 80, 22)
	vadd:SetPoint("LEFT", vbox, "RIGHT", 6, 0)
	vadd:SetScript("OnClick", function()
		local id = vbox:GetItemID()
		if id then
			profile.vendor.items[id] = true
			vbox:SetText("")
			MF:Refresh()
		else
			ns.WC:Print("Item not recognised. Shift-click an item into the box.")
		end
	end)
	c.vendor = Widgets:Table(vend, {
		{ title = "Item (click to remove)", width = 400, icon = function(r) return MF.ItemIcon(r.itemID) end, text = function(r) return MF.ItemName(r.itemID) end },
		{ title = "Vendor price", width = 120, align = "RIGHT", text = function(r) return Money.Format((ns.Value:Vendor(r.itemID))) end },
	})
	c.vendor:SetPoint("TOPLEFT", 6, -30)
	c.vendor:SetPoint("BOTTOMRIGHT", -6, 6)
	c:LoadRule()
end

local function refresh(c)
	local profile = ns.DB.profile
	local rows = {}
	for itemID, rule in pairs(profile.selling.items) do
		rows[#rows + 1] = { itemID = itemID, rule = rule, onClick = function(r)
			c.selectedItem = r.itemID
			c.selLabel:SetText(C_Item.GetItemNameByID(r.itemID) or "")
		end }
	end
	c.items:SetData(rows, "Nothing ticked yet. Open the auction house and tick items in the Sell view.")
	local vrows = {}
	for itemID in pairs(profile.vendor.items) do
		vrows[#vrows + 1] = { itemID = itemID, onClick = function(r)
			profile.vendor.items[r.itemID] = nil
			MF:Refresh()
		end }
	end
	c.vendor:SetData(vrows, "No items marked. Add one here or use /wc vendor <item link>.")
end

ns.MainFrame:RegisterTab("Selling", { build = build, refresh = refresh })
