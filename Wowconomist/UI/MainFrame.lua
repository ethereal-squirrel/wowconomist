-- Main window with tabs. Tab modules register themselves with MainFrame:RegisterTab.
local _, ns = ...
local Skin = ns.Skin

local MainFrame = {}
ns.MainFrame = MainFrame
local waitingNames = {} -- itemID -> true: drawn without a name; redraw when the game sends it

MainFrame.tabs = {}
MainFrame.order = { "Prices", "Selling", "Buying", "Crafting", "Gold", "Inventory", "Earnings", "Settings" }

-- def = { build = fn(content), refresh = fn(content) }
function MainFrame:RegisterTab(name, def)
	self.tabs[name] = def
end

function MainFrame:Build()
	local f = Skin:Window("WowconomistMainFrame", 900, 580, "Wowconomist")
	f:Hide()
	f:SetResizable(true)
	if f.SetResizeBounds then
		f:SetResizeBounds(820, 460)
	end
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -4, 4)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetScript("OnMouseDown", function()
		f:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
	end)

	local inset = Skin.modern and 8 or 18
	local x = inset
	f.tabButtons = {}
	for _, name in ipairs(self.order) do
		local b = Skin:Button(f, ns.L[name], 88, 24)
		b:SetPoint("TOPLEFT", x, Skin.modern and -34 or -40)
		b:SetScript("OnClick", function()
			self:Select(name)
		end)
		f.tabButtons[name] = b
		x = x + 92
	end
	f.version = Skin:Text(f, "dim")
	f.version:SetPoint("TOPRIGHT", -(inset + 26), Skin.modern and -40 or -46)
	f.version:SetText("v" .. ns.WC.version)

	f.contents = {}
	for _, name in ipairs(self.order) do
		local c = CreateFrame("Frame", nil, f)
		c:SetPoint("TOPLEFT", inset, Skin.modern and -64 or -70)
		c:SetPoint("BOTTOMRIGHT", -inset, inset)
		c:Hide()
		f.contents[name] = c
	end
	f:SetScript("OnShow", function()
		self:Select(self.current or "Prices")
	end)
	self.frame = f
end

function MainFrame:Select(name)
	local f = self.frame
	self.current = name
	for tabName, c in pairs(f.contents) do
		local on = tabName == name
		f.tabButtons[tabName]:SetSelected(on)
		if on then
			local def = self.tabs[tabName]
			if def and not c.built then
				c.built = true
				ns.Compat.SafeCall(tabName .. " tab", def.build, c)
			end
			c:Show()
			if def and def.refresh then
				C_Timer.After(0, function()
					ns.Compat.SafeCall(tabName .. " refresh", def.refresh, c)
				end)
			end
		else
			c:Hide()
		end
	end
end

function MainFrame:Refresh()
	if self.frame and self.frame:IsShown() and self.current then
		local def = self.tabs[self.current]
		if def and def.refresh then
			ns.Compat.SafeCall(self.current .. " refresh", def.refresh, self.frame.contents[self.current])
		end
	end
end

function MainFrame:Enable()
	self:Build()
	-- Light, debounced refresh when data changes while the window is open.
	local pending = false
	local function queue()
		if not pending and self.frame:IsShown() then
			pending = true
			C_Timer.After(1, function()
				pending = false
				self:Refresh()
			end)
		end
	end
	ns.WC:RegisterMessage("WC_PRICES_UPDATED", queue)
	ns.WC:RegisterMessage("WC_MONEY", queue)
	ns.WC:RegisterMessage("WC_EARNED", queue)
	ns.WC:RegisterMessage("WC_SESSION_CHANGED", queue)
	ns.WC:RegisterMessage("WC_SCAN_PROGRESS", queue)
	ns.WC:RegisterMessage("WC_SHOPPING_UPDATED", queue)
	ns.WC:RegisterMessage("WC_SELLING_UPDATED", queue)
	ns.WC:RegisterMessage("WC_ITEM_NAMES", queue)
	ns.WC:RegisterMessage("WC_INVENTORY_UPDATED", queue)
	ns.WC:RegisterMessage("WC_GOALS_UPDATED", queue)
	ns.WC:RegisterMessage("WC_SYNC", queue)
	-- Item names load from the server on demand. Once missing ones arrive, tell every window
	-- (this one and the auction house panel) once a second at most, so each can redraw.
	local names, announced = CreateFrame("Frame"), false
	ns.Compat.SafeRegister(names, "GET_ITEM_INFO_RECEIVED")
	ns.Compat.SafeRegister(names, "ITEM_DATA_LOAD_RESULT")
	names:SetScript("OnEvent", function(_, _, itemID)
		if itemID and waitingNames[itemID] then
			waitingNames[itemID] = nil
			if not announced then
				announced = true
				C_Timer.After(1, function()
					announced = false
					ns.WC:SendMessage("WC_ITEM_NAMES")
				end)
			end
		end
	end)
end

function MainFrame:Toggle()
	if self.frame:IsShown() then
		self.frame:Hide()
	else
		self.frame:Show()
	end
end

function MainFrame:Open(tab)
	self.current = tab
	if self.frame:IsShown() then
		self:Select(tab)
	else
		self.frame:Show()
	end
end

-- Shared timeframe options for Gold and Earnings tabs.
MainFrame.TIMEFRAMES = {
	{ "day", ns.L["Last 24 hours"] },
	{ "today", ns.L["Today"] },
	{ "week", ns.L["Last 7 days"] },
	{ "month", ns.L["Last 30 days"] },
	{ "quarter", ns.L["Last 90 days"] },
	{ "all", ns.L["All time"] },
}

function MainFrame.Range(kind)
	local now = time()
	if kind == "day" then
		return now - 86400, now
	elseif kind == "today" then
		local d = date("*t", now)
		return now - (d.hour * 3600 + d.min * 60 + d.sec), now
	elseif kind == "week" then
		return now - 7 * 86400, now
	elseif kind == "month" then
		return now - 30 * 86400, now
	elseif kind == "quarter" then
		return now - 90 * 86400, now
	end
	return 0, now
end

-- Character choices: account-wide plus each known character.
function MainFrame.CharOptions()
	local opts = { { "", ns.L["All characters"] } }
	for _, key in ipairs(ns.Compat.SortedKeys(ns.DB:AllChars())) do
		opts[#opts + 1] = { key, key }
	end
	return opts
end


function MainFrame.ItemName(itemID)
	local name = C_Item.GetItemNameByID(itemID)
	if not name then
		waitingNames[itemID] = true
		C_Item.RequestLoadItemDataByID(itemID)
		return "item:" .. itemID
	end
	local quality = C_Item.GetItemQualityByID(itemID)
	local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	return color and (color.hex .. name .. "|r") or name
end

function MainFrame.ItemIcon(itemID)
	return C_Item.GetItemIconByID(itemID)
end
