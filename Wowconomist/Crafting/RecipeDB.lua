-- Recipe database: every recipe, and which of your characters know each one.
-- The client cannot list recipes nobody on the account knows, but GetRecipeSchematic answers for any
-- recipe spell ID, learned or not. A background harvest walks the spell-ID range once and stores every
-- trade skill recipe; profession windows you open top it up live. Each character's known recipes are
-- recorded so the browser can say who can craft what.
--   global.recipes[spellID] = "prof|skillLineID|outItemID|qtyMin|qtyMax|reagentID:qty;...|name"
--   global.recipeHarvest = { next, to, build, done, count, startedAt, finishedAt }
--   char.recipes[spellID] = true
local _, ns = ...
local Compat = ns.Compat

local RecipeDB = {}
ns.RecipeDB = RecipeDB

RecipeDB.HARVEST_TO = 1400000 -- Forever adds custom recipes up to about 1.3 M (Camp Tent = 1229432)

-- ------------------------------------------------------------------ encoding (pure, unit-tested)
function RecipeDB.Encode(r)
	local parts = {}
	for _, x in ipairs(r.reagents or {}) do
		parts[#parts + 1] = x[1] .. ":" .. x[2]
	end
	local name = (r.name or ""):gsub("|", "/")
	return table.concat({
		r.prof or "", r.skill or 0, r.out or 0, r.qmin or 1, r.qmax or r.qmin or 1, table.concat(parts, ";"), name,
	}, "|")
end

function RecipeDB.Decode(id, s)
	if type(s) ~= "string" then
		return nil
	end
	local prof, skill, out, qmin, qmax, reag, name = s:match("^([^|]*)|(%d*)|(%d*)|(%d*)|(%d*)|([^|]*)|(.*)$")
	if not prof then
		return nil
	end
	local reagents = {}
	for itemID, qty in reag:gmatch("(%d+):(%d+)") do
		reagents[#reagents + 1] = { tonumber(itemID), tonumber(qty) }
	end
	out = tonumber(out)
	return {
		id = id,
		prof = prof,
		skill = tonumber(skill),
		out = (out and out > 0) and out or nil,
		qmin = tonumber(qmin) or 1,
		qmax = tonumber(qmax) or tonumber(qmin) or 1,
		reagents = reagents,
		name = name ~= "" and name or nil,
	}
end

-- Average number of items one craft makes.
function RecipeDB.Yield(r)
	return ((r.qmin or 1) + (r.qmax or r.qmin or 1)) / 2
end

-- ------------------------------------------------------------------ reading the client
local function professionOf(id)
	if C_TradeSkillUI.GetTradeSkillLineForRecipe then
		local ok, skillLineID, name = pcall(C_TradeSkillUI.GetTradeSkillLineForRecipe, id)
		if ok and skillLineID and skillLineID ~= 0 and name and name ~= "" then
			return name, skillLineID
		end
	end
	return nil
end

-- Live schematic for a recipe spell ID, or nil when the ID is not a trade skill recipe.
function RecipeDB.Describe(id)
	local prof, skill = professionOf(id)
	if not prof then
		return nil
	end
	local ok, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
	if not ok or type(sch) ~= "table" then
		return nil
	end
	local reagents = {}
	for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
		-- Only required reagents; optional and finishing reagents do not count toward cost.
		local r = slot.reagents and slot.reagents[1]
		if r and r.itemID and slot.required ~= false and (slot.quantityRequired or 0) > 0 then
			reagents[#reagents + 1] = { r.itemID, slot.quantityRequired }
		end
	end
	if not sch.outputItemID and #reagents == 0 then
		return nil -- not a real recipe (GetRecipeSchematic answers for ordinary spells too)
	end
	local name = sch.name
	if not name or name == "" then
		local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
		name = okI and info and info.name or nil
	end
	return {
		id = id,
		prof = prof,
		skill = skill,
		out = sch.outputItemID,
		qmin = sch.quantityMin or 1,
		qmax = sch.quantityMax or sch.quantityMin or 1,
		reagents = reagents,
		name = name,
	}
end

-- Pure (unit-tested): how many crafts the reagents allow. count(itemID) -> units you have.
function RecipeDB.CanMake(r, count)
	local n
	for _, x in ipairs(r.reagents or {}) do
		local can = math.floor((count(x[1]) or 0) / x[2])
		n = n and math.min(n, can) or can
	end
	return n or 0
end

-- Crafts possible from what is in the bags (the game crafts from the bags).
function RecipeDB:CanMakeNow(r)
	return RecipeDB.CanMake(r, function(itemID)
		return C_Item.GetItemCount(itemID, false) or 0
	end)
end

-- ------------------------------------------------------------------ store and lookups
local cache, makers, professions -- decoded recipes, output item -> recipes, profession list

local function invalidate()
	cache, makers, professions = nil, nil, nil
end

function RecipeDB:Store(r)
	ns.DB.global.recipes[r.id] = RecipeDB.Encode(r)
	if cache then
		cache[r.id] = r
	end
	makers, professions = nil, nil
end

function RecipeDB:All()
	if not cache then
		cache = {}
		for id, s in pairs(ns.DB.global.recipes) do
			cache[id] = RecipeDB.Decode(id, s)
		end
	end
	return cache
end

function RecipeDB:Get(id)
	return self:All()[id]
end

function RecipeDB:Count()
	local n = 0
	for _ in pairs(ns.DB.global.recipes) do
		n = n + 1
	end
	return n
end

-- Recipes that make itemID.
function RecipeDB:Makers(itemID)
	if not makers then
		makers = {}
		for _, r in pairs(self:All()) do
			if r.out then
				local list = makers[r.out]
				if not list then
					list = {}
					makers[r.out] = list
				end
				list[#list + 1] = r
			end
		end
	end
	return makers[itemID]
end

function RecipeDB:Professions()
	if not professions then
		local seen = {}
		professions = {}
		for _, r in pairs(self:All()) do
			if r.prof ~= "" and not seen[r.prof] then
				seen[r.prof] = true
				professions[#professions + 1] = r.prof
			end
		end
		table.sort(professions)
	end
	return professions
end

-- ------------------------------------------------------------------ known recipes per character
-- Character keys that know a recipe.
function RecipeDB:KnownBy(id)
	local out = {}
	for key, c in pairs(ns.DB:AllChars()) do
		if c.recipes and c.recipes[id] then
			out[#out + 1] = key
		end
	end
	table.sort(out)
	return out
end

function RecipeDB:KnownByAny(id)
	for _, c in pairs(ns.DB:AllChars()) do
		if c.recipes and c.recipes[id] then
			return true
		end
	end
	return false
end

function RecipeDB:KnownHere(id)
	local c = ns.DB:Char()
	return c.recipes and c.recipes[id] or false
end

-- Check every stored recipe against this character's spellbook (no profession window needed).
function RecipeDB:RefreshKnown()
	if self.refreshing then
		return
	end
	local c = ns.DB:Char()
	c.recipes = c.recipes or {}
	local ids = {}
	for id in pairs(ns.DB.global.recipes) do
		ids[#ids + 1] = id
	end
	if #ids == 0 or not IsPlayerSpell then
		return
	end
	self.refreshing = true
	local found = {}
	Compat.Budgeted(1, #ids, function(i)
		local ok, known = pcall(IsPlayerSpell, ids[i])
		if ok and known then
			found[ids[i]] = true
		end
	end, function()
		self.refreshing = false
		for id in pairs(found) do
			c.recipes[id] = true
		end
		ns.WC:SendMessage("WC_RECIPES_UPDATED")
	end, 3)
end

-- The open profession window lists exactly what this character has: store and mark them.
function RecipeDB:ReadOpenProfession()
	if not (C_TradeSkillUI.IsTradeSkillReady and C_TradeSkillUI.IsTradeSkillReady()) then
		return
	end
	if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then
		return -- someone else's profession
	end
	local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
	if not ok or type(ids) ~= "table" then
		return
	end
	local c = ns.DB:Char()
	c.recipes = c.recipes or {}
	local added = 0
	for _, id in ipairs(ids) do
		local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
		if okI and info and info.learned then
			c.recipes[id] = true
		end
		if not ns.DB.global.recipes[id] then
			local r = RecipeDB.Describe(id)
			if r then
				self:Store(r)
				added = added + 1
			end
		end
	end
	ns.WC:SendMessage("WC_RECIPES_UPDATED")
	return added
end

-- ------------------------------------------------------------------ harvest
function RecipeDB:HarvestState()
	return ns.DB.global.recipeHarvest
end

local function clientBuild()
	local _, build = GetBuildInfo()
	return tostring(build)
end

-- Start or resume the harvest. fresh = start again from 1 (keeps what is stored).
function RecipeDB:Harvest(fresh)
	if self.harvesting then
		ns.WC:Print("The recipe database is already being built.")
		return
	end
	local g = ns.DB.global
	local h = g.recipeHarvest
	if fresh or not h or h.done then
		h = { next = 1, to = RecipeDB.HARVEST_TO, build = clientBuild(), done = false, count = 0, startedAt = time() }
		g.recipeHarvest = h
	end
	self.harvesting = true
	ns.WC:Print(string.format("Building the recipe database in the background (spell IDs %d to %d). It takes a few minutes and continues after a /reload.", h.next, h.to))
	local CHUNK = 20000
	local function chunk()
		if h.next > h.to then
			h.done, h.finishedAt = true, time()
			self.harvesting = false
			RecipeDB.lastProgress = nil
			invalidate()
			ns.WC:Print(string.format("Recipe database ready: %d recipes across %d professions.", self:Count(), #self:Professions()))
			ns.WC:SendMessage("WC_RECIPES_UPDATED")
			self:RefreshKnown()
			return
		end
		local from, to = h.next, math.min(h.next + CHUNK - 1, h.to)
		Compat.Budgeted(from, to, function(id)
			local r = RecipeDB.Describe(id)
			if r then
				self:Store(r)
				h.count = (h.count or 0) + 1
			end
		end, function()
			h.next = to + 1
			ns.WC:SendMessage("WC_HARVEST_PROGRESS")
			C_Timer.After(0, chunk)
		end, 5)
	end
	chunk()
end

function RecipeDB:Progress()
	local h = ns.DB.global.recipeHarvest
	if not h then
		return nil
	end
	return math.min(100, math.floor((h.next - 1) / h.to * 100)), h
end

-- Short status line for the Crafting tab.
function RecipeDB:StatusText()
	local h = ns.DB.global.recipeHarvest
	local n = self:Count()
	if self.harvesting and h then
		return string.format("Building recipe database: %d%% (%d recipes so far)", self:Progress(), n)
	elseif not h then
		if n > 0 then
			return string.format("%d recipes from profession windows you opened. Build the full database to see every recipe.", n)
		end
		return "No recipe database yet. Click Build recipe database (a few minutes, in the background)."
	elseif not h.done then
		return string.format("Recipe database paused at %d%%. Click Build recipe database to continue.", self:Progress())
	elseif h.build ~= clientBuild() then
		return string.format("%d recipes. The game has updated since: rebuild to pick up new recipes.", n)
	end
	return string.format("%d recipes across %d professions.", n, #self:Professions())
end

-- ------------------------------------------------------------------ module
function RecipeDB:Enable()
	local frame = CreateFrame("Frame")
	for _, ev in ipairs({ "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_SHOW", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED" }) do
		Compat.SafeRegister(frame, ev)
	end
	local pending = false
	frame:SetScript("OnEvent", function(_, event)
		if event == "NEW_RECIPE_LEARNED" or event == "SKILL_LINES_CHANGED" then
			C_Timer.After(2, function()
				RecipeDB:RefreshKnown()
			end)
			return
		end
		if pending then
			return
		end
		pending = true
		C_Timer.After(0.5, function()
			pending = false
			Compat.SafeCall("read profession", RecipeDB.ReadOpenProfession, RecipeDB)
		end)
	end)
	-- Resume an unfinished harvest, then refresh this character's known recipes.
	local h = ns.DB.global.recipeHarvest
	C_Timer.After(10, function()
		if h and not h.done then
			self:Harvest()
		else
			self:RefreshKnown()
		end
	end)
end
