-- Addon bootstrap, module start-up and slash commands.
local ADDON, ns = ...
local Compat = ns.Compat

local WC = LibStub("AceAddon-3.0"):NewAddon(ADDON, "AceConsole-3.0", "AceEvent-3.0", "AceTimer-3.0")
ns.WC = WC

local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
WC.version = (getMeta and getMeta(ADDON, "Version")) or "dev"

-- AceEvent keeps one handler per message per object, and every module registers on WC, so a later
-- registration silently replaced an earlier one (e.g. the main window's WC_MONEY handler replaced
-- Earnings'). This fans each message out to every listener instead.
local listeners = {}
local aceRegisterMessage = WC.RegisterMessage
function WC:RegisterMessage(message, fn)
	if type(fn) ~= "function" then
		return aceRegisterMessage(self, message, fn)
	end
	local list = listeners[message]
	if not list then
		list = {}
		listeners[message] = list
		aceRegisterMessage(self, message, function(msg, ...)
			for _, f in ipairs(list) do
				Compat.SafeCall(msg, f, msg, ...)
			end
		end)
	end
	list[#list + 1] = fn
end

function WC:Print(...)
	print("|cff33ff99Wowconomist|r:", ...)
end

-- Modules start in this order. Each may define :Init() (after DB, before login) and :Enable() (at login).
local MODULES = {
	"PriceDB", "Value", "Scanner", "Search", "ActionQueue", "Deals", "Tooltip", "Ledger", "Earnings", "Sessions",
	"Condense", "Mailbox", "Vendor", "RecipeDB", "CraftQueue", "Inventory", "Sync",
	"Skin", "ServerType", "MainFrame", "HUD", "Minimap", "AHPanel", "ProfessionPanel", "Diagnostics",
}

function WC:OnInitialize()
	ns.DB:Init()
	for _, name in ipairs(MODULES) do
		local m = ns[name]
		if m and m.Init then
			Compat.SafeCall(name .. ":Init", m.Init, m)
		end
	end
	self:RegisterChatCommand("wc", "Slash")
	self:RegisterChatCommand("wowconomist", "Slash")
end

function WC:OnEnable()
	-- Record any action the game blocks for this addon, with the function name, for /wc debug.
	local function blocked(event, addon, fn)
		if addon == ADDON then
			ns.Log:Error(event, tostring(fn))
		end
	end
	self:RegisterEvent("ADDON_ACTION_BLOCKED", blocked)
	self:RegisterEvent("ADDON_ACTION_FORBIDDEN", blocked)
	for _, name in ipairs(MODULES) do
		local m = ns[name]
		if m and m.Enable then
			Compat.SafeCall(name .. ":Enable", m.Enable, m)
		end
	end
end

local HELP = {
	"/wc - open or close the main window",
	"/wc scan - full auction house scan (at the auction house; once per 15 min)",
	"/wc session start|pause|stop [name] - farming session",
	"/wc hud - show or hide the session window",
	"/wc buy [list] - search a shopping list and queue the purchases (at the auction house)",
	"/wc action - run the next queued auction action (for a macro; a keybinding also exists)",
	"/wc vendor <item link> - mark or unmark an item for the vendor helper",
	"/wc craft - open the Crafting tab (recipe profits, queue, destroy advisor)",
	"/wc harvest - build or continue the recipe database (background, a few minutes)",
	"/wc inventory - open the Inventory tab (items and net worth across characters)",
	"/wc goals - savings goals",
	"/wc export [prices|ledger|earnings|sessions|inventory] - copy data as CSV or text",
	"/wc sync [send] - guild price sharing status; send shares your prices with the guild now",
	"/wc settings - open settings",
	"/wc selftest - capability report (diagnostics)",
	"/wc recipes [from to] - recipe data probe / harvester",
	"/wc debug - recent errors",
}

function WC:Slash(input)
	Compat.SafeCall("slash command", self.RunSlash, self, input or "")
end

function WC:RunSlash(input)
	local cmd, rest = input:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()
	if cmd == "" then
		ns.MainFrame:Toggle()
	elseif cmd == "scan" then
		ns.Scanner:StartFull()
	elseif cmd == "session" then
		local sub, name = rest:match("^(%S*)%s*(.-)$")
		sub = (sub or ""):lower()
		if sub == "start" then
			ns.Sessions:Start(name ~= "" and name or nil)
		elseif sub == "pause" then
			ns.Sessions:TogglePause()
		elseif sub == "stop" then
			ns.Sessions:Stop()
		else
			self:Print("usage: /wc session start|pause|stop [name]")
		end
	elseif cmd == "hud" then
		ns.HUD:Toggle()
	elseif cmd == "buy" then
		ns.Buying:RunList(rest ~= "" and rest or nil)
	elseif cmd == "action" then
		ns.ActionQueue:Click()
	elseif cmd == "vendor" then
		local itemID = Compat.ItemIDFrom(rest) or (rest ~= "" and C_Item.GetItemInfoInstant(rest)) or nil
		if not itemID then
			self:Print("usage: /wc vendor <item link> (Shift-click an item into the chat box)")
		else
			local marked = ns.Vendor:ToggleMark(itemID)
			self:Print((marked and "Marked " or "Unmarked ") .. (select(2, C_Item.GetItemInfo(itemID)) or ("item " .. itemID)) .. " for the vendor helper.")
		end
	elseif cmd == "craft" or cmd == "crafting" then
		ns.MainFrame:Open("Crafting")
	elseif cmd == "harvest" then
		ns.RecipeDB:Harvest(rest == "fresh")
	elseif cmd == "inventory" or cmd == "inv" then
		ns.MainFrame:Open("Inventory")
	elseif cmd == "goals" or cmd == "goal" then
		ns.GoalsFrame:Toggle()
	elseif cmd == "export" then
		ns.Export:Slash(rest)
	elseif cmd == "sync" then
		ns.Sync:Slash(rest)
	elseif cmd == "settings" or cmd == "config" then
		ns.MainFrame:Open("Settings")
	elseif cmd == "selftest" then
		ns.Diagnostics:Selftest()
	elseif cmd == "report" then
		ns.Diagnostics:ShowReport()
	elseif cmd == "recipes" then
		ns.Recipes:Run(rest)
	elseif cmd == "debug" then
		local lines = ns.Log:Lines()
		self:Print(#lines == 0 and "no errors logged" or ("last " .. math.min(#lines, 10) .. " log lines:"))
		for i = 1, math.min(#lines, 10) do
			print("  " .. lines[i])
		end
	else
		for _, line in ipairs(HELP) do
			self:Print(line)
		end
	end
end
