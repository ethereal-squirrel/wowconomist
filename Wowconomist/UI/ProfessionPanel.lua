-- Panel docked to the profession window: this profession's known recipes ranked by profit,
-- queueing, and a Craft next button that crafts from the queue (one click per recipe).
local _, ns = ...
local Skin, Widgets, Money, MF = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame

local Panel = {}
ns.ProfessionPanel = Panel

local function profitText(p)
	if not p then
		return ""
	end
	return (p >= 0 and "|cff33ff99" or "|cffff6060-") .. Money.Format(math.abs(p), { short = true }) .. "|r"
end

local function nameOf(r)
	return r.out and MF.ItemName(r.out) or r.name or ("recipe " .. r.id)
end

-- Crafts possible now: the game's count while the window is open, else from the bags.
local function canMake(id, r)
	local ok, n = pcall(C_TradeSkillUI.GetCraftableCount, id)
	n = ok and tonumber(n) or nil
	return n or ns.RecipeDB:CanMakeNow(r)
end

Panel.GAP = 44 -- room for profession tab strips some UIs put on the window's right edge

local function place(f, host)
	local o = ns.DB.profile.professionPanelOffset
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", host, "TOPRIGHT", o and o.x or Panel.GAP, o and o.y or 0)
	f:SetHeight(math.max(420, host:GetHeight()))
end

function Panel:Build()
	local host = _G.ProfessionsFrame
	if self.frame or not host then
		return
	end
	local f = Skin:Window("WowconomistProfessionPanel", 340, 520, "Wowconomist")
	f:SetParent(host)
	place(f, host)
	-- Drag to move; the position is kept relative to the profession window.
	f:SetScript("OnDragStop", function(frame)
		frame:StopMovingOrSizing()
		local x = (frame:GetLeft() or 0) - (host:GetRight() or 0)
		local y = (frame:GetTop() or 0) - (host:GetTop() or 0)
		ns.DB.profile.professionPanelOffset = { x = math.floor(x + 0.5), y = math.floor(y + 0.5) }
		place(frame, host)
	end)
	host:HookScript("OnShow", function()
		place(f, host)
	end)
	if f.close then
		f.close:SetScript("OnClick", function()
			ns.DB.profile.professionPanelHidden = true
			f:Hide()
			Panel:UpdateToggle()
		end)
	end
	local inset = Skin.modern and 8 or 14
	local top = Skin.modern and -34 or -40

	f.sub = Skin:Text(f, "dim")
	f.sub:SetPoint("TOPLEFT", inset, top)
	f.sub:SetPoint("TOPRIGHT", -inset, top)
	f.sub:SetWordWrap(true)
	f.list = Widgets:Table(f, {
		{ title = "Makes", width = 130, icon = function(r) return r.recipe.out and MF.ItemIcon(r.recipe.out) or nil end,
			text = function(r)
				return nameOf(r.recipe) .. (r.can and r.can > 0 and string.format(" |cff808080x%d|r", r.can) or "")
			end },
		{ title = "Cost", width = 52, align = "RIGHT", sort = function(r) return r.e.cost end,
			text = function(r) return r.e.cost and Money.Format(r.e.cost, { short = true }) or "|cff808080?|r" end },
		{ title = "Profit", width = 56, align = "RIGHT", sort = function(r) return r.e.profit end, text = function(r) return profitText(r.e.profit) end },
		{ title = "Sells", width = 46, align = "RIGHT", sort = function(r) local s = r.recipe.out and ns.SellThrough:For(r.recipe.out) return s and s.rate end,
			text = function(r)
				local s = r.recipe.out and ns.SellThrough:For(r.recipe.out)
				return s and s.rate and string.format("%d%%", math.floor(s.rate * 100 + 0.5)) or ""
			end },
	}, 18)
	f.haveMats = Skin:Check(f, "Have materials", function()
		return ns.DB.profile.crafting.haveMats
	end, function(v)
		ns.DB.profile.crafting.haveMats = v
		Panel:Refresh()
	end)
	f.haveMats:SetPoint("TOPLEFT", inset - 2, top - 26)
	f.list:SetPoint("TOPLEFT", inset - 4, top - 52)
	f.list:SetPoint("BOTTOMRIGHT", -(inset - 4), 120)
	f.list:SortBy(3, true)

	f.sel = Skin:Text(f, "small")
	f.sel:SetPoint("BOTTOMLEFT", inset, 98)
	f.sel:SetPoint("BOTTOMRIGHT", -inset, 98)
	f.sel:SetWordWrap(false)
	f.qty = Skin:EditBox(f, 40)
	f.qty:SetPoint("BOTTOMLEFT", inset, 70)
	f.qty:SetNumeric(true)
	f.qty:SetText("1")
	local add = Skin:Button(f, "Queue", 70, 22)
	add:SetPoint("LEFT", f.qty, "RIGHT", 6, 0)
	add:SetScript("OnClick", function()
		if Panel.selected then
			ns.CraftQueue:Add(Panel.selected, tonumber(f.qty:GetText()) or 1)
		end
	end)
	local shop = Skin:Button(f, "Shopping list", 100, 22)
	shop:SetPoint("LEFT", add, "RIGHT", 6, 0)
	shop:SetScript("OnClick", function()
		ns.CraftQueue:BuildShoppingList()
	end)
	local open = Skin:Button(f, "Browser", 70, 22)
	open:SetPoint("LEFT", shop, "RIGHT", 6, 0)
	open:SetScript("OnClick", function()
		MF:Open("Crafting")
	end)
	f.queueText = Skin:Text(f, "dim")
	f.queueText:SetPoint("BOTTOMLEFT", inset, 50)
	f.queueText:SetPoint("BOTTOMRIGHT", -inset, 50)
	f.go = Skin:Button(f, "Craft next", 300, 30)
	f.go:SetPoint("BOTTOMLEFT", inset, inset)
	f.go:SetPoint("BOTTOMRIGHT", -inset, inset)
	f.go:SetScript("OnClick", function()
		ns.Compat.SafeCall("craft next", ns.CraftQueue.CraftNext, ns.CraftQueue)
	end)
	self.frame = f

	-- Brings the panel back after it was closed.
	local toggle = Skin:Button(host, "Wowconomist", 100, 20)
	toggle:SetPoint("TOPRIGHT", host, "TOPRIGHT", -60, -2)
	toggle:SetFrameStrata("HIGH")
	toggle:SetScript("OnClick", function()
		ns.DB.profile.professionPanelHidden = nil
		f:Show()
		Panel:UpdateToggle()
		Panel:Refresh()
	end)
	self.toggle = toggle

	-- Follow the recipe selected in the game's window.
	if EventRegistry and EventRegistry.RegisterCallback then
		pcall(EventRegistry.RegisterCallback, EventRegistry, "ProfessionsRecipeListMixin.Event.OnRecipeSelected", function(_, info)
			if info and info.recipeID then
				Panel.selected = info.recipeID
				Panel:RefreshSelection()
			end
		end, Panel)
	end
end

function Panel:UpdateToggle()
	if self.toggle then
		self.toggle:SetShown(ns.DB.profile.professionPanelHidden and true or false)
	end
end

function Panel:RefreshSelection()
	local f = self.frame
	if not f then
		return
	end
	local r = self.selected and ns.RecipeDB:Get(self.selected)
	if r then
		local ctx = ns.Cost:Context()
		local e = ns.Cost.Evaluate(r, ctx)
		f.sel:SetText(string.format("%s: cost %s, profit %s", nameOf(r), e.cost and Money.Format(e.cost, { short = true }) or "?", e.profit and profitText(e.profit) or "-"))
	else
		f.sel:SetText("Click a recipe to select it, then Queue.")
	end
	local entries = ns.CraftQueue:Entries()
	local crafts = 0
	for _, e in ipairs(entries) do
		crafts = crafts + e.count
	end
	local nextEntry, why, count = ns.CraftQueue:Next()
	if nextEntry then
		f.go:SetText(string.format("Craft %d %s", count, nextEntry.recipe and nameOf(nextEntry.recipe) or ""))
		f.go:Enable()
	else
		f.go:SetText(crafts > 0 and (why or "Craft next") or "Queue empty")
		f.go:SetEnabled(false)
	end
	f.queueText:SetText(crafts > 0 and string.format("Queue: %d crafts across %d recipes.", crafts, #entries) or "")
end

function Panel:Refresh()
	local f = self.frame
	if not f or not f:IsShown() then
		return
	end
	local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
	local rows, ctx = {}, ns.Cost:Context()
	local profName
	if ok and type(ids) == "table" then
		for _, id in ipairs(ids) do
			local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
			if okI and info and info.learned then
				local r = ns.RecipeDB:Get(id)
				local can = r and canMake(id, r) or 0
				if r and (not ns.DB.profile.crafting.haveMats or can > 0) then
					profName = profName or r.prof
					rows[#rows + 1] = { recipe = r, can = can, e = ns.Cost.Evaluate(r, ctx), onClick = function(row)
						Panel.selected = row.recipe.id
						if C_TradeSkillUI.OpenRecipe then
							pcall(C_TradeSkillUI.OpenRecipe, row.recipe.id)
						end
						Panel:RefreshSelection()
					end }
				end
			end
		end
	end
	f.sub:SetText((profName or "This profession") .. ": your recipes by profit. Profit = value after the AH cut minus reagents at the cheapest source.")
	f.list:SetData(rows, ns.DB.profile.crafting.haveMats and "You don't have the materials for any recipe here." or "Reading recipes...")
	self:RefreshSelection()
end

function Panel:Enable()
	local frame = CreateFrame("Frame")
	ns.Compat.SafeRegister(frame, "TRADE_SKILL_SHOW")
	ns.Compat.SafeRegister(frame, "TRADE_SKILL_LIST_UPDATE")
	local pending = false
	frame:SetScript("OnEvent", function(_, event)
		if event == "BAG_UPDATE_DELAYED" then
			-- Reagents changed: the Craft next button may change.
			if self.frame and self.frame:IsVisible() then
				-- Counts and the Have materials filter follow the bags.
				ns.Compat.SafeCall("profession panel", Panel.Refresh, Panel)
			end
			return
		end
		ns.Compat.SafeCall("profession panel", Panel.Build, Panel)
		if not self.frame then
			return
		end
		if ns.DB.profile.professionPanelHidden then
			self.frame:Hide()
		else
			self.frame:Show()
		end
		self:UpdateToggle()
		if pending then
			return
		end
		pending = true
		C_Timer.After(0.8, function() -- after RecipeDB has read the window
			pending = false
			ns.Compat.SafeCall("profession panel refresh", Panel.Refresh, Panel)
		end)
	end)
	for _, m in ipairs({ "WC_CRAFT_QUEUE_CHANGED", "WC_PRICES_UPDATED", "WC_ITEM_NAMES" }) do
		ns.WC:RegisterMessage(m, function()
			if self.frame and self.frame:IsShown() then
				self:Refresh()
			end
		end)
	end
	ns.Compat.SafeRegister(frame, "BAG_UPDATE_DELAYED")
end
