-- Pure daily price history (no WoW API).
-- Serialized as "day:value:n,day:value:n,..." oldest first. n = number of scans merged into that day.
local _, ns = ...

local History = {}
ns.History = History

History.KEEP_DAILY = 90 -- days kept at daily resolution; older points become weekly
History.CONDENSE_AT = 120 -- condense once a series has this many points

function History.Parse(s)
	local out = {}
	if not s or s == "" then
		return out
	end
	for d, v, n in string.gmatch(s, "(%d+):(%d+):?(%d*)") do
		out[#out + 1] = { tonumber(d), tonumber(v), tonumber(n) or 1 }
	end
	return out
end

function History.Serialize(points)
	local parts = {}
	for i, p in ipairs(points) do
		parts[i] = p[1] .. ":" .. p[2] .. ":" .. p[3]
	end
	return table.concat(parts, ",")
end

-- Merge one observation into the series. Same day -> running mean; new day -> append.
function History.Add(points, day, value)
	local last = points[#points]
	if last and last[1] == day then
		local n = last[3]
		last[2] = math.floor((last[2] * n + value) / (n + 1) + 0.5)
		last[3] = n + 1
	elseif last and last[1] > day then
		return points -- ignore out-of-order observations
	else
		points[#points + 1] = { day, value, 1 }
	end
	return points
end

-- Mean of daily values within the last `days` days (inclusive of today). nil when empty.
function History.Average(points, today, days)
	local sum, n = 0, 0
	for i = #points, 1, -1 do
		local p = points[i]
		if p[1] <= today - days then
			break
		end
		sum = sum + p[2]
		n = n + 1
	end
	return n > 0 and math.floor(sum / n + 0.5) or nil
end

-- Points older than KEEP_DAILY days are merged into weekly points (week = floor(day / 7)).
function History.Condense(points, today)
	if #points < History.CONDENSE_AT then
		return points
	end
	local cutoff = today - History.KEEP_DAILY
	local out, week = {}, nil
	for _, p in ipairs(points) do
		if p[1] < cutoff then
			local w = math.floor(p[1] / 7)
			if week and week.w == w then
				week.sum = week.sum + p[2] * p[3]
				week.n = week.n + p[3]
			else
				if week then
					out[#out + 1] = { week.w * 7, math.floor(week.sum / week.n + 0.5), week.n }
				end
				week = { w = w, sum = p[2] * p[3], n = p[3] }
			end
		else
			if week then
				out[#out + 1] = { week.w * 7, math.floor(week.sum / week.n + 0.5), week.n }
				week = nil
			end
			out[#out + 1] = p
		end
	end
	if week then
		out[#out + 1] = { week.w * 7, math.floor(week.sum / week.n + 0.5), week.n }
	end
	return out
end
