-- Saved data layout, defaults, migrations and scoped accessors.
local _, ns = ...
local Compat = ns.Compat

local DB = {}
ns.DB = DB

DB.SCHEMA = 2

DB.defaults = {
	profile = {
		skin = "native", -- "native" | "modern"
		tooltip = {
			enabled = true,
			market = true,
			min = true,
			avg = true,
			vendor = true,
			value = true,
			age = true,
			stack = true, -- hold Shift for stack totals
			craft = true, -- crafting cost, for items one of your characters can make
			disenchant = true, -- expected disenchant value
			disenchantDetail = false, -- list what it disenchants into, with chances
			owned = true, -- how many you have (bags and bank)
			ownedAlts = true, -- ...and on your other characters, in the mail and on the AH
			supply = false, -- how many are listed
			sparkline = false, -- price over the last 30 days as a small line
		},
		pricing = {
			source = "market", -- "market" | "avg3" | "min"
			ahCut = 0.05,
			staleDays = 7,
		},
		earnings = {
			valueMode = "current", -- "current" (today's price) | "atLoot"
			excludeProcessing = true, -- disenchant/prospect output is a conversion, not new value
		},
		minimap = { hide = false },
		hud = { shown = true, locked = false },
		-- Trading
		selling = {
			-- Pricing rules. Prices are fractions of the item's reference (AH market) value.
			-- belowMin: "skip" (don't post) | "min" (post at minimum) | "normal" (post at normal and wait).
			rules = {
				Default = {
					min = 0.8, normal = 1.0, max = 2.0, undercut = 1, duration = 3, belowMin = "skip", postCap = 0,
				},
			},
			items = {}, -- itemID -> rule name, for items ticked for posting
		},
		vendor = { items = {}, auto = false }, -- items: itemID -> true, sold with greys; auto: sell on merchant open
		shopping = { lists = {}, current = nil }, -- lists[name][itemID] = { max = copper per unit, qty = target }
		deals = { pct = 0.6, minProfit = 5000, alerts = true, sound = true, vendorFlips = true },
		safety = { spendGold = 500, overMarket = 1.5 }, -- extra confirm click above these
		-- Crafting
		crafting = {
			ownedFree = false, -- count reagents you already own as free
			profession = "", -- browser filter ("" = all)
			known = "any", -- "all" | "any" (any of my characters) | "me"
			minProfit = 0,
			sellDays = 30, -- sell-through window
			haveMats = false, -- only recipes you have the reagents for (in your bags)
		},
		sync = { enabled = true }, -- share prices with guild members who use Wowconomist
	},
	global = {
		schema = 0,
		realms = {},
		chars = {},
		serverTypes = {}, -- GUID server id -> server type, learned when a character picks its type
		itemNames = {}, -- item name -> itemID, remembered when posting so sale mail (name only) can be matched
		vendor = {}, -- itemID -> vendor sell price (copper); cached because item data loads async
		vendorBuy = {}, -- itemID -> price a merchant sells one for (copper), seen at merchants
		recipes = {}, -- recipe spell ID -> encoded schematic (Crafting/RecipeDB.lua)
		recipeHarvest = nil,
		sessions = {},
		activeSession = nil,
		harvest = {},
		diag = { results = {} },
		log = {},
	},
}

-- Ordered migrations: migrations[n] upgrades schema n-1 -> n.
local migrations = {
	[1] = function(g)
		-- Old diagnostic data: keep the recipe harvest, drop the rest.
		g.results, g.samples, g.boot, g.lastReport, g.lastReportAt, g.settings = nil, nil, nil, nil, nil, nil
	end,
	[2] = function(g)
		g.diag = g.diag or { results = {} }
	end,
}

function DB:Init()
	local WC = ns.WC
	WC.db = LibStub("AceDB-3.0"):New("WowconomistDB", self.defaults, true)
	local g = WC.db.global
	for n = (g.schema or 0) + 1, self.SCHEMA do
		if migrations[n] then
			migrations[n](g)
		end
		g.schema = n
	end
	self.global = g
	self.profile = WC.db.profile
end

-- ------------------------------------------------------------------ server type (Forever)
DB.SERVER_TYPES = { { "PvE", "PvE" }, { "PvE-RP", "PvE-RP" }, { "PvP", "PvP" }, { "PvP-RP", "PvP-RP" } }

-- Pure merge of one price scope into another (unit-tested). The newer price wins per item;
-- history is kept from the target when it has one.
function DB.MergeScope(from, to)
	for itemID, s in pairs(from.prices or {}) do
		local old = to.prices[itemID]
		local seenNew = tonumber(string.match(s, "(%d+)$")) or 0
		local seenOld = old and tonumber(string.match(old, "(%d+)$")) or -1
		if seenNew > seenOld then
			to.prices[itemID] = s
		end
	end
	for itemID, h in pairs(from.history or {}) do
		if not to.history[itemID] then
			to.history[itemID] = h
		end
	end
	to.lastFullScan = math.max(to.lastFullScan or 0, from.lastFullScan or 0)
	return to
end

-- This character's server type, or nil if not chosen yet (always nil where realms exist).
-- Known Forever server ids (the server field of player GUIDs) per region and type, from a community
-- list. US and EU accounts never share saved data, so the region is not part of the price scope.
local KNOWN_SERVERS = {
	["PvE"] = { 6794, 6796, 6797, 6921, 6923, 6925, 6929, 6931, 6933, -- US
		6841, 6855, 6937, 6939, 6941, 6945, 6947, 6949 }, -- EU
	["PvP"] = { 6798, 6800, 6801, 6922, 6924, 6926, 6930, 6932, 6934,
		6842, 6856, 6938, 6940, 6942, 6946, 6948, 6950 },
	["PvE-RP"] = { 6928, 7055 },
	["PvP-RP"] = { 6927, 6935, 6943, 6951 },
}
local knownByID = {}
for serverType, ids in pairs(KNOWN_SERVERS) do
	for _, id in ipairs(ids) do
		knownByID[id] = serverType
	end
end

-- Pure (unit-tested): server type for a GUID server id from the known list, or nil.
function DB.KnownServerType(serverID)
	return serverID and knownByID[tonumber(serverID)] or nil
end

function DB:ServerType()
	if Compat.RealmName() ~= "" then
		return nil
	end
	local c = self.global.chars[Compat.CharKey()]
	return c and c.serverType
end

function DB:NeedsServerType()
	return Compat.RealmName() == "" and self:ServerType() == nil
end

function DB:ScopeKey()
	return Compat.ScopeKey(self:ServerType())
end

-- Set this character's server type, remember it for its GUID server id, and move any prices
-- collected before the type was known ("Forever-<faction>") into the new scope.
function DB:SetServerType(serverType)
	local c = self:Char()
	c.serverType = serverType
	local sid = Compat.ServerID()
	if sid then
		self.global.serverTypes[sid] = serverType
	end
	local legacyKey = Compat.ScopeKey(nil)
	local legacy = self.global.realms[legacyKey]
	if legacy then
		DB.MergeScope(legacy, self:Realm())
		self.global.realms[legacyKey] = nil
	end
	if ns.PriceDB then
		ns.PriceDB:InvalidateCache()
	end
	ns.WC:SendMessage("WC_PRICES_UPDATED")
end

-- Price data for the current scope (Forever-<type>-<faction>).
function DB:Realm()
	local key = self:ScopeKey()
	local r = self.global.realms[key]
	if not r then
		r = { prices = {}, history = {}, lastFullScan = 0, auctionLog = {} }
		self.global.realms[key] = r
	end
	r.auctionLog = r.auctionLog or {} -- "ts|itemID|qty|result|copper": sold / expired / cancelled / posted
	return r, key
end

-- Auction outcomes for sell-through: posted / sold / expired / cancelled. Capped.
DB.AUCTION_LOG_MAX = 5000
function DB:LogAuction(itemID, qty, result, copper)
	if not itemID then
		return
	end
	local log = self:Realm().auctionLog
	log[#log + 1] = string.format("%d|%d|%d|%s|%d", time(), itemID, qty or 1, result, copper or 0)
	if #log > DB.AUCTION_LOG_MAX then
		table.remove(log, 1)
	end
	if ns.SellThrough then
		ns.SellThrough:Invalidate()
	end
end

-- This character's record.
function DB:Char()
	local key = Compat.CharKey()
	local c = self.global.chars[key]
	if not c then
		c = { gold = {}, ledger = {}, ledgerDaily = {}, earnings = {}, earnDaily = {} }
		self.global.chars[key] = c
	end
	local _, class = UnitClass("player")
	c.class = class
	c.faction = UnitFactionGroup("player")
	return c, key
end

function DB:CharKey()
	return Compat.CharKey()
end

function DB:AllChars()
	return self.global.chars
end
