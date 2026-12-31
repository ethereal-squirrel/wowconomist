-- Savings goals window (opened from the Gold tab or /wc goals).
local _, ns = ...
local Skin, Widgets, Money, MF, L = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame, ns.L
local Goals = ns.Goals

local GoalsFrame = {}
ns.GoalsFrame = GoalsFrame

-- A plain number is gold ("1000" = 1000g); otherwise "12g 50s" style.
function GoalsFrame.ParseAmount(text)
	text = (text or ""):gsub(",", ""):gsub("^%s+", ""):gsub("%s+$", "")
	local n = tonumber(text)
	if n then
		return math.floor(n * 10000 + 0.5)
	end
	return Money.Parse(text)
end

function GoalsFrame:Build()
	local f = Skin:Window("WowconomistGoals", 700, 380, L["Savings goals"])
	f:SetFrameStrata("DIALOG")
	f:Hide()

	-- New goal form
	local y = -44
	local nameLabel = Skin:Text(f, "small")
	nameLabel:SetPoint("TOPLEFT", 20, y)
	nameLabel:SetText(L["Name"])
	local name = Skin:EditBox(f, 150)
	name:SetPoint("TOPLEFT", 20, y - 14)
	local amtLabel = Skin:Text(f, "small")
	amtLabel:SetPoint("TOPLEFT", 180, y)
	amtLabel:SetText(L["Target (gold)"])
	local amount = Skin:EditBox(f, 90)
	amount:SetPoint("TOPLEFT", 180, y - 14)
	f.newChar, f.newMeasure = "", "gold"
	local charDD = Widgets:Dropdown(f, 170, MF.CharOptions, function()
		return f.newChar
	end, function(v)
		f.newChar = v
	end)
	charDD:SetPoint("TOPLEFT", 280, y - 13)
	local measureDD = Widgets:Dropdown(f, 110, { { "gold", L["Gold"] }, { "worth", L["Net worth"] } }, function()
		return f.newMeasure
	end, function(v)
		f.newMeasure = v
	end)
	measureDD:SetPoint("LEFT", charDD, "RIGHT", 6, 0)
	local add = Skin:Button(f, L["Add"], 70, 22)
	add:SetPoint("LEFT", measureDD, "RIGHT", 6, 0)
	add:SetScript("OnClick", function()
		local target = GoalsFrame.ParseAmount(amount:GetText())
		if not target or target <= 0 then
			ns.WC:Print(L["Enter a target, for example 1000 or 1000g."])
			return
		end
		local n = name:GetText()
		Goals:Add(n ~= "" and n or (Money.Plain(target)), target, f.newChar, f.newMeasure)
		name:SetText("")
		amount:SetText("")
		self:Refresh()
	end)

	local panel = Skin:Panel(f)
	panel:SetPoint("TOPLEFT", 16, -90)
	panel:SetPoint("BOTTOMRIGHT", -16, 44)
	f.table = Widgets:Table(panel, {
		{ title = L["Goal"], width = 130, text = function(r) return r.goal.name end },
		{ title = L["For"], width = 120, text = function(r) return r.goal.char ~= "" and r.goal.char or L["Account"] end },
		{ title = L["Now"], width = 90, align = "RIGHT", text = function(r) return Money.Format(r.status.current, { short = true }) end, sort = function(r) return r.status.current end },
		{ title = L["Target"], width = 90, align = "RIGHT", text = function(r) return Money.Format(r.goal.target, { short = true }) end, sort = function(r) return r.goal.target end },
		{ title = "%", width = 40, align = "RIGHT", text = function(r) return math.floor(r.status.progress * 100) .. "%" end, sort = function(r) return r.status.progress end },
		{ title = L["Estimate"], width = 160, text = function(r) return Goals.EtaText(r.status) end },
	})
	f.table:SetPoint("TOPLEFT", 6, -6)
	f.table:SetPoint("BOTTOMRIGHT", -6, 6)

	f.selected = Skin:Text(f, "small")
	f.selected:SetPoint("BOTTOMLEFT", 20, 20)
	local remove = Skin:Button(f, L["Remove goal"], 110, 22)
	remove:SetPoint("BOTTOMRIGHT", -18, 14)
	remove:SetScript("OnClick", function()
		if f.selectedID then
			Goals:Remove(f.selectedID)
			f.selectedID = nil
			self:Refresh()
		end
	end)
	f:SetScript("OnShow", function()
		self:Refresh()
	end)
	ns.WC:RegisterMessage("WC_GOALS_UPDATED", function()
		if f:IsShown() then
			self:Refresh()
		end
	end)
	self.frame = f
end

function GoalsFrame:Refresh()
	local f = self.frame
	local rows = {}
	for _, goal in ipairs(Goals:List()) do
		local status = Goals:Status(goal)
		local row = { goal = goal, status = status }
		row.tooltip = status.perDay and string.format(L["Growing by %s a day over the last two weeks."], Money.Format(math.floor(status.perDay), { short = true }))
			or L["Needs at least a day of history."]
		row.onClick = function(r)
			f.selectedID = r.goal.id
			f.selected:SetText(L["Selected: "] .. r.goal.name)
		end
		rows[#rows + 1] = row
	end
	f.table:SetData(rows, L["No goals yet. Enter a name and a target above, then click Add."])
	if not f.selectedID then
		f.selected:SetText(L["Click a goal to select it."])
	end
end

function GoalsFrame:Toggle()
	if not self.frame then
		self:Build()
	end
	self.frame:SetShown(not self.frame:IsShown())
end
