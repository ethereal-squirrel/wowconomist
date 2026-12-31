-- Pricing rules. A rule turns a reference price (the item's AH market value) and the
-- live competition into a post price. Prices are per unit, in copper.
--   min, normal, max: fractions of the reference price (0.8 = 80%)
--   undercut: copper below the cheapest competing listing
--   duration: 1 / 2 / 3 = 2 / 8 / 24 hours on Forever
--   belowMin: "skip" | "min" | "normal" when the competition is below your minimum
--   postCap: most units (commodities) or auctions (items) to post per run; 0 = all
local _, ns = ...

local Rules = {}
ns.Rules = Rules

Rules.DURATIONS = { { 1, "2 hours" }, { 2, "8 hours" }, { 3, "24 hours" } }
Rules.BELOW_MIN = { { "skip", "Don't post" }, { "min", "Post at minimum" }, { "normal", "Post at normal" } }

-- Pure (unit-tested). Returns unitPrice or nil, and a short reason.
--  ref: reference price per unit (nil when unknown)
--  vendor: vendor sell price per unit (nil/0 if none); cut: AH cut fraction
--  listings: live listings, cheapest first, { unit, qty, own }
function Rules.Price(rule, ref, vendor, cut, listings)
	-- Never post where selling to a vendor would pay more after the AH cut.
	local floor = 0
	if vendor and vendor > 0 then
		floor = math.ceil(vendor / (1 - (cut or 0)))
	end
	local lowestOther, lowestOwn
	for _, l in ipairs(listings or {}) do
		if l.own then
			lowestOwn = lowestOwn or l.unit
		else
			lowestOther = lowestOther or l.unit
		end
	end
	if not ref then
		-- No market history: follow the competition, or give up.
		if lowestOther then
			ref = lowestOther
		elseif lowestOwn then
			return math.max(math.floor(lowestOwn), floor), "matching your listing"
		else
			return nil, "no price data"
		end
	end
	local minP = math.max(math.floor(ref * rule.min), floor, 1)
	local normalP = math.max(math.floor(ref * rule.normal), minP)
	local maxP = math.max(math.floor(ref * rule.max), normalP)

	if not lowestOther then
		return normalP, "no competition"
	end
	if lowestOwn and lowestOwn <= lowestOther then
		-- You are already the cheapest: match yourself rather than undercut.
		local p = math.min(math.max(math.floor(lowestOwn), minP), maxP)
		return p, "you are cheapest"
	end
	local target = math.floor(lowestOther) - (rule.undercut or 0)
	if target < minP then
		if rule.belowMin == "min" then
			return minP, "below minimum: posting at minimum"
		elseif rule.belowMin == "normal" then
			return normalP, "below minimum: posting at normal"
		end
		return nil, "market below your minimum"
	end
	if target > maxP then
		return maxP, "capped at maximum"
	end
	return target, "undercut"
end

-- Pure (unit-tested): is one of my listings undercut by another seller?
-- myUnit: my price per unit; listings: live listings (own flagged).
function Rules.Undercut(myUnit, listings)
	for _, l in ipairs(listings or {}) do
		if not l.own and l.unit < myUnit then
			return true, l.unit
		end
	end
	return false
end

-- Pure (unit-tested): lines explaining a post price, for the Sell view tooltip.
--  checked: listings are from a live search (false = estimate from the market price only)
function Rules.Explain(ruleName, rule, ref, vendor, cut, listings, checked, price, reason)
	local M = ns.Money
	local function m(c)
		return M.Plain(c)
	end
	local lines = { "Rule: " .. ruleName }
	local lowestOther
	for _, l in ipairs(listings or {}) do
		if not l.own then
			lowestOther = l.unit
			break
		end
	end
	lines[#lines + 1] = ref and ("Market price: " .. m(ref)) or "Market price: none yet (run a full scan)"
	if not checked then
		lines[#lines + 1] = "Lowest other seller: not checked yet (click Check prices)"
	elseif lowestOther then
		lines[#lines + 1] = "Lowest other seller: " .. m(lowestOther)
	else
		lines[#lines + 1] = "Lowest other seller: none"
	end
	local floor = 0
	if vendor and vendor > 0 then
		floor = math.ceil(vendor / (1 - (cut or 0)))
	end
	local minP
	if ref then
		minP = math.max(math.floor(ref * rule.min), floor, 1)
		local normalP = math.max(math.floor(ref * rule.normal), minP)
		local maxP = math.max(math.floor(ref * rule.max), normalP)
		lines[#lines + 1] = string.format("Your range: minimum %s, normal %s, maximum %s", m(minP), m(normalP), m(maxP))
	end
	if floor > 0 then
		lines[#lines + 1] = string.format("Never below %s: a vendor pays %s, and the AH keeps %d%%.", m(floor), m(vendor), math.floor((cut or 0) * 100 + 0.5))
	end
	local FRIENDLY = {
		["no competition"] = "nobody else is selling, so normal price",
		["you are cheapest"] = "your own auction is already the cheapest, so matching it",
		["matching your listing"] = "no market price yet, so matching your own auction",
		["below minimum: posting at minimum"] = "the competition is below your minimum, so posting at your minimum",
		["below minimum: posting at normal"] = "the competition is below your minimum, so posting at normal price",
		["capped at maximum"] = "the competition is above your maximum, so posting at your maximum",
		["undercut"] = string.format("%s below the lowest other seller", m(rule.undercut or 0)),
		["not checked yet"] = "estimate at normal price until prices are checked",
	}
	if price then
		lines[#lines + 1] = string.format("|cff33ff99Post at %s|r: %s.", m(price), FRIENDLY[reason] or reason or "")
	elseif reason == "market below your minimum" then
		lines[#lines + 1] = string.format("|cffff6060Skipped|r: the lowest other seller (%s) is below your minimum (%s).",
			lowestOther and m(lowestOther) or "?", minP and m(minP) or "?")
		lines[#lines + 1] = "To post anyway, open /wc > Selling and set \"When below minimum\" to post at minimum or normal, or lower Minimum %."
	else
		lines[#lines + 1] = "|cffff6060Skipped|r: no market price and no other sellers to follow. Run a full scan or click Check prices."
	end
	return lines
end

function Rules:Get(name)
	local rules = ns.DB.profile.selling.rules
	return rules[name] or rules.Default
end

function Rules:ForItem(itemID)
	local name = ns.DB.profile.selling.items[itemID]
	return self:Get(name or "Default"), name or "Default"
end

function Rules:Names()
	local out = {}
	for _, name in ipairs(ns.Compat.SortedKeys(ns.DB.profile.selling.rules)) do
		out[#out + 1] = { name, name }
	end
	return out
end

-- Reference price for posting: the AH market value from the price database (nil if unknown).
function Rules:Reference(itemID)
	local p = ns.PriceDB:Get(itemID)
	return p and p.market or nil
end
