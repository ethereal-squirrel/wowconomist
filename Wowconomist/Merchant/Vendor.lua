-- Vendor helper: one button at merchants sells grey items and items you have marked.
-- Mark or unmark an item with /wc vendor <item link>. Marked items show a tooltip line.
-- Optional auto-sell (profile.vendor.auto, off by default) does the first batch when a merchant opens.
local _, ns = ...
local Compat = ns.Compat
local Money = ns.Money

local Vendor = {}
ns.Vendor = Vendor

Vendor.PER_CLICK = 12 -- the buyback list holds 12, so a mistake can always be bought back

local frame = CreateFrame("Frame")

function Vendor:IsMarked(itemID)
	return ns.DB.profile.vendor.items[itemID] == true
end

function Vendor:ToggleMark(itemID)
	local items = ns.DB.profile.vendor.items
	items[itemID] = (not items[itemID]) and true or nil
	return items[itemID] == true
end

-- Bag slots to sell: greys (with a vendor price) and marked items, never locked or no-value items.
function Vendor:Collect()
	local out, value = {}, 0
	local poor = Enum.ItemQuality and Enum.ItemQuality.Poor or 0
	for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isLocked and not info.hasNoValue then
				if info.quality == poor or self:IsMarked(info.itemID) then
					local unit = ns.Value:Vendor(info.itemID) or 0
					if unit > 0 then
						out[#out + 1] = { bag = bag, slot = slot, itemID = info.itemID, count = info.stackCount or 1 }
						value = value + unit * (info.stackCount or 1)
					end
				end
			end
		end
	end
	return out, value
end

function Vendor:Sell(auto)
	if not (_G.MerchantFrame and MerchantFrame:IsShown()) then
		return
	end
	local list = self:Collect()
	if #list == 0 then
		if not auto then
			ns.WC:Print("Nothing to sell: no grey or marked items in your bags.")
		end
		return
	end
	local sold, soldValue = 0, 0
	for _, s in ipairs(list) do
		if sold >= Vendor.PER_CLICK then
			break
		end
		C_Container.UseContainerItem(s.bag, s.slot)
		sold = sold + 1
		soldValue = soldValue + (ns.Value:Vendor(s.itemID) or 0) * s.count
	end
	local left = #list - sold
	ns.WC:Print(string.format("%s %d %s for about %s (buy back from the merchant if needed).%s",
		auto and "Auto-sold" or "Sold", sold, sold == 1 and "stack" or "stacks", Money.Format(soldValue),
		left > 0 and string.format(" %d more: click Sell junk.", left) or ""))
end

function Vendor:EnsureButton()
	if self.button or not _G.MerchantFrame then
		return
	end
	local b = ns.Skin:Button(MerchantFrame, "Sell junk", 100, 22)
	b:SetPoint("BOTTOMRIGHT", MerchantFrame, "TOPRIGHT", 0, 2)
	b:SetScript("OnClick", function()
		Compat.SafeCall("vendor helper", Vendor.Sell, Vendor)
	end)
	b:SetScript("OnEnter", function(btn)
		local list, value = Vendor:Collect()
		GameTooltip:SetOwner(btn, "ANCHOR_TOP")
		GameTooltip:AddLine("Wowconomist: sell junk")
		GameTooltip:AddLine(string.format("%d stacks of grey or marked items, about %s. Sells up to %d per click.",
			#list, Money.Plain(value), Vendor.PER_CLICK), 1, 1, 1, true)
		GameTooltip:AddLine("Mark items with /wc vendor <item link>.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	self.button = b
end

-- What merchants sell, per unit: crafting costs use it for reagents like thread and vials.
-- Items that cost something other than gold (extended cost) are left out.
function Vendor:RecordBuyPrices()
	if not (GetMerchantNumItems and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then
		return
	end
	local store, n = ns.DB.global.vendorBuy, 0
	for i = 1, GetMerchantNumItems() do
		local info = C_MerchantFrame.GetItemInfo(i)
		local itemID = GetMerchantItemID(i)
		if info and itemID and info.price and info.price > 0 and not info.hasExtendedCost then
			local unit = math.floor(info.price / math.max(info.stackCount or 1, 1) + 0.5)
			if unit > 0 then
				store[itemID] = unit
				n = n + 1
			end
		end
	end
	return n
end

function Vendor:Enable()
	Compat.SafeRegister(frame, "MERCHANT_SHOW")
	frame:SetScript("OnEvent", function()
		Compat.SafeCall("vendor buy prices", Vendor.RecordBuyPrices, Vendor)
		Compat.SafeCall("vendor button", Vendor.EnsureButton, Vendor)
		if ns.DB.profile.vendor.auto then
			-- Short delay so the merchant window is fully open before selling.
			C_Timer.After(0.3, function()
				Compat.SafeCall("vendor auto-sell", Vendor.Sell, Vendor, true)
			end)
		end
	end)
end
