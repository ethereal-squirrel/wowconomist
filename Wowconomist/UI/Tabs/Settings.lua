-- Settings tab.
local _, ns = ...
local Skin, Widgets = ns.Skin, ns.Widgets

local function build(c)
	local p = ns.DB.profile
	local y = -4
	local function header(text)
		local h = Skin:Text(c, "header")
		h:SetPoint("TOPLEFT", 6, y)
		h:SetText(text)
		y = y - 24
	end
	local function check(label, tbl, key, onChange)
		local cb = Skin:Check(c, label, function()
			return tbl[key]
		end, function(v)
			tbl[key] = v
			if onChange then
				onChange(v)
			end
		end)
		cb:SetPoint("TOPLEFT", 12, y)
		y = y - 26
		return cb
	end
	local function dropdown(label, width, options, get, set)
		local l = Skin:Text(c, "normal")
		l:SetPoint("TOPLEFT", 16, y - 4)
		l:SetText(label)
		local dd = Widgets:Dropdown(c, width, options, get, set)
		dd:SetPoint("TOPLEFT", 220, y)
		y = y - 30
		return dd
	end

	header("Tooltips")
	check("Show Wowconomist lines on item tooltips", p.tooltip, "enabled")
	check("AH market value (with data age)", p.tooltip, "market")
	check("AH lowest buyout", p.tooltip, "min")
	check("AH 3-day average", p.tooltip, "avg")
	check("Vendor price", p.tooltip, "vendor")
	check("Wowconomist value (best of AH after cut and vendor)", p.tooltip, "value")
	check("Hold Shift for whole-stack values", p.tooltip, "stack")
	check("Crafting cost (items your characters can make)", p.tooltip, "craft")
	check("Disenchant value (estimate)", p.tooltip, "disenchant")
	check("  ...and what it disenchants into", p.tooltip, "disenchantDetail")
	check("How many you have (bags and bank)", p.tooltip, "owned")
	check("  ...and on your other characters, in the mail and on the AH", p.tooltip, "ownedAlts")
	check("How many are listed on the AH", p.tooltip, "supply")
	check("Price over the last 30 days (small chart)", p.tooltip, "sparkline")

	-- Right column
	local saveY = y
	y = -4
	local col2 = 440
	local function header2(text)
		local h = Skin:Text(c, "header")
		h:SetPoint("TOPLEFT", col2, y)
		h:SetText(text)
		y = y - 24
	end
	local function dropdown2(label, width, options, get, set)
		local l = Skin:Text(c, "normal")
		l:SetPoint("TOPLEFT", col2 + 10, y - 4)
		l:SetText(label)
		local dd = Widgets:Dropdown(c, width, options, get, set)
		dd:SetPoint("TOPLEFT", col2 + 190, y)
		y = y - 30
		return dd
	end

	header2("Pricing")
	dropdown2("Server type (this character)", 160, function()
		local opts = {}
		if not ns.DB:ServerType() then
			opts[1] = { "", "Not set" }
		end
		for _, t in ipairs(ns.DB.SERVER_TYPES) do
			opts[#opts + 1] = t
		end
		return opts
	end, function()
		return ns.DB:ServerType() or ""
	end, function(v)
		if v ~= "" then
			ns.ServerType:Choose(v)
		end
	end)
	dropdown2("AH price to use", 160, {
		{ "market", "Market value" }, { "avg3", "3-day average" }, { "min", "Lowest buyout" },
	}, function()
		return p.pricing.source
	end, function(v)
		p.pricing.source = v
	end)
	local cutLabel = Skin:Text(c, "normal")
	cutLabel:SetPoint("TOPLEFT", col2 + 10, y - 4)
	cutLabel:SetText("AH cut (%)")
	local cut = Skin:EditBox(c, 60)
	cut:SetPoint("TOPLEFT", col2 + 196, y)
	cut:SetText(tostring(p.pricing.ahCut * 100))
	cut:SetScript("OnEditFocusLost", function(e)
		local v = tonumber(e:GetText())
		if v and v >= 0 and v < 100 then
			p.pricing.ahCut = v / 100
		end
		e:SetText(tostring(p.pricing.ahCut * 100))
	end)
	y = y - 34

	header2("Earnings")
	dropdown2("Value items at", 160, {
		{ "current", "Today's price" }, { "atLoot", "Price when looted" },
	}, function()
		return p.earnings.valueMode
	end, function(v)
		p.earnings.valueMode = v
	end)
	local excl = Skin:Check(c, "Leave out disenchant/prospect output", function()
		return p.earnings.excludeProcessing
	end, function(v)
		p.earnings.excludeProcessing = v
	end)
	excl:SetPoint("TOPLEFT", col2 + 6, y)
	y = y - 34

	header2("Interface")
	dropdown2("Skin (needs /reload)", 160, {
		{ "native", "Native (Blizzard)" }, { "modern", "Modern (flat)" },
	}, function()
		return p.skin
	end, function(v)
		p.skin = v
		ns.WC:Print("Skin changed. Type /reload to apply.")
	end)
	local mm = Skin:Check(c, "Show minimap button", function()
		return not p.minimap.hide
	end, function(v)
		p.minimap.hide = not v
		ns.Minimap:Apply()
	end)
	mm:SetPoint("TOPLEFT", col2 + 6, y)
	y = y - 26
	local hud = Skin:Check(c, "Show session window", function()
		return p.hud.shown
	end, function(v)
		p.hud.shown = v
		if v then
			ns.HUD:Show()
		else
			ns.HUD:Hide()
		end
	end)
	hud:SetPoint("TOPLEFT", col2 + 6, y)
	y = y - 26
	local auto = Skin:Check(c, "Auto-sell junk at merchants", function()
		return p.vendor.auto
	end, function(v)
		p.vendor.auto = v
	end)
	auto:SetPoint("TOPLEFT", col2 + 6, y)
	auto:HookScript("OnEnter", function(btn)
		GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Auto-sell junk")
		GameTooltip:AddLine("When a merchant opens, sell grey items and items marked for the vendor helper, up to 12 stacks so they can all be bought back. Chat says what was sold.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	auto:HookScript("OnLeave", GameTooltip_Hide)
	y = y - 34

	header2("Guild")
	local sync = Skin:Check(c, "Share prices with guild members", function()
		return p.sync.enabled
	end, function(v)
		p.sync.enabled = v
	end)
	sync:SetPoint("TOPLEFT", col2 + 6, y)
	sync:HookScript("OnEnter", function(btn)
		GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Share prices with guild members")
		GameTooltip:AddLine("Guild members who use Wowconomist on the same server type and faction send each other their newest auction prices in the background, so not everyone needs to run a full scan. Only prices are sent. Paused in instances and combat.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	sync:HookScript("OnLeave", GameTooltip_Hide)
	local _ = saveY
end

ns.MainFrame:RegisterTab("Settings", { build = build })
