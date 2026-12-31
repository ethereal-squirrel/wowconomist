-- Compatibility helpers: feature detection, safe event registration, secret-value guards,
-- Forever identity rules (no realms, "First Last" names) and frame-budgeted loops.
local _, ns = ...

local Compat = {}
ns.Compat = Compat

-- Resolve a dotted path such as "C_AuctionHouse.ReplicateItems" against _G.
function Compat.Resolve(path)
	local t = _G
	for part in string.gmatch(path, "[^%.]+") do
		if type(t) ~= "table" then
			return nil
		end
		t = t[part]
	end
	return t
end

-- True when the value is a Midnight-style "secret" value that addon code may not inspect.
function Compat.IsSecret(v)
	local f = _G.issecretvalue
	if f then
		local ok, res = pcall(f, v)
		return ok and res or false
	end
	return false
end

-- tostring that never touches a secret value.
function Compat.S(v)
	if Compat.IsSecret(v) then
		return "<secret>"
	end
	return tostring(v)
end

-- Register an event without throwing on unknown events (unknown events raise errors on Forever).
function Compat.SafeRegister(frame, event)
	local ok, err = pcall(frame.RegisterEvent, frame, event)
	if not ok then
		return false, tostring(err)
	end
	return true
end

-- Run fn, printing (not throwing) any error. Errors in slash commands otherwise leave the chat box stuck.
function Compat.SafeCall(label, fn, ...)
	local args = { ... }
	local n = select("#", ...)
	local ok, err = xpcall(function()
		return fn(unpack(args, 1, n))
	end, function(e)
		return tostring(e) .. "\n" .. (debugstack and debugstack(2, 4, 0) or "")
	end)
	if not ok then
		print("|cff33ff99Wowconomist|r |cffff4444error in " .. label .. ":|r " .. err)
		if ns.Log then
			ns.Log:Error(label, err)
		end
	end
	return ok
end

-- Realm name, or "" when the client has no realms. On Forever both realm functions return ""
-- and characters have first + last names (UnitFullName's 2nd value is the SURNAME, not a realm).
function Compat.RealmName()
	local r = GetNormalizedRealmName and GetNormalizedRealmName()
	if not r or r == "" then
		r = (GetRealmName() or ""):gsub("[%s%-]", "")
	end
	return r or ""
end

-- Price scope key: realm + faction where realms exist. Forever has no realms but separate auction
-- houses per server type, so it is "Forever-<type>-<faction>" ("Forever-<faction>" until the type is known).
function Compat.ScopeKey(serverType)
	local faction = tostring(UnitFactionGroup("player"))
	local realm = Compat.RealmName()
	if realm ~= "" then
		return realm .. "-" .. faction
	end
	if serverType then
		return "Forever-" .. serverType .. "-" .. faction
	end
	return "Forever-" .. faction
end

-- Server id from the player GUID ("Player-<serverId>-<hex>"), or nil.
function Compat.ServerID()
	local guid = UnitGUID("player")
	if not guid or Compat.IsSecret(guid) then
		return nil
	end
	return string.match(guid, "^Player%-(%d+)%-")
end

-- "First Last" on Forever; "Name" elsewhere.
function Compat.PlayerFullName()
	local first, second = UnitFullName("player")
	if Compat.RealmName() == "" and second and second ~= "" then
		return first .. " " .. second
	end
	return first
end

-- Unique key for this character in saved data.
function Compat.CharKey()
	local realm = Compat.RealmName()
	local name = Compat.PlayerFullName() or "?"
	return realm ~= "" and (name .. "-" .. realm) or name
end

-- Sorted keys of a table, for stable output.
function Compat.SortedKeys(t)
	local keys = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	return keys
end

-- Reverse-lookup an Enum value's name, e.g. Enum.PlayerInteractionType.
function Compat.EnumName(enumTable, value)
	if type(enumTable) ~= "table" then
		return tostring(value)
	end
	for k, v in pairs(enumTable) do
		if v == value then
			return k
		end
	end
	return tostring(value)
end

-- Extract an itemID from a link or a plain number string.
function Compat.ItemIDFrom(text)
	if not text then
		return nil
	end
	return tonumber(string.match(text, "item:(%d+)")) or tonumber(string.match(text, "^%s*(%d+)%s*$"))
end

-- Day number used for history and roll-ups (UTC days since epoch).
function Compat.Day(ts)
	return math.floor((ts or time()) / 86400)
end

-- Run step(i) for i = from..to in frame-budgeted chunks so the client never hitches; done() at the end.
function Compat.Budgeted(from, to, step, done, budgetMs)
	budgetMs = budgetMs or 8
	local i = from
	local function tick()
		local start = debugprofilestop()
		while i <= to do
			step(i)
			i = i + 1
			if debugprofilestop() - start > budgetMs then
				C_Timer.After(0, tick)
				return
			end
		end
		if done then
			done()
		end
	end
	tick()
end
