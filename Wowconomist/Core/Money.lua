-- Copper formatting.
local _, ns = ...

local Money = {}
ns.Money = Money

local GOLD, SILVER, COPPER = "|cffffd700g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"

-- Plain text "12g 3s 4c" (no colour codes), for copy/paste and exports.
function Money.Plain(copper)
	if type(copper) ~= "number" then
		return "-"
	end
	local neg = copper < 0
	copper = math.floor(math.abs(copper) + 0.5)
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = copper % 100
	local out
	if g > 0 then
		out = string.format("%dg %ds %dc", g, s, c)
	elseif s > 0 then
		out = string.format("%ds %dc", s, c)
	else
		out = string.format("%dc", c)
	end
	return neg and ("-" .. out) or out
end

-- Coloured compact form "12g 3s 4c" with gold/silver/copper colouring; drops zero parts below gold.
function Money.Format(copper, opts)
	if type(copper) ~= "number" then
		return "|cff808080-|r"
	end
	local neg = copper < 0
	copper = math.floor(math.abs(copper) + 0.5)
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = copper % 100
	-- short: drop copper when there is gold, and silver too from 100g up.
	local short = type(opts) == "table" and opts.short -- ignore stray extra return values passed as opts
	local parts = {}
	if g > 0 then
		parts[#parts + 1] = Money.Thousands(g) .. GOLD
		if not (short and g >= 100) then
			parts[#parts + 1] = s .. SILVER
		end
		if not short then
			parts[#parts + 1] = c .. COPPER
		end
	elseif s > 0 then
		parts[#parts + 1] = s .. SILVER
		parts[#parts + 1] = c .. COPPER
	else
		parts[#parts + 1] = c .. COPPER
	end
	local out = table.concat(parts, " ")
	return neg and ("|cffff6060-|r" .. out) or out
end

-- Parse "12g 3s 4c", "12g", "1.5g", "350s", "12345" (copper) into copper. Returns nil if unreadable.
function Money.Parse(text)
	if type(text) ~= "string" then
		return nil
	end
	text = text:lower():gsub(",", ""):gsub("%s+", "")
	if text == "" then
		return nil
	end
	if text:match("^%d+$") then
		return tonumber(text)
	end
	local total, any = 0, false
	local rest = text:gsub("([%d%.]+)([gsc])", function(num, unit)
		local n = tonumber(num)
		if n then
			total = total + n * (unit == "g" and 10000 or unit == "s" and 100 or 1)
			any = true
		end
		return ""
	end)
	if not any or rest ~= "" then
		return nil
	end
	return math.floor(total + 0.5)
end

function Money.Thousands(n)
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end
