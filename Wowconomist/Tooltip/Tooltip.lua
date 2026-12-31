-- Item tooltip lines. Every line can be turned off in settings; the default set is short.
-- Only player-visible tooltips are decorated: other addons' hidden scanning tooltips
-- (e.g. PawnPrivateTooltip1) also trigger TooltipDataProcessor post-calls.
local _, ns = ...
local Compat = ns.Compat
local Money = ns.Money

local Tooltip = {}
ns.Tooltip = Tooltip

local ALLOWED = {
	GameTooltip = true,
	ItemRefTooltip = true,
	ShoppingTooltip1 = true,
	ShoppingTooltip2 = true,
	ItemRefShoppingTooltip1 = true,
	ItemRefShoppingTooltip2 = true,
}

local LABEL_R, LABEL_G, LABEL_B = 0.4, 0.8, 1.0
local L = ns.L

-- Stack size for bag/bank item buttons (owner exposes GetBagID/GetID).
local function stackCount(tooltip)
	local owner = tooltip.GetOwner and tooltip:GetOwner()
	if not owner then
		return 1
	end
	local ok, bag, slot = pcall(function()
		return owner:GetBagID(), owner:GetID()
	end)
	if ok and bag and slot then
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.stackCount then
			return info.stackCount
		end
	end
	return 1
end

local function addMoneyLine(tooltip, label, unit, count, extra)
	local right
	if count > 1 then
		right = Money.Format(unit * count) .. " |cff808080(" .. Money.Format(unit) .. " ea)|r"
	else
		right = Money.Format(unit)
	end
	tooltip:AddDoubleLine(label .. (extra or ""), right, LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
end

function Tooltip:Decorate(tooltip, itemID)
	local opts = ns.DB.profile.tooltip
	local p = ns.PriceDB:Get(itemID)
	local value, source, ahNet, vendor, age = ns.Value:Get(itemID)
	local count = (opts.stack and IsShiftKeyDown()) and stackCount(tooltip) or 1
	local suffix = count > 1 and (" x" .. count) or ""

	if p then
		local ageText = opts.age and (" |cff808080(" .. ns.Value.Age(age) .. ")|r") or ""
		if opts.market then
			addMoneyLine(tooltip, "AH market" .. suffix, p.market, count, ageText)
		end
		if opts.min and p.min ~= p.market then
			addMoneyLine(tooltip, "AH lowest" .. suffix, p.min, count)
		end
		if opts.avg then
			local avg3 = ns.PriceDB:Averages(itemID)
			if avg3 and avg3 ~= p.market then
				addMoneyLine(tooltip, "AH 3-day avg" .. suffix, avg3, count)
			end
		end
		if opts.market then
			-- Weapons and armour with a suffix ("of the Bear") have their own price.
			local okLink, _, link = pcall(tooltip.GetItem, tooltip)
			local v = okLink and link and ns.PriceDB:GetVariant(link)
			if v then
				addMoneyLine(tooltip, L["AH market (this version)"] .. suffix, v.market, count,
					opts.age and (" |cff808080(" .. ns.Value.Age(time() - v.seen) .. ")|r") or "")
			end
		end
		if p.qty == 0 then
			tooltip:AddLine(L["Not listed in the last full scan"], 0.6, 0.6, 0.6)
		elseif opts.supply then
			tooltip:AddDoubleLine(L["Listed"], tostring(p.qty), LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
		end
		if opts.sparkline then
			Tooltip:AddSparkline(tooltip, itemID)
		end
	end
	if opts.vendor and vendor then
		addMoneyLine(tooltip, "Vendor" .. suffix, vendor, count)
	end
	if opts.value and value then
		addMoneyLine(tooltip, "Value" .. suffix, value, count, " |cff808080(" .. (source == "ah" and "AH, after cut" or "vendor") .. ")|r")
	end
	-- Crafting cost, disenchant value and how many you own.
	if opts.craft and ns.RecipeDB then
		local makers = ns.RecipeDB:Makers(itemID)
		if makers then
			local known = false
			for _, r in ipairs(makers) do
				if ns.RecipeDB:KnownByAny(r.id) then
					known = true
				end
			end
			if known then
				local cost, how = ns.Cost.Item(itemID, ns.Cost:Context())
				if cost and how == "craft" then
					addMoneyLine(tooltip, "Crafting cost" .. suffix, cost, count)
				end
			end
		end
	end
	if opts.disenchant and ns.Disenchant then
		local de, results = ns.Disenchant:ForItem(itemID)
		if de then
			addMoneyLine(tooltip, "Disenchant", de, 1, " |cff808080(estimate)|r")
		end
		if opts.disenchantDetail and results then
			if not de then
				tooltip:AddLine("Disenchants into |cff808080(estimate)|r", LABEL_R, LABEL_G, LABEL_B)
			end
			for _, l in ipairs(ns.Disenchant.Lines(results)) do
				local name = C_Item.GetItemNameByID(l[1]) or ("item " .. l[1])
				local unit = ns.Value:Get(l[1])
				tooltip:AddDoubleLine("  " .. l[2] .. "  " .. l[3] .. " x " .. name,
					unit and Money.Format(unit) .. " |cff808080ea|r" or "", 0.8, 0.8, 0.8, 1, 1, 1)
			end
		end
	end
	if opts.owned then
		Tooltip:AddOwned(tooltip, itemID, opts.ownedAlts)
	end
	if ns.Vendor and ns.Vendor:IsMarked(itemID) then
		tooltip:AddLine("Marked for the vendor helper", 0.9, 0.6, 0.3)
	end
end

-- How many you own: this character only, or every character with bags, bank, mail and auctions.
Tooltip.MAX_OWNER_LINES = 6
function Tooltip:AddOwned(tooltip, itemID, alts)
	local have = C_Item.GetItemCount(itemID, true) or 0
	local owners = (alts and ns.Inventory) and ns.Inventory:OwnersOf(itemID) or {}
	local me = Compat.CharKey()
	local onlyMe = #owners == 0 or (#owners == 1 and owners[1].char == me and owners[1].mail == 0 and owners[1].auctions == 0)
	if onlyMe then
		if have > 0 then
			tooltip:AddDoubleLine(L["You have"], tostring(have) .. " |cff808080(" .. L["bags and bank"] .. ")|r", LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
		end
		return
	end
	local total = 0
	for _, e in ipairs(owners) do
		total = total + e.total
	end
	tooltip:AddDoubleLine(L["Owned"], tostring(total) .. " |cff808080(" .. L["all characters"] .. ")|r", LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
	for i, e in ipairs(owners) do
		if i > Tooltip.MAX_OWNER_LINES then
			tooltip:AddLine(string.format(L["  and %d more characters"], #owners - Tooltip.MAX_OWNER_LINES), 0.6, 0.6, 0.6)
			break
		end
		tooltip:AddDoubleLine("  " .. (e.char == me and L["You"] or e.char),
			e.total .. " |cff808080(" .. ns.Inventory.WhereText(e) .. ")|r", 0.8, 0.8, 0.8, 1, 1, 1)
	end
end

-- Price over the last 30 days as a small line under the AH lines (needs 2 days of history).
Tooltip.SPARK_DAYS = 30
local sparks = {}
function Tooltip:AddSparkline(tooltip, itemID)
	local _, _, _, points = ns.PriceDB:Averages(itemID)
	local today = Compat.Day()
	local pts, lo, hi = {}, math.huge, 0
	for _, pt in ipairs(points or {}) do
		if pt[1] > today - Tooltip.SPARK_DAYS then
			pts[#pts + 1] = { pt[1], pt[2] }
			lo, hi = math.min(lo, pt[2]), math.max(hi, pt[2])
		end
	end
	if #pts < 2 then
		return
	end
	local name = tooltip:GetName()
	tooltip:AddDoubleLine(L["Last 30 days"], Money.Format(lo) .. " - " .. Money.Format(hi), LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
	-- No chart in combat: tooltip sizes and positions can be secret there.
	if InCombatLockdown and InCombatLockdown() then
		return
	end
	tooltip:AddLine(" ")
	tooltip:AddLine(" ")
	local first = _G[name .. "TextLeft" .. (tooltip:NumLines() - 1)]
	if not first then
		return
	end
	local spark = sparks[tooltip]
	if not spark then
		spark = ns.Widgets:Sparkline(tooltip)
		sparks[tooltip] = spark
		tooltip:HookScript("OnTooltipCleared", function()
			spark:Hide()
		end)
		tooltip:HookScript("OnHide", function()
			spark:Hide()
		end)
	end
	spark:SetFrameLevel(tooltip:GetFrameLevel() + 2)
	spark:ClearAllPoints()
	spark:SetPoint("TOPLEFT", first, "TOPLEFT", 0, -2)
	spark:SetPoint("RIGHT", tooltip, "RIGHT", -10, 0)
	spark:SetHeight(22)
	spark:Show()
	spark:SetValues(pts)
end

local function onTooltipItem(tooltip, data)
	if not ns.DB.profile.tooltip.enabled or not tooltip or not data then
		return
	end
	local name = tooltip.GetName and tooltip:GetName()
	if not name or not ALLOWED[name] then
		return
	end
	local itemID = data.id
	if not itemID or Compat.IsSecret(itemID) then
		return
	end
	Compat.SafeCall("tooltip", Tooltip.Decorate, Tooltip, tooltip, itemID)
end

function Tooltip:Enable()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onTooltipItem)
	end
end
