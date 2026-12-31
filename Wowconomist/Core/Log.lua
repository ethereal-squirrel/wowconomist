-- Small persistent error/debug log, viewable with /wc debug.
local _, ns = ...

local Log = {}
ns.Log = Log

local MAX = 100

local function store()
	local db = ns.WC and ns.WC.db
	if not db then
		return nil
	end
	db.global.log = db.global.log or {}
	return db.global.log
end

function Log:Add(level, label, msg)
	local s = store()
	if not s then
		return
	end
	table.insert(s, 1, string.format("%s [%s] %s: %s", date("%m-%d %H:%M:%S"), level, tostring(label), tostring(msg)))
	while #s > MAX do
		table.remove(s)
	end
end

function Log:Error(label, msg)
	self:Add("ERR", label, msg)
end

function Log:Info(label, msg)
	self:Add("INF", label, msg)
end

function Log:Lines()
	return store() or {}
end
