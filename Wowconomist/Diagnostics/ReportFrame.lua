-- Report window: a movable frame with a scrollable, copyable text box.
local _, ns = ...
local Report = ns.Report

local ReportFrame = {}
ns.ReportFrame = ReportFrame

local frame, editBox, colored = nil, nil, true

local function refresh()
	editBox:SetText(Report:Text(colored))
	editBox:SetCursorPosition(0)
end

local function makeButton(parent, text, width, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

local function build()
	frame = CreateFrame("Frame", "WowconomistReportFrame", UIParent, "BackdropTemplate")
	frame:SetSize(820, 560)
	frame:SetPoint("CENTER")
	frame:SetFrameStrata("DIALOG")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		tile = true,
		tileSize = 16,
		edgeSize = 16,
		insets = { left = 4, right = 4, top = 4, bottom = 4 },
	})
	frame:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
	tinsert(UISpecialFrames, "WowconomistReportFrame")

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetText("Wowconomist - diagnostics report")

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -2, -2)

	local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 14, -40)
	scroll:SetPoint("BOTTOMRIGHT", -34, 44)

	editBox = CreateFrame("EditBox", nil, scroll)
	editBox:SetMultiLine(true)
	editBox:SetAutoFocus(false)
	editBox:SetFontObject(ChatFontNormal)
	editBox:SetWidth(760)
	editBox:SetScript("OnEscapePressed", editBox.ClearFocus)
	scroll:SetScrollChild(editBox)

	local selectAll = makeButton(frame, "Select all (then Ctrl+C)", 190, function()
		if colored then
			colored = false
			refresh()
		end
		editBox:SetFocus()
		editBox:HighlightText()
	end)
	selectAll:SetPoint("BOTTOMLEFT", 14, 12)

	local toggle = makeButton(frame, "Colour on/off", 120, function()
		colored = not colored
		refresh()
	end)
	toggle:SetPoint("LEFT", selectAll, "RIGHT", 8, 0)

	local rerun = makeButton(frame, "Re-run selftest", 130, function()
		ns.Diagnostics:Run()
		Report:Snapshot()
		refresh()
	end)
	rerun:SetPoint("LEFT", toggle, "RIGHT", 8, 0)

	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("BOTTOMRIGHT", -14, 18)
	hint:SetText("Also saved to WTF\\...\\SavedVariables\\Wowconomist.lua on /reload or logout")
end

function ReportFrame:Show()
	if not frame then
		local ok, err = pcall(build)
		if not ok then
			if frame then
				frame:Hide()
			end
			frame = nil
			ns.WC:Print("Report window failed to build (" .. tostring(err) .. "); printing to chat instead.")
			for line in string.gmatch(Report:Text(true), "[^\n]+") do
				print(line)
			end
			return
		end
	end
	refresh()
	frame:Show()
end
