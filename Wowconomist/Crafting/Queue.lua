-- Craft queue: recipes to craft, the reagents they need, and a shopping list for what is
-- missing. Intermediates are crafted rather than bought when that is cheaper and this character
-- knows the recipe. Crafting itself is one click per recipe (the game needs a click).
--   char.craftQueue[recipeID] = crafts still to do
local _, ns = ...
local Compat = ns.Compat

local Queue = {}
ns.CraftQueue = Queue

Queue.LIST = "Crafting queue"
Queue.MAX_OVER_MARKET = 1.25 -- shopping list max price: 25% over market

local function q()
	local c = ns.DB:Char()
	c.craftQueue = c.craftQueue or {}
	return c.craftQueue
end

local function changed()
	ns.WC:SendMessage("WC_CRAFT_QUEUE_CHANGED")
end

function Queue:Add(recipeID, n)
	local queue = q()
	queue[recipeID] = math.max(0, (queue[recipeID] or 0) + (n or 1))
	if queue[recipeID] == 0 then
		queue[recipeID] = nil
	end
	changed()
end

function Queue:Remove(recipeID)
	q()[recipeID] = nil
	changed()
end

function Queue:Clear()
	wipe(q())
	changed()
end

function Queue:Entries()
	local out = {}
	for id, n in pairs(q()) do
		out[#out + 1] = { recipeID = id, count = n, recipe = ns.RecipeDB:Get(id) }
	end
	table.sort(out, function(a, b)
		return a.recipeID < b.recipeID
	end)
	return out
end

-- Pure (unit-tested): total reagents for a set of crafts.
--   crafts: { {recipe, count}, ... }; expand(itemID) -> recipe to craft that item from, or nil to buy it
-- Returns need[itemID] = units to obtain, and extra crafts { {recipe, count}, ... } for intermediates.
function Queue.Totals(crafts, expand, depth)
	depth = depth or 0
	local need, extra = {}, {}
	for _, c in ipairs(crafts) do
		local r, count = c[1], c[2]
		for _, x in ipairs(r.reagents or {}) do
			need[x[1]] = (need[x[1]] or 0) + x[2] * count
		end
	end
	if depth < 4 and expand then
		local sub = {}
		for itemID, qty in pairs(need) do
			local r = expand(itemID)
			if r then
				local y = ((r.qmin or 1) + (r.qmax or r.qmin or 1)) / 2
				local crafts2 = math.ceil(qty / y)
				sub[#sub + 1] = { r, crafts2 }
				extra[#extra + 1] = { r, crafts2 }
				need[itemID] = nil
			end
		end
		if #sub > 0 then
			local need2, extra2 = Queue.Totals(sub, expand, depth + 1)
			for itemID, qty in pairs(need2) do
				need[itemID] = (need[itemID] or 0) + qty
			end
			for _, e in ipairs(extra2) do
				extra[#extra + 1] = e
			end
		end
	end
	return need, extra
end

-- Reagents for the whole queue, with intermediates expanded where crafting them is cheaper.
function Queue:Needs()
	local crafts = {}
	for _, e in ipairs(self:Entries()) do
		if e.recipe then
			crafts[#crafts + 1] = { e.recipe, e.count }
		end
	end
	local ctx = ns.Cost:Context()
	local function expand(itemID)
		local _, source, recipe = ns.Cost.Item(itemID, ctx)
		if source == "craft" and recipe and ns.RecipeDB:KnownHere(recipe.id) then
			return recipe
		end
	end
	return Queue.Totals(crafts, expand)
end

-- Replace the "Crafting queue" shopping list with what is missing. Vendor reagents are listed in chat.
function Queue:BuildShoppingList()
	local need = self:Needs()
	local lists = ns.DB.profile.shopping.lists
	lists[Queue.LIST] = {}
	local ctx = ns.Cost:Context()
	local added, vendorLines, unpriced = 0, {}, {}
	for itemID, qty in pairs(need) do
		local have = C_Item.GetItemCount(itemID, true) or 0
		if qty > have then
			local _, source = ns.Cost.Item(itemID, ctx)
			local market = ctx.buy(itemID)
			if source == "vendor" then
				vendorLines[#vendorLines + 1] = string.format("%dx %s", qty - have, ns.MainFrame.ItemName(itemID))
			elseif market then
				lists[Queue.LIST][itemID] = { max = math.ceil(market * Queue.MAX_OVER_MARKET), qty = qty }
				added = added + 1
			else
				unpriced[#unpriced + 1] = ns.MainFrame.ItemName(itemID)
			end
		end
	end
	ns.Buying:SetCurrent(Queue.LIST)
	if added > 0 then
		ns.WC:Print(string.format("Shopping list '%s': %d reagents to buy (up to %d%% of market). At the auction house: Buy view > Buy list.",
			Queue.LIST, added, math.floor(Queue.MAX_OVER_MARKET * 100 + 0.5)))
	else
		ns.WC:Print("Nothing to buy at the auction house: you have the reagents, or they come from vendors.")
	end
	if #vendorLines > 0 then
		ns.WC:Print("Buy from a vendor: " .. table.concat(vendorLines, ", "))
	end
	if #unpriced > 0 then
		ns.WC:Print("No price known for: " .. table.concat(unpriced, ", ") .. " (not added).")
	end
end

-- ------------------------------------------------------------------ crafting
-- The next queued recipe this character can craft in the open profession window.
function Queue:Next()
	if not (C_TradeSkillUI.IsTradeSkillReady and C_TradeSkillUI.IsTradeSkillReady()) then
		return nil, "Open the profession window first."
	end
	local fallback
	for _, e in ipairs(self:Entries()) do
		local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, e.recipeID)
		if ok and info and info.learned then
			local okC, can = pcall(C_TradeSkillUI.GetCraftableCount, e.recipeID)
			can = okC and tonumber(can) or 0
			if can > 0 then
				return e, nil, math.min(can, e.count)
			end
			fallback = fallback or e
		end
	end
	if fallback then
		local r = fallback.recipe
		return nil, "Missing reagents for " .. (r and r.out and ns.MainFrame.ItemName(r.out) or (r and r.name) or "the next recipe") .. "."
	end
	return nil, "Nothing in the queue for this profession window."
end

function Queue:CraftNext()
	local e, why, count = self:Next()
	if not e then
		ns.WC:Print(why)
		return
	end
	C_TradeSkillUI.CraftRecipe(e.recipeID, count)
end

-- Count down as crafts finish.
function Queue:Enable()
	local frame = CreateFrame("Frame")
	Compat.SafeRegister(frame, "UNIT_SPELLCAST_SUCCEEDED")
	frame:SetScript("OnEvent", function(_, _, unit, _, spellID)
		if unit ~= "player" or Compat.IsSecret(spellID) then
			return
		end
		local queue = q()
		if queue[spellID] then
			Queue:Add(spellID, -1)
		end
	end)
end

