-- The single "Wowconomist Value" rule used everywhere:
--   max(net AH value, vendor value); bound items -> vendor only; no data -> nil.
local _, ns = ...

local Value = {}
ns.Value = Value

local pendingVendor = {}
local pendingNames = {}

-- Pure decision (unit-tested): returns value, source.
function Value.Pick(ahGross, vendor, cut, bound)
	local ahNet = (ahGross and not bound) and math.floor(ahGross * (1 - (cut or 0)) + 0.5) or nil
	if ahNet and vendor then
		if ahNet >= vendor then
			return ahNet, "ah", ahNet
		end
		return vendor, "vendor", ahNet
	elseif ahNet then
		return ahNet, "ah", ahNet
	elseif vendor then
		return vendor, "vendor", nil
	end
	return nil, nil, nil
end

function Value:Init()
	self.frame = CreateFrame("Frame")
	ns.Compat.SafeRegister(self.frame, "GET_ITEM_INFO_RECEIVED")
	self.frame:SetScript("OnEvent", function(_, _, itemID)
		if pendingVendor[itemID] then
			pendingVendor[itemID] = nil
			self:Vendor(itemID)
		end
		if pendingNames[itemID] then
			pendingNames[itemID] = nil
			self:RememberName(itemID)
		end
	end)
end

-- Vendor sell price per unit, cached in saved data because item info loads asynchronously.
-- Returns price (0 = cannot be vendored), bindType.
function Value:Vendor(itemID)
	if not itemID then
		return nil
	end
	local g = ns.DB.global
	local cached = g.vendor[itemID]
	if cached then
		local price, bind = string.match(cached, "^(%d+):?(%d*)$")
		return tonumber(price), tonumber(bind)
	end
	local name, _, _, _, _, _, _, _, _, _, sellPrice, _, _, bindType = C_Item.GetItemInfo(itemID)
	if name then
		g.vendor[itemID] = (sellPrice or 0) .. ":" .. (bindType or 0)
		return sellPrice or 0, bindType
	end
	if not pendingVendor[itemID] then
		pendingVendor[itemID] = true
		if C_Item.RequestLoadItemDataByID then
			C_Item.RequestLoadItemDataByID(itemID)
		end
	end
	return nil
end

-- Gross AH unit price per the configured source, plus age in seconds.
function Value:AHGross(itemID)
	local p = ns.PriceDB:Get(itemID)
	if not p then
		return nil
	end
	local source = ns.DB.profile.pricing.source
	local price = p.market
	if source == "min" then
		price = p.min
	elseif source == "avg3" then
		price = ns.PriceDB:Averages(itemID) or p.market
	end
	return price, time() - p.seen, p
end

-- value, source ("ah"|"vendor"|nil), ahNet, vendor, ageSeconds
function Value:Get(itemID)
	local vendor, bind = self:Vendor(itemID)
	if vendor == 0 then
		vendor = nil
	end
	local bound = bind == 1 -- BoP items can't be sold on the AH
	local gross, age = self:AHGross(itemID)
	local value, source, ahNet = Value.Pick(gross, vendor, ns.DB.profile.pricing.ahCut, bound)
	return value, source, ahNet, vendor, age
end

-- Pure (unit-tested): an item that can never be worth anything: no vendor price, bound
-- (bind on pickup = 1, quest = 4) and no auction data. Unknown vendor price (nil) is not worthless.
function Value.IsWorthless(vendor, bind, hasAH)
	return vendor == 0 and (bind == 1 or bind == 4) and not hasAH
end

function Value:Worthless(itemID)
	local vendor, bind = self:Vendor(itemID)
	return Value.IsWorthless(vendor, bind, ns.PriceDB:Get(itemID) ~= nil)
end

-- Sale mail only names the item. The game resolves a name only for items it has loaded, so names
-- are remembered when an item is posted (it is in the bags then) and looked up here.
function Value:RememberName(itemID)
	if not itemID then
		return
	end
	local name = C_Item.GetItemNameByID(itemID)
	if name then
		ns.DB.global.itemNames[name] = itemID
	else
		C_Item.RequestLoadItemDataByID(itemID)
		pendingNames[itemID] = true
	end
end

function Value:ItemIDByName(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return ns.DB.global.itemNames[name] or C_Item.GetItemInfoInstant(name)
end

-- Age as a short string: "12m", "3h", "2d".
function Value.Age(seconds)
	if not seconds then
		return "never"
	end
	if seconds < 3600 then
		return math.max(1, math.floor(seconds / 60)) .. "m"
	elseif seconds < 86400 then
		return math.floor(seconds / 3600) .. "h"
	end
	return math.floor(seconds / 86400) .. "d"
end
