-- Disenchant and destroy advisor.
-- Expected disenchant results use the Classic disenchant table (item quality and level bands). Forever
-- may differ, so the value is shown as an estimate. Weapons swap the dust and essence chances.
local _, ns = ...

local Disenchant = {}
ns.Disenchant = Disenchant

-- Material item IDs.
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local LMAGIC, GMAGIC, LASTRAL, GASTRAL = 10938, 10939, 10998, 11082
local LMYSTIC, GMYSTIC, LNETHER, GNETHER, LETERNAL, GETERNAL = 11134, 11135, 11174, 11175, 16202, 16203
local SGLIM, LGLIM, SGLOW, LGLOW, SRAD, LRAD, SBRIL, LBRIL, NEXUS = 10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725

-- Uncommon (green): { minLevel, maxLevel, dust, dustQty, essence, essenceQty, essenceChance, shard, shardChance }
local UNCOMMON = {
	{ 5, 15, STRANGE, 1.5, LMAGIC, 1.5, 0.20, nil, 0 },
	{ 16, 20, STRANGE, 2.5, GMAGIC, 1.5, 0.20, SGLIM, 0.05 },
	{ 21, 25, STRANGE, 5, LASTRAL, 1.5, 0.15, SGLIM, 0.10 },
	{ 26, 30, SOUL, 1.5, GASTRAL, 1.5, 0.20, LGLIM, 0.05 },
	{ 31, 35, SOUL, 3.5, LMYSTIC, 1.5, 0.20, SGLOW, 0.05 },
	{ 36, 40, VISION, 1.5, GMYSTIC, 1.5, 0.20, LGLOW, 0.05 },
	{ 41, 45, VISION, 3.5, LNETHER, 1.5, 0.20, SRAD, 0.05 },
	{ 46, 50, DREAM, 1.5, GNETHER, 1.5, 0.20, LRAD, 0.05 },
	{ 51, 55, DREAM, 3.5, LETERNAL, 1.5, 0.20, SBRIL, 0.05 },
	{ 56, 60, ILLUSION, 1.5, GETERNAL, 1.5, 0.20, LBRIL, 0.05 },
	{ 61, 65, ILLUSION, 3.5, GETERNAL, 2.5, 0.20, LBRIL, 0.05 },
}
-- Rare (blue): { minLevel, maxLevel, shard, nexusChance }
local RARE = {
	{ 1, 25, SGLIM, 0 }, { 26, 30, LGLIM, 0 }, { 31, 35, SGLOW, 0 }, { 36, 40, LGLOW, 0 },
	{ 41, 45, SRAD, 0 }, { 46, 50, LRAD, 0 }, { 51, 55, SBRIL, 0 }, { 56, 65, LBRIL, 0.005 },
}
-- Epic (purple): { minLevel, maxLevel, item, qty }
local EPIC = {
	{ 40, 45, SRAD, 3 }, { 46, 50, LRAD, 3 }, { 51, 55, SBRIL, 3 }, { 56, 60, NEXUS, 1 }, { 61, 94, NEXUS, 1.5 },
}

local function band(list, level)
	for _, b in ipairs(list) do
		if level >= b[1] and level <= b[2] then
			return b
		end
	end
end

-- Pure (unit-tested): expected results { {itemID, chance, qty}, ... } or nil when it can't be disenchanted.
-- quality: 2 uncommon, 3 rare, 4 epic.
function Disenchant.Expected(quality, level, isWeapon)
	if not level then
		return nil
	end
	if quality == 2 then
		local b = band(UNCOMMON, level)
		if not b then
			return nil
		end
		local essenceChance = b[7]
		local dustChance = 1 - essenceChance - b[9]
		if isWeapon then
			dustChance, essenceChance = essenceChance, dustChance
		end
		local out = { { b[3], dustChance, b[4] }, { b[5], essenceChance, b[6] } }
		if b[8] and b[9] > 0 then
			out[#out + 1] = { b[8], b[9], 1 }
		end
		return out
	elseif quality == 3 then
		local b = band(RARE, level)
		if not b then
			return nil
		end
		local out = { { b[3], 1 - b[4], 1 } }
		if b[4] > 0 then
			out[#out + 1] = { NEXUS, b[4], 1 }
		end
		return out
	elseif quality == 4 then
		local b = band(EPIC, level)
		if not b then
			return nil
		end
		return { { b[3], 1, b[4] } }
	end
	return nil
end

-- Pure: expected value from results and a price function; nil when nothing is priced.
function Disenchant.Value(results, price)
	if not results then
		return nil
	end
	local total, priced = 0, false
	for _, x in ipairs(results) do
		local p = price(x[1])
		if p then
			total = total + p * x[2] * x[3]
			priced = true
		end
	end
	return priced and math.floor(total + 0.5) or nil
end

-- Pure (unit-tested): one tooltip line per possible result, most likely first.
-- Returns { { itemID, "75%", "1-2" }, ... }; quantities are averages, shown as a range when not whole.
function Disenchant.Lines(results)
	local lines = {}
	for _, x in ipairs(results or {}) do
		local qty = x[3]
		local qtyText
		if qty == math.floor(qty) then
			qtyText = tostring(qty)
		else
			qtyText = math.floor(qty) .. "-" .. math.ceil(qty)
		end
		local pct = x[2] * 100
		local pctText = pct >= 1 and string.format("%d%%", math.floor(pct + 0.5)) or string.format("%.1f%%", pct)
		lines[#lines + 1] = { x[1], pctText, qtyText, x[2] }
	end
	table.sort(lines, function(a, b)
		return a[4] > b[4]
	end)
	return lines
end

-- Expected disenchant value of an item (what the materials sell for), plus the expected results.
function Disenchant:ForItem(itemID)
	local _, _, quality, level, _, _, _, _, _, _, _, classID = C_Item.GetItemInfo(itemID)
	if not quality or (classID ~= 2 and classID ~= 4) then
		return nil
	end
	local results = Disenchant.Expected(quality, level, classID == 2)
	return Disenchant.Value(results, function(id)
		return (ns.Value:Get(id))
	end), results
end

-- Best thing to do with one item: "disenchant" | "auction" | "vendor", with each option's value.
function Disenchant:Advise(itemID)
	local de = self:ForItem(itemID)
	local _, _, ahNet, vendor = ns.Value:Get(itemID)
	local best, bestValue = nil, 0
	if ahNet and ahNet > bestValue then
		best, bestValue = "auction", ahNet
	end
	if vendor and vendor > bestValue then
		best, bestValue = "vendor", vendor
	end
	if de and de > bestValue then
		best, bestValue = "disenchant", de
	end
	return best, { auction = ahNet, vendor = vendor, disenchant = de }
end
