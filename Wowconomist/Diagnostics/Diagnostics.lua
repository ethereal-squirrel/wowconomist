-- Diagnostics: the API selftest kept as a support tool, plus a summary of Wowconomist's own data.
local _, ns = ...
local Report = ns.Report

local Diagnostics = {}
ns.Diagnostics = Diagnostics

local function count(t)
	local n = 0
	for _ in pairs(t or {}) do
		n = n + 1
	end
	return n
end

local function dataSummary()
	local S = "Wowconomist data"
	Report:ResetSection(S)
	local realm = ns.DB:Realm()
	Report:Set(S, "Price scope", Report.INFO, ns.DB:ScopeKey())
	Report:Set(S, "Items priced", Report.INFO, tostring(ns.PriceDB:Count()))
	Report:Set(S, "Last full scan", Report.INFO,
		realm.lastFullScan and realm.lastFullScan > 0 and date("%Y-%m-%d %H:%M", realm.lastFullScan) or "never")
	Report:Set(S, "Vendor prices cached", Report.INFO, tostring(count(ns.DB.global.vendor)))
	for key, c in pairs(ns.DB:AllChars()) do
		Report:Set(S, "Character " .. key, Report.INFO, string.format(
			"gold points %d, ledger rows %d (+%d daily), earnings rows %d (+%d daily)",
			#(c.gold or {}), #(c.ledger or {}), #(c.ledgerDaily or {}), #(c.earnings or {}), #(c.earnDaily or {})))
	end
	Report:Set(S, "Saved sessions", Report.INFO, tostring(#ns.DB.global.sessions))
	Report:Set(S, "Errors logged", #ns.DB.global.log > 0 and Report.WARN or Report.OK, tostring(#ns.DB.global.log))
end

function Diagnostics:Run()
	ns.Static:Run()
	dataSummary()
	Report:Snapshot()
end

function Diagnostics:Selftest()
	self:Run()
	local c = Report:Counts()
	ns.WC:Print(string.format("Selftest: OK %d, missing %d, failed %d, warnings %d. Opening the report.",
		c.OK or 0, c.MISSING or 0, c.FAIL or 0, c.WARN or 0))
	ns.ReportFrame:Show()
end

function Diagnostics:ShowReport()
	ns.ReportFrame:Show()
end
