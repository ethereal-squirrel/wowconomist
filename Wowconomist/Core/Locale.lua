-- Translation hook. Text shown to players goes through ns.L["English text"]. With no translation the
-- English text itself is returned, so English needs no table. A translation file registers a table:
--   ns.Locale:Register("deDE", { ["Full scan"] = "Vollständiger Scan", ... })
-- Only the table for the client's language (GetLocale) is used. Translation files go in the TOC
-- right after this one, because some text is looked up when files load.
local _, ns = ...

local Locale = {}
ns.Locale = Locale

local strings = {}
ns.L = setmetatable({}, {
	__index = function(_, key)
		return strings[key] or key
	end,
})

function Locale:Register(locale, tbl)
	local current = GetLocale and GetLocale() or "enUS"
	if locale ~= current or type(tbl) ~= "table" then
		return
	end
	for k, v in pairs(tbl) do
		strings[k] = v
	end
end
