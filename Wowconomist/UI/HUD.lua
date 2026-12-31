-- Small movable session window (live farming session): elapsed, total, gold per hour, top items.
local _, ns = ...
local Skin, Money, Sessions = ns.Skin, ns.Money, ns.Sessions

local HUD = {}
ns.HUD = HUD

local TOP = 4

function HUD:Build()
	local f = CreateFrame("Frame", "WowconomistHUD", UIParent, "BackdropTemplate")
	f:SetSize(220, 92 + TOP * 14)
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self)
		if not ns.DB.profile.hud.locked then
			self:StartMoving()
		end
	end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, rel, x, y = self:GetPoint()
		ns.DB.profile.hud.pos = { point, rel, x, y }
	end)
	f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
	f:SetBackdropColor(0, 0, 0, 0.6)
	f:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.8)
	local pos = ns.DB.profile.hud.pos
	if pos then
		f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
	else
		f:SetPoint("RIGHT", UIParent, "RIGHT", -60, 120)
	end

	f.title = Skin:Text(f, "header")
	f.title:SetPoint("TOPLEFT", 8, -6)
	f.title:SetPoint("TOPRIGHT", -24, -6)
	f.title:SetWordWrap(false)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButtonNoScripts")
	close:SetSize(20, 20)
	close:SetPoint("TOPRIGHT", 0, 0)
	close:SetScript("OnClick", function()
		ns.DB.profile.hud.shown = false
		f:Hide()
	end)

	f.total = Skin:Text(f, "title")
	f.total:SetPoint("TOPLEFT", 8, -24)
	f.rate = Skin:Text(f, "small")
	f.rate:SetPoint("TOPLEFT", 8, -46)
	f.items = {}
	for i = 1, TOP do
		local l = Skin:Text(f, "small")
		l:SetPoint("TOPLEFT", 8, -60 - (i - 1) * 14)
		l:SetPoint("RIGHT", -8, 0)
		l:SetWordWrap(false)
		f.items[i] = l
	end

	f.start = Skin:Button(f, "Start", 64, 18)
	f.start:SetPoint("BOTTOMLEFT", 6, 6)
	f.start:SetScript("OnClick", function()
		if Sessions:Active() then
			Sessions:Stop()
		else
			Sessions:Start()
		end
	end)
	f.pause = Skin:Button(f, "Pause", 64, 18)
	f.pause:SetPoint("LEFT", f.start, "RIGHT", 4, 0)
	f.pause:SetScript("OnClick", function()
		Sessions:TogglePause()
	end)
	f.open = Skin:Button(f, "Details", 64, 18)
	f.open:SetPoint("LEFT", f.pause, "RIGHT", 4, 0)
	f.open:SetScript("OnClick", function()
		ns.MainFrame:Open("Earnings")
	end)
	f:Hide()
	self.frame = f
end

function HUD:Update()
	local f = self.frame
	if not f:IsShown() then
		return
	end
	local s = Sessions:Active()
	f.start:SetText(s and "Stop" or "Start")
	f.pause:SetEnabled(s ~= nil)
	if not s then
		f.title:SetText("Wowconomist")
		f.total:SetText("No session")
		f.rate:SetText("Press Start before you farm.")
		for i = 1, TOP do
			f.items[i]:SetText("")
		end
		return
	end
	f.pause:SetText(s.pausedAt and "Resume" or "Pause")
	local t = Sessions:Totals(s)
	f.title:SetText(s.name .. (s.pausedAt and " |cffffcc00(paused)|r" or ""))
	f.total:SetText(Money.Format(t.total, { short = true }))
	f.rate:SetText(Sessions.Duration(t.elapsed) .. "   " .. Money.Format(t.perHour, { short = true }) .. " / hour")
	for i = 1, TOP do
		local top = t.top[i]
		if top then
			f.items[i]:SetText(string.format("%dx %s  %s", top[2], ns.MainFrame.ItemName(top[1]), Money.Format(top[3], { short = true })))
		else
			f.items[i]:SetText("")
		end
	end
end

function HUD:Show()
	ns.DB.profile.hud.shown = true
	self.frame:Show()
	self:Update()
end

function HUD:Hide()
	ns.DB.profile.hud.shown = false
	self.frame:Hide()
end

function HUD:Toggle()
	if self.frame:IsShown() then
		self:Hide()
	else
		self:Show()
	end
end

function HUD:Enable()
	self:Build()
	if ns.DB.profile.hud.shown or Sessions:Active() then
		self.frame:Show()
	end
	C_Timer.NewTicker(1, function()
		self:Update()
	end)
	ns.WC:RegisterMessage("WC_SESSION_CHANGED", function()
		if Sessions:Active() and not self.frame:IsShown() then
			self.frame:Show()
		end
		self:Update()
	end)
end
