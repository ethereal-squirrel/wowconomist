-- Earnings tracking: everything looted, gathered, fished or rewarded, with its value.
--   char.earnings = { "ts|itemID|qty|src|mapID|unitValueAtLoot" }   (itemID 0 = gold, qty = copper)
--   char.earnDaily = { "day|itemID|qty|src|valueAtLootSum" }        older rows rolled up by Condense
local _, ns = ...
local Compat = ns.Compat

local Earnings = {}
ns.Earnings = Earnings

Earnings.SOURCES = {
	{ "mob", "Mob loot" },
	{ "skinning", "Skinning" },
	{ "mining", "Mining" },
	{ "herbalism", "Herbalism" },
	{ "fishing", "Fishing" },
	{ "object", "Chests & objects" },
	{ "container", "Opened containers" },
	{ "quest", "Quest rewards" },
	{ "gold", "Looted gold" },
	{ "processing", "Disenchant / prospect" },
	{ "other", "Other" },
}
Earnings.LABEL = {}
for _, s in ipairs(Earnings.SOURCES) do
	Earnings.LABEL[s[1]] = s[2]
end

-- Gather/processing casts by spell name (English client; other locales fall back to GUID type).
Earnings.CASTS = {
	["Skinning"] = "skinning",
	["Mining"] = "mining",
	["Herb Gathering"] = "herbalism",
	["Herbalism"] = "herbalism",
	["Fishing"] = "fishing",
	["Disenchant"] = "processing",
	["Prospecting"] = "processing",
	["Milling"] = "processing",
}
Earnings.CAST_WINDOW = 5

-- Pure source classification (unit-tested).
function Earnings.Classify(guidKind, castName, castAge)
	if castName and castAge and castAge <= Earnings.CAST_WINDOW and Earnings.CASTS[castName] then
		return Earnings.CASTS[castName]
	end
	if guidKind == "Creature" or guidKind == "Vehicle" or guidKind == "Pet" then
		return "mob"
	elseif guidKind == "GameObject" then
		return "object"
	elseif guidKind == "Item" then
		return "container"
	end
	return "other"
end

function Earnings.ParseRow(s)
	local ts, id, qty, src, map, v = string.match(s, "^(%d+)|(%d+)|(%d+)|([%w_]+)|(%d*)|(%d*)$")
	if not ts then
		return nil
	end
	return tonumber(ts), tonumber(id), tonumber(qty), src, tonumber(map), tonumber(v) or 0
end

-- ------------------------------------------------------------------ loot messages
-- Items are counted only from the game's own "You receive loot: ..." chat message, which appears
-- only when an item actually reaches your bags (including group-roll wins) and carries the exact
-- quantity. Emptied loot slots are not used: in a group a slot also empties when someone else wins.

local function toPattern(fmt)
	if type(fmt) ~= "string" then
		return nil
	end
	local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
	return "^" .. p .. "$"
end

function Earnings.LootPatterns(globals)
	globals = globals or _G
	return {
		multiple = toPattern(globals.LOOT_ITEM_SELF_MULTIPLE), -- "You receive loot: %sx%d."
		single = toPattern(globals.LOOT_ITEM_SELF), -- "You receive loot: %s."
		-- "You receive item: ..." is used for containers that hand items out directly, and also for
		-- purchases and mail; the caller only counts these right after a container was opened.
		pushedMultiple = toPattern(globals.LOOT_ITEM_PUSHED_SELF_MULTIPLE), -- "You receive item: %sx%d."
		pushed = toPattern(globals.LOOT_ITEM_PUSHED_SELF), -- "You receive item: %s."
	}
end

-- Pure (unit-tested): item link, quantity and whether it was a "You receive item" (pushed) message,
-- from a self loot message, or nil.
function Earnings.ParseLoot(msg, patterns)
	if type(msg) ~= "string" then
		return nil
	end
	if patterns.multiple then
		local link, qty = msg:match(patterns.multiple)
		if link then
			return link, tonumber(qty) or 1, false
		end
	end
	if patterns.single then
		local link = msg:match(patterns.single)
		if link then
			return link, 1, false
		end
	end
	if patterns.pushedMultiple then
		local link, qty = msg:match(patterns.pushedMultiple)
		if link then
			return link, tonumber(qty) or 1, true
		end
	end
	if patterns.pushed then
		local link = msg:match(patterns.pushed)
		if link then
			return link, 1, true
		end
	end
	return nil
end

-- ------------------------------------------------------------------ capture
local frame = CreateFrame("Frame")
local sources = {} -- itemID -> { src, t }: where items in recent loot windows came from
local SOURCE_TTL = 300 -- group rolls finish a while after the loot window closes
local lastCast
local lootPatterns
local warnedSecret = false
local openedAt -- GetTime() when a container in the bags was last opened (or last handed out an item)
local OPEN_WINDOW = 5

-- Containers that hand items out directly print "You receive item", like purchases and mail do.
-- Count those only right after you open a container, and never at a merchant or mailbox.
local function pushedFromContainer()
	if not openedAt or GetTime() - openedAt > OPEN_WINDOW then
		return false
	end
	if (_G.MerchantFrame and MerchantFrame:IsShown()) or (_G.MailFrame and MailFrame:IsShown()) then
		return false
	end
	return true
end

local function guidKind(guid)
	if not guid or Compat.IsSecret(guid) then
		return nil
	end
	return string.match(guid, "^(%a+)%-")
end

function Earnings:Enable()
	self.char = ns.DB:Char()
	lootPatterns = Earnings.LootPatterns()
	for _, ev in ipairs({ "LOOT_READY", "CHAT_MSG_LOOT", "UNIT_SPELLCAST_SUCCEEDED", "QUEST_LOOT_RECEIVED" }) do
		Compat.SafeRegister(frame, ev)
	end
	frame:SetScript("OnEvent", function(_, event, ...)
		Compat.SafeCall("earnings " .. event, self.OnEvent, self, event, ...)
	end)
	-- Opening a container from the bags goes through UseContainerItem; a post-hook only watches.
	if C_Container and C_Container.UseContainerItem then
		hooksecurefunc(C_Container, "UseContainerItem", function(bag, slot)
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.hasLoot then
				openedAt = GetTime()
			end
		end)
	end
	ns.WC:RegisterMessage("WC_MONEY", function(_, cat, delta)
		if delta > 0 and (cat == "loot_gold" or cat == "quest") then
			self:Record(0, delta, cat == "quest" and "quest" or "gold", 1)
		end
	end)
end

function Earnings:OnEvent(event, a1, a2, a3)
	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if a1 == "player" and not Compat.IsSecret(a3) then
			lastCast = { name = C_Spell.GetSpellName(a3), t = GetTime() }
		end
	elseif event == "LOOT_READY" then
		-- Only note where each item comes from; counting happens on "You receive loot".
		local castName, castAge = lastCast and lastCast.name, lastCast and (GetTime() - lastCast.t)
		local now = GetTime()
		for slot = 1, GetNumLootItems() do
			if GetLootSlotType(slot) == Enum.LootSlotType.Item then
				local link = GetLootSlotLink(slot)
				local itemID = link and not Compat.IsSecret(link) and Compat.ItemIDFrom(link)
				if itemID then
					sources[itemID] = { src = Earnings.Classify(guidKind((GetLootSourceInfo(slot))), castName, castAge), t = now }
				end
			end
		end
	elseif event == "CHAT_MSG_LOOT" then
		if Compat.IsSecret(a1) then
			if not warnedSecret then
				warnedSecret = true
				ns.Log:Info("earnings", "loot messages are hidden from addons here; loot is not counted")
			end
			return
		end
		local link, qty, pushed = Earnings.ParseLoot(a1, lootPatterns)
		local itemID = link and Compat.ItemIDFrom(link)
		if itemID and pushed then
			if pushedFromContainer() then
				openedAt = GetTime() -- containers can hand out several items over a few seconds
				self:Record(itemID, qty, "container")
			end
		elseif itemID then
			local s = sources[itemID]
			local src = (s and GetTime() - s.t <= SOURCE_TTL) and s.src or "other"
			self:Record(itemID, qty, src)
		end
	elseif event == "QUEST_LOOT_RECEIVED" then
		local itemID = Compat.ItemIDFrom(a2)
		if itemID and a3 then
			self:Record(itemID, a3, "quest")
		end
	end
end

function Earnings:Record(itemID, qty, src, unitValue)
	if itemID ~= 0 and ns.Value:Worthless(itemID) then
		return -- bound, no vendor price, no auction price: never worth anything (e.g. quest items)
	end
	if not unitValue then
		if itemID == 0 then
			unitValue = 1
		else
			unitValue = ns.Value:Get(itemID) or 0
		end
	end
	local mapID = C_Map.GetBestMapForUnit("player") or ""
	local rows = self.char.earnings
	rows[#rows + 1] = string.format("%d|%d|%d|%s|%s|%d", time(), itemID, qty, src, mapID, unitValue or 0)
	ns.Sessions:OnEarn(itemID, qty, src, unitValue or 0)
	ns.WC:SendMessage("WC_EARNED", itemID, qty, src)
end

-- ------------------------------------------------------------------ queries
local function charsFor(charKey)
	local all = ns.DB:AllChars()
	if charKey then
		return { [charKey] = all[charKey] }
	end
	return all
end

-- Value of qty units: today's price or the value recorded at loot time.
function Earnings:UnitValue(itemID, atLoot, cache)
	if itemID == 0 then
		return 1
	end
	if ns.DB.profile.earnings.valueMode == "atLoot" then
		return atLoot or 0
	end
	local v = cache[itemID]
	if v == nil then
		v = ns.Value:Get(itemID) or false
		cache[itemID] = v
	end
	return v or 0, v == false
end

-- Totals in [from, to]. Returns { total, gold, items = {itemID = {qty, value}}, sources = {src = value}, unpriced = n }
function Earnings:Summary(from, to, charKey)
	local out = { total = 0, gold = 0, items = {}, sources = {}, unpriced = 0 }
	local excl = ns.DB.profile.earnings.excludeProcessing
	local cache, worthless = {}, {}
	local function add(itemID, qty, src, atLootTotal, perUnit)
		if excl and src == "processing" then
			return
		end
		local value
		if itemID == 0 then
			value = qty
			out.gold = out.gold + qty
		else
			if worthless[itemID] == nil then
				worthless[itemID] = ns.Value:Worthless(itemID)
			end
			if worthless[itemID] then
				return -- recorded before such items were left out
			end
			local unit, unpriced = self:UnitValue(itemID, perUnit, cache)
			if ns.DB.profile.earnings.valueMode == "atLoot" then
				value = atLootTotal
			else
				value = unit * qty
			end
			local it = out.items[itemID]
			if not it then
				it = { qty = 0, value = 0 }
				out.items[itemID] = it
				if unpriced then
					out.unpriced = out.unpriced + 1
				end
			end
			it.qty = it.qty + qty
			it.value = it.value + value
		end
		out.total = out.total + value
		out.sources[src] = (out.sources[src] or 0) + value
	end
	for _, c in pairs(charsFor(charKey)) do
		for _, s in ipairs(c.earnings or {}) do
			local ts, id, qty, src, _, v = Earnings.ParseRow(s)
			if ts and ts >= from and ts <= to then
				add(id, qty, src, v * qty, v)
			end
		end
		for _, s in ipairs(c.earnDaily or {}) do
			local day, id, qty, src, vsum = string.match(s, "^(%d+)|(%d+)|(%d+)|([%w_]+)|(%d+)$")
			local ts = day and tonumber(day) * 86400
			if ts and ts >= from and ts <= to then
				qty, vsum = tonumber(qty), tonumber(vsum)
				add(tonumber(id), qty, src, vsum, qty > 0 and vsum / qty or 0)
			end
		end
	end
	return out
end
