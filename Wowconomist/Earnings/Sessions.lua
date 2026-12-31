-- Farming sessions: Start / Pause / Stop, live totals, saved history.
-- The active session survives /reload (stored in saved data) and only counts loot of the character that started it.
local _, ns = ...
local Compat = ns.Compat

local Sessions = {}
ns.Sessions = Sessions

Sessions.MAX_SAVED = 200

local function g()
	return ns.DB.global
end

function Sessions:Active()
	local s = g().activeSession
	if s and s.char == Compat.CharKey() then
		return s
	end
	return nil
end

function Sessions:Start(name)
	if self:Active() then
		ns.WC:Print("A session is already running. Stop it first.")
		return
	end
	local now = time()
	g().activeSession = {
		id = now,
		name = name or ("Session " .. date("%b %d %H:%M", now)),
		char = Compat.CharKey(),
		zone = GetZoneText and GetZoneText() or nil,
		start = now,
		pausedSecs = 0,
		gold = 0,
		items = {}, -- itemID -> { qty, atLoot (total value at loot) }
		sources = {}, -- src -> value at loot
	}
	ns.WC:Print("Session started: " .. g().activeSession.name)
	ns.WC:SendMessage("WC_SESSION_CHANGED")
end

function Sessions:TogglePause()
	local s = self:Active()
	if not s then
		return
	end
	if s.pausedAt then
		s.pausedSecs = s.pausedSecs + (time() - s.pausedAt)
		s.pausedAt = nil
	else
		s.pausedAt = time()
	end
	ns.WC:SendMessage("WC_SESSION_CHANGED")
end

function Sessions:Stop()
	local s = self:Active()
	if not s then
		ns.WC:Print("No session running.")
		return
	end
	if s.pausedAt then
		s.pausedSecs = s.pausedSecs + (time() - s.pausedAt)
		s.pausedAt = nil
	end
	s.stop = time()
	local list = g().sessions
	table.insert(list, 1, s)
	while #list > Sessions.MAX_SAVED do
		table.remove(list)
	end
	g().activeSession = nil
	local t = self:Totals(s)
	ns.WC:Print(string.format("Session '%s' saved: %s in %s (%s/hour).",
		s.name, ns.Money.Format(t.total), Sessions.Duration(t.elapsed), ns.Money.Format(t.perHour)))
	ns.WC:SendMessage("WC_SESSION_CHANGED")
end

function Sessions:OnEarn(itemID, qty, src, unitValue)
	local s = self:Active()
	if not s or s.pausedAt then
		return
	end
	if src == "processing" and ns.DB.profile.earnings.excludeProcessing then
		return
	end
	if itemID == 0 then
		s.gold = s.gold + qty
	else
		local it = s.items[itemID]
		if not it then
			it = { 0, 0 }
			s.items[itemID] = it
		end
		it[1] = it[1] + qty
		it[2] = it[2] + qty * (unitValue or 0)
	end
	s.sources[src] = (s.sources[src] or 0) + (itemID == 0 and qty or qty * (unitValue or 0))
end

-- Pure elapsed-time rule (unit-tested): wall time minus paused time.
function Sessions.Elapsed(s, now)
	local stop = s.stop or now
	local paused = s.pausedSecs or 0
	if s.pausedAt then
		paused = paused + (now - s.pausedAt)
	end
	return math.max(0, stop - s.start - paused)
end

function Sessions.Duration(secs)
	secs = math.floor(secs or 0)
	return string.format("%d:%02d:%02d", math.floor(secs / 3600), math.floor(secs % 3600 / 60), secs % 60)
end

-- { total, gold, elapsed, perHour, top = { {itemID, qty, value}, ... } } using the configured value mode.
function Sessions:Totals(s, now)
	now = now or time()
	local atLoot = ns.DB.profile.earnings.valueMode == "atLoot"
	local total, top = s.gold, {}
	for itemID, it in pairs(s.items) do
		local value = atLoot and it[2] or (ns.Value:Get(itemID) or 0) * it[1]
		total = total + value
		if value > 0 then -- 0c items (not priced yet) stay out of the list
			top[#top + 1] = { itemID, it[1], value }
		end
	end
	table.sort(top, function(a, b)
		return a[3] > b[3]
	end)
	local elapsed = Sessions.Elapsed(s, now)
	local perHour = elapsed > 0 and math.floor(total / elapsed * 3600) or 0
	return { total = total, gold = s.gold, elapsed = elapsed, perHour = perHour, top = top }
end
