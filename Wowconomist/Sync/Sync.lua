-- Price sharing between guild members who use Wowconomist.
-- Everyone says how fresh their prices are (HELLO). Someone with older prices asks the freshest
-- member for what is newer (PULL), and that member sends it to the guild channel in compressed
-- parts (DATA). Everyone in the guild keeps any price that is newer than their own, so one answer
-- updates the whole guild. A price more than 5x away from the local one is ignored, so one bad
-- scan cannot spread. Nothing is sent in instances or combat (the game does not allow it there).
-- Messages: "H~scope~fresh~me", "P~scope~since~to~me", "D~scope~from~fresh~part~parts~payload".
-- Only members on the same server type and faction (the same price scope) use each other's prices.
local _, ns = ...
local Compat = ns.Compat

local Sync = {}
ns.Sync = Sync

Sync.PREFIX = "WCv1"
Sync.CHUNK = 400 -- items per DATA part
Sync.SEND_GAP = 2 -- seconds between parts
Sync.HELLO_EVERY = 30 * 60
Sync.NEWER_BY = 10 * 60 -- only pull when someone's prices are this much fresher
Sync.QUIET = 10 * 60 -- at most one pull, and one answer, per this many seconds
Sync.MAX_AGE = 7 * 86400 -- prices older than this are not shared
Sync.MAX_RATIO = 5

-- ------------------------------------------------------------------ pure helpers (unit-tested)
-- items = { { itemID, "market,min,qty,seen" }, ... } <-> "id:market,min,qty,seen;..."
function Sync.Encode(items)
	local parts = {}
	for i, it in ipairs(items) do
		parts[i] = it[1] .. ":" .. it[2]
	end
	return table.concat(parts, ";")
end

function Sync.Decode(s)
	local out = {}
	for id, m, mn, q, seen in string.gmatch(s or "", "(%d+):(%d+),(%d+),(%d+),(%d+)") do
		out[#out + 1] = { id = tonumber(id), market = tonumber(m), min = tonumber(mn), qty = tonumber(q), seen = tonumber(seen) }
	end
	return out
end

-- Keep an incoming price? old = this client's unpacked price or nil.
function Sync.Accept(old, new, now)
	if not new.market or new.market <= 0 or not new.seen then
		return false
	end
	if new.seen > now + 3600 then
		return false -- a clock far in the future
	end
	if old then
		if new.seen <= old.seen then
			return false
		end
		if old.market > 0 and (new.market > old.market * Sync.MAX_RATIO or new.market * Sync.MAX_RATIO < old.market) then
			return false
		end
	end
	return true
end

-- Items worth sending to someone whose prices are as fresh as `since`.
function Sync.Select(prices, since, now)
	local cutoff = math.max(since or 0, now - Sync.MAX_AGE)
	local out = {}
	for id, s in pairs(prices) do
		local seen = tonumber(string.match(s, "^%d+,%d+,%d+,(%d+)"))
		if seen and seen > cutoff then
			out[#out + 1] = { id, s }
		end
	end
	table.sort(out, function(a, b)
		return a[1] < b[1]
	end)
	return out
end

-- ------------------------------------------------------------------ runtime
local deflate

local function me()
	return Compat.PlayerFullName() or "?"
end

local function paused()
	local inInstance = IsInInstance and IsInInstance()
	return inInstance or (InCombatLockdown and InCombatLockdown())
end

function Sync:Enabled()
	return ns.DB.profile.sync.enabled and IsInGuild and IsInGuild()
end

-- How fresh this client's prices are: its own last full scan or the newest one received.
function Sync:Fresh()
	local r = ns.DB:Realm()
	return math.max(r.lastFullScan or 0, r.lastShared or 0)
end

function Sync:Send(text)
	if paused() then
		return false
	end
	self:SendCommMessage(Sync.PREFIX, text, "GUILD", nil, "BULK")
	return true
end

function Sync:Hello()
	if not self:Enabled() or ns.DB:NeedsServerType() then
		return
	end
	self.lastHello = time()
	self:Send(string.format("H~%s~%d~%s", ns.DB:ScopeKey(), self:Fresh(), me()))
end

function Sync:OnComm(_, message, channel, sender)
	if channel ~= "GUILD" or not self:Enabled() or type(message) ~= "string" then
		return
	end
	local kind = message:sub(1, 2)
	local scope = ns.DB:ScopeKey()
	local now = time()
	if kind == "H~" then
		local s, fresh, from = message:match("^H~([^~]*)~(%d+)~(.+)$")
		fresh = tonumber(fresh)
		if s ~= scope or not from or from == me() then
			return
		end
		local mine = self:Fresh()
		if fresh > mine + Sync.NEWER_BY and not self.receiving and now - (self.lastPull or 0) > Sync.QUIET then
			self.lastPull = now
			self:Send(string.format("P~%s~%d~%s~%s", scope, mine, from, me()))
		elseif mine > fresh + Sync.NEWER_BY and now - (self.lastHello or 0) > 300 then
			-- Ours are fresher: say so, and they can ask.
			self:Hello()
		end
	elseif kind == "P~" then
		local s, since, to, from = message:match("^P~([^~]*)~(%d+)~([^~]*)~(.+)$")
		if s ~= scope or to ~= me() or self.sending or now - (self.lastAnswer or 0) < Sync.QUIET then
			return
		end
		self.lastAnswer = now
		self:Answer(tonumber(since), from)
	elseif kind == "D~" then
		local s, from, fresh, part, parts, payload = message:match("^D~([^~]*)~([^~]*)~(%d+)~(%d+)~(%d+)~(.*)$")
		if s ~= scope or from == me() then
			return
		end
		self:Receive(from, tonumber(fresh), tonumber(part), tonumber(parts), payload)
	end
end

function Sync:Answer(since, to)
	local items = Sync.Select(ns.DB:Realm().prices, since, time())
	if #items == 0 then
		return
	end
	local parts = math.ceil(#items / Sync.CHUNK)
	local fresh, scope = self:Fresh(), ns.DB:ScopeKey()
	self.sending = { to = to, part = 0, parts = parts, n = #items }
	ns.WC:SendMessage("WC_SYNC")
	C_Timer.NewTicker(Sync.SEND_GAP, function(t)
		local st = self.sending
		if not st then
			t:Cancel()
			return
		end
		if paused() then
			return -- wait until out of combat or the instance
		end
		st.part = st.part + 1
		local chunk = {}
		for i = (st.part - 1) * Sync.CHUNK + 1, math.min(st.part * Sync.CHUNK, #items) do
			chunk[#chunk + 1] = items[i]
		end
		local packed = deflate:EncodeForWoWAddonChannel(deflate:CompressDeflate(Sync.Encode(chunk)))
		self:Send(string.format("D~%s~%s~%d~%d~%d~%s", scope, me(), fresh, st.part, st.parts, packed))
		if st.part >= st.parts then
			t:Cancel()
			self.sending = nil
			self.lastSent = { to = to, n = st.n, at = time() }
			if to then
				ns.WC:Print(string.format(ns.L["Sent %d prices to the guild (asked for by %s)."], st.n, to))
			else
				ns.WC:Print(string.format(ns.L["Sent %d prices to the guild."], st.n))
			end
			ns.WC:SendMessage("WC_SYNC")
		end
	end)
end

function Sync:Receive(from, fresh, part, parts, payload)
	local r = self.receiving
	if not r or r.from ~= from then
		r = { from = from, fresh = fresh, got = 0, accepted = 0, parts = parts }
		self.receiving = r
	end
	r.got, r.lastAt = r.got + 1, time()
	local raw = deflate:DecompressDeflate(deflate:DecodeForWoWAddonChannel(payload) or "")
	local now = time()
	for _, it in ipairs(Sync.Decode(raw)) do
		if Sync.Accept(ns.PriceDB:Get(it.id), it, now) then
			ns.PriceDB:Set(it.id, it.market, it.min, it.qty, it.seen)
			r.accepted = r.accepted + 1
		end
	end
	if part >= parts then
		self:FinishReceive()
	elseif not r.timer then
		-- Finish anyway if the sender stops (left the game, went into an instance).
		r.timer = C_Timer.NewTicker(10, function(t)
			if self.receiving ~= r then
				t:Cancel()
			elseif time() - r.lastAt > 60 then
				t:Cancel()
				self:FinishReceive()
			end
		end)
	end
end

function Sync:FinishReceive()
	local r = self.receiving
	if not r then
		return
	end
	self.receiving = nil
	local realm = ns.DB:Realm()
	realm.lastShared = math.max(realm.lastShared or 0, r.fresh or 0)
	self.lastReceived = { from = r.from, n = r.accepted, at = time() }
	if r.accepted > 0 then
		ns.WC:Print(string.format(ns.L["Received %d newer prices from %s (guild)."], r.accepted, r.from))
		ns.WC:SendMessage("WC_PRICES_UPDATED")
	end
	ns.WC:SendMessage("WC_SYNC")
end

function Sync:StatusText()
	local L = ns.L
	if not ns.DB.profile.sync.enabled then
		return L["Guild sharing is off."]
	elseif not (IsInGuild and IsInGuild()) then
		return L["Guild sharing: not in a guild."]
	elseif self.receiving then
		return string.format(L["Guild: receiving prices from %s (%d of %d)"], self.receiving.from, self.receiving.got, self.receiving.parts)
	elseif self.sending then
		return string.format(L["Guild: sending %d prices (%d of %d)"], self.sending.n, self.sending.part, self.sending.parts)
	end
	local lines = {}
	if self.lastReceived then
		lines[#lines + 1] = string.format(L["Guild: %d newer prices from %s, %s ago"], self.lastReceived.n, self.lastReceived.from, ns.Value.Age(time() - self.lastReceived.at))
	end
	if self.lastSent then
		lines[#lines + 1] = string.format(L["Guild: sent %d prices, %s ago"], self.lastSent.n, ns.Value.Age(time() - self.lastSent.at))
	end
	if #lines > 0 then
		return table.concat(lines, ". ")
	end
	return L["Guild sharing on: nobody has sent fresher prices yet."]
end

function Sync:Enable()
	local AceComm = LibStub("AceComm-3.0", true)
	deflate = LibStub("LibDeflate", true)
	if not AceComm or not deflate then
		return
	end
	AceComm:Embed(self)
	self:RegisterComm(Sync.PREFIX, function(...)
		Compat.SafeCall("guild sync", self.OnComm, self, ...)
	end)
	C_Timer.After(30, function()
		Compat.SafeCall("guild sync", self.Hello, self)
	end)
	C_Timer.NewTicker(Sync.HELLO_EVERY, function()
		Compat.SafeCall("guild sync", self.Hello, self)
	end)
	ns.WC:RegisterMessage("WC_FULL_SCAN_DONE", function()
		C_Timer.After(5, function()
			Compat.SafeCall("guild sync", self.Hello, self)
		end)
	end)
end

-- /wc sync: status, and tell the guild how fresh our prices are.
-- Share every price from the last week with the guild now, without waiting to be asked.
-- Members keep only prices newer than their own, as with any other answer.
function Sync:Push()
	local L = ns.L
	if not self:Enabled() then
		ns.WC:Print(self:StatusText())
	elseif ns.DB:NeedsServerType() then
		ns.WC:Print(L["Pick this character's server type first."])
	elseif paused() then
		ns.WC:Print(L["Guild sharing waits until you are out of combat and out of instances."])
	elseif self.sending then
		ns.WC:Print(self:StatusText())
	else
		local n = #Sync.Select(ns.DB:Realm().prices, 0, time())
		if n == 0 then
			ns.WC:Print(L["No prices from the last 7 days to share. Run a full scan first."])
			return
		end
		self.lastAnswer = time()
		self:Answer(0, nil)
		ns.WC:Print(string.format(L["Sending %d prices to the guild in %d parts (about %d seconds)."],
			n, math.ceil(n / Sync.CHUNK), math.ceil(n / Sync.CHUNK) * Sync.SEND_GAP))
	end
end

-- /wc sync [send]
function Sync:Slash(rest)
	if (rest or ""):lower() == "send" then
		return self:Push()
	end
	ns.WC:Print(self:StatusText())
	if self:Enabled() then
		self:Hello()
	end
end
