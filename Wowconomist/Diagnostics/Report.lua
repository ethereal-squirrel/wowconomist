-- Result store and text rendering for the diagnostics report.
-- Results persist in WowconomistDB.global.diag.results so live observations accumulate across sessions.
local _, ns = ...
local Compat = ns.Compat

local Report = {}
ns.Report = Report

Report.OK, Report.MISSING, Report.FAIL, Report.WARN, Report.INFO, Report.PENDING =
	"OK", "MISSING", "FAIL", "WARN", "INFO", "PENDING"

Report.ORDER = {
	"Environment",
	"Server type",
	"Wowconomist data",
	"Persistence",
	"Libraries",
	"API: Auction House",
	"API: Items & Bags",
	"API: Tooltips",
	"API: Trade Skills",
	"API: Mail",
	"API: Loot & Money",
	"API: Merchant",
	"API: Comms & Misc",
	"Events",
	"Live: Tooltip",
	"Live: Items",
	"Live: Interactions & Money",
	"Live: Loot",
	"Live: Mail",
	"Live: Trade Skills",
	"Live: Blocked actions",
	"Test: Full scan",
	"Test: Hardware events",
	"Test: Recipes",
	"Test: Addon comm",
	"Namespaces",
}

local COLORS = {
	OK = "33ff33",
	MISSING = "ff4444",
	FAIL = "ff4444",
	WARN = "ffcc00",
	INFO = "aaaaaa",
	PENDING = "66ccff",
}

local function store()
	return ns.DB.global.diag.results
end

function Report:ResetSection(section)
	store()[section] = {}
end

function Report:ResetAll()
	wipe(store())
end

function Report:Set(section, key, status, detail)
	local s = store()
	s[section] = s[section] or {}
	s[section][key] = { s = status, d = detail ~= nil and Compat.S(detail) or nil, t = time() }
end

function Report:Get(section, key)
	local s = store()[section]
	return s and s[key]
end

function Report:Counts()
	local counts = {}
	for _, entries in pairs(store()) do
		for _, e in pairs(entries) do
			counts[e.s] = (counts[e.s] or 0) + 1
		end
	end
	return counts
end

local function orderedSections()
	local seen, out = {}, {}
	for _, name in ipairs(Report.ORDER) do
		if store()[name] then
			out[#out + 1] = name
			seen[name] = true
		end
	end
	for _, name in ipairs(Compat.SortedKeys(store())) do
		if not seen[name] then
			out[#out + 1] = name
		end
	end
	return out
end

-- colored = true for chat/UI display; false for copy-paste text.
function Report:Text(colored)
	local lines = {}
	local version, build, date, iface = GetBuildInfo()
	lines[#lines + 1] = "Wowconomist diagnostics report"
	lines[#lines + 1] = string.format(
		"Addon %s | Client %s (%s, %s) interface %s | %s",
		ns.WC.version,
		tostring(version),
		tostring(build),
		tostring(date),
		tostring(iface),
		date and _G.date("%Y-%m-%d %H:%M") or ""
	)
	local counts = self:Counts()
	lines[#lines + 1] = string.format(
		"Totals: OK %d, MISSING %d, FAIL %d, WARN %d, PENDING %d, INFO %d",
		counts.OK or 0,
		counts.MISSING or 0,
		counts.FAIL or 0,
		counts.WARN or 0,
		counts.PENDING or 0,
		counts.INFO or 0
	)
	for _, section in ipairs(orderedSections()) do
		lines[#lines + 1] = ""
		lines[#lines + 1] = "== " .. section .. " =="
		local entries = store()[section]
		for _, key in ipairs(Compat.SortedKeys(entries)) do
			local e = entries[key]
			local status = e.s
			if colored then
				status = "|cff" .. (COLORS[e.s] or "ffffff") .. e.s .. "|r"
			end
			local line = string.format("[%s] %s", status, key)
			if e.d and e.d ~= "" then
				line = line .. ": " .. e.d
			end
			lines[#lines + 1] = line
		end
	end
	return table.concat(lines, "\n")
end

-- Persist the plain-text report so it can be read straight from the SavedVariables file.
function Report:Snapshot()
	ns.DB.global.diag.lastReport = self:Text(false)
	ns.DB.global.diag.lastReportAt = time()
end
