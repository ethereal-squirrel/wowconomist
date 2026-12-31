-- Two visual skins (Native = Blizzard look, Modern = flat dark). Every widget is built through
-- this module so the rest of the UI never cares which skin is active. Switching needs a /reload.
local _, ns = ...

local Skin = {}
ns.Skin = Skin

local FLAT = "Interface\\Buttons\\WHITE8x8"

Skin.colors = {
	accent = { 0.2, 0.8, 0.6 },
	text = { 1, 1, 1 },
	dim = { 0.6, 0.6, 0.6 },
	bg = { 0.06, 0.06, 0.08, 0.96 },
	panel = { 0.1, 0.1, 0.13, 0.9 },
	border = { 0.25, 0.25, 0.3, 1 },
	row = { 1, 1, 1, 0.04 },
	hover = { 0.2, 0.8, 0.6, 0.15 },
}

function Skin:Init()
	self.modern = ns.DB.profile.skin == "modern"
end

local function flatBackdrop(f, bg, border)
	f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1 })
	f:SetBackdropColor(unpack(bg))
	f:SetBackdropBorderColor(unpack(border))
end

-- Top-level movable window with title and close button.
function Skin:Window(name, width, height, title)
	local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
	f:SetSize(width, height)
	f:SetPoint("CENTER")
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	if self.modern then
		flatBackdrop(f, self.colors.bg, self.colors.border)
		local bar = f:CreateTexture(nil, "ARTWORK")
		bar:SetTexture(FLAT)
		bar:SetVertexColor(self.colors.accent[1], self.colors.accent[2], self.colors.accent[3], 0.9)
		bar:SetPoint("TOPLEFT", 1, -1)
		bar:SetPoint("TOPRIGHT", -1, -1)
		bar:SetHeight(2)
	else
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 11, right = 12, top = 12, bottom = 11 },
		})
	end
	f.title = f:CreateFontString(nil, "OVERLAY", self.modern and "GameFontHighlightLarge" or "GameFontNormalLarge")
	f.title:SetPoint("TOP", 0, self.modern and -10 or -16)
	f.title:SetText(title or "")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", self.modern and -2 or -6, self.modern and -2 or -6)
	f.close = close
	if name then
		tinsert(UISpecialFrames, name)
	end
	return f
end

-- Inset panel used to group content.
function Skin:Panel(parent)
	local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	if self.modern then
		flatBackdrop(p, self.colors.panel, self.colors.border)
	else
		p:SetBackdrop({
			bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 12,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		p:SetBackdropColor(0, 0, 0, 0.45)
		p:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.8)
	end
	return p
end

function Skin:Button(parent, text, width, height)
	local b
	if self.modern then
		b = CreateFrame("Button", nil, parent, "BackdropTemplate")
		flatBackdrop(b, { 0.14, 0.14, 0.18, 1 }, self.colors.border)
		local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("CENTER")
		b:SetFontString(fs)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetTexture(FLAT)
		hl:SetAllPoints()
		hl:SetVertexColor(unpack(self.colors.hover))
		b:SetScript("OnMouseDown", function(btn)
			btn:SetBackdropColor(0.1, 0.1, 0.13, 1)
		end)
		b:SetScript("OnMouseUp", function(btn)
			btn:SetBackdropColor(0.14, 0.14, 0.18, 1)
		end)
		b.SetSelected = function(btn, on)
			btn:SetBackdropBorderColor(unpack(on and { self.colors.accent[1], self.colors.accent[2], self.colors.accent[3], 1 } or self.colors.border))
		end
	else
		b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
		b.SetSelected = function(btn, on)
			if on then
				btn:LockHighlight()
			else
				btn:UnlockHighlight()
			end
		end
	end
	b:SetSize(width or 100, height or 22)
	b:SetText(text or "")
	return b
end

function Skin:Text(parent, kind)
	local font = ({
		title = "GameFontNormalLarge",
		header = "GameFontNormal",
		normal = "GameFontHighlight",
		small = "GameFontHighlightSmall",
		dim = "GameFontDisableSmall",
		big = "GameFontHighlightHuge",
	})[kind or "normal"] or "GameFontHighlight"
	local fs = parent:CreateFontString(nil, "OVERLAY", font)
	fs:SetJustifyH("LEFT")
	return fs
end

function Skin:EditBox(parent, width)
	local e
	if self.modern then
		e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
		flatBackdrop(e, { 0.03, 0.03, 0.05, 1 }, self.colors.border)
		e:SetFontObject(ChatFontNormal)
		e:SetTextInsets(6, 6, 0, 0)
	else
		e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	end
	e:SetSize(width or 120, 20)
	e:SetAutoFocus(false)
	e:SetScript("OnEscapePressed", e.ClearFocus)
	e:SetScript("OnEnterPressed", e.ClearFocus)
	return e
end

function Skin:Check(parent, label, get, set)
	local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetSize(24, 24)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("LEFT", c, "RIGHT", 4, 0)
	fs:SetText(label)
	c.label = fs
	c:SetScript("OnShow", function(btn)
		btn:SetChecked(get() and true or false)
	end)
	c:SetScript("OnClick", function(btn)
		set(btn:GetChecked() and true or false)
	end)
	c:SetChecked(get() and true or false)
	return c
end
