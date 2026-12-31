-- Savings goals: a target amount of gold (or net worth) for one character or the whole account,
-- with progress and an estimated date from how fast it has grown over the last two weeks.
--   global.goals = { { id, name, target = copper, char = key or "" (account), measure = "gold"|"worth" }, ... }
local _, ns = ...

local Goals = {}
ns.Goals = Goals

Goals.RATE_DAYS = 14

-- ------------------------------------------------------------------ pure helpers (unit-tested)
function Goals.Progress(current, target)
	if not target or target <= 0 then
		return 1
	end
	return math.max(0, math.min(1, (current or 0) / target))
end

-- Growth per day from a sampled series { {t, copper}, ... }: nil with under a day of data.
function Goals.RatePerDay(points)
	local first, last = points[1], points[#points]
	if not first or not last or last[1] - first[1] < 86400 then
		return nil
	end
	return (last[2] - first[2]) / ((last[1] - first[1]) / 86400)
end

-- Seconds until current reaches target at perDay: 0 when reached, nil when it never will.
function Goals.SecondsLeft(current, target, perDay)
	if current >= target then
		return 0
	end
	if not perDay or perDay <= 0 then
		return nil
	end
	return math.ceil((target - current) / perDay * 86400)
end

-- ------------------------------------------------------------------ data
function Goals:List()
	local g = ns.DB.global
	g.goals = g.goals or {}
	return g.goals
end

function Goals:Add(name, target, char, measure)
	local list = self:List()
	local id = time()
	for _, goal in ipairs(list) do
		if goal.id >= id then
			id = goal.id + 1
		end
	end
	list[#list + 1] = { id = id, name = name, target = target, char = char or "", measure = measure or "gold" }
	ns.WC:SendMessage("WC_GOALS_UPDATED")
end

function Goals:Remove(id)
	local list = self:List()
	for i, goal in ipairs(list) do
		if goal.id == id then
			table.remove(list, i)
			break
		end
	end
	ns.WC:SendMessage("WC_GOALS_UPDATED")
end

-- Current amount for a goal.
function Goals:Current(goal)
	local charKey = goal.char ~= "" and goal.char or nil
	if goal.measure == "worth" then
		return ns.Inventory:Worth(charKey).total
	end
	local total = 0
	for key, c in pairs(ns.DB:AllChars()) do
		if not charKey or key == charKey then
			total = total + (c.money or 0)
		end
	end
	return total
end

-- { current, progress, perDay, secondsLeft } for a goal.
function Goals:Status(goal)
	local charKey = goal.char ~= "" and goal.char or nil
	local now = time()
	local field = goal.measure == "worth" and "worth" or "gold"
	-- Hourly samples, so a day and a bit of history is enough for an estimate.
	local points = ns.Ledger:Series(field, now - Goals.RATE_DAYS * 86400, now, Goals.RATE_DAYS * 24 + 1, charKey)
	local current = self:Current(goal)
	local perDay = Goals.RatePerDay(points)
	return {
		current = current,
		progress = Goals.Progress(current, goal.target),
		perDay = perDay,
		secondsLeft = Goals.SecondsLeft(current, goal.target, perDay),
	}
end

-- "Reached", "about 12 days (Jan 14)", or why there is no estimate.
function Goals.EtaText(status)
	local L = ns.L
	if status.secondsLeft == 0 then
		return L["Reached"]
	elseif not status.perDay then
		return L["Not enough history yet"]
	elseif not status.secondsLeft then
		return L["Not growing over the last two weeks"]
	end
	local days = status.secondsLeft / 86400
	local when = date("%b %d", time() + status.secondsLeft)
	if days < 1 then
		return string.format(L["under a day (%s)"], when)
	end
	return string.format(L["about %d days (%s)"], math.ceil(days), when)
end
