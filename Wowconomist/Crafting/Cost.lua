-- Crafting cost engine. Pure: everything it needs comes in through a context, so it is
-- unit-tested without the game.
--   ctx.buy(itemID)       -> AH price to buy one (gross: buyers pay no cut), or nil
--   ctx.vendorBuy(itemID) -> price a merchant sells one for, or nil
--   ctx.makers(itemID)    -> recipes you could use to make it, or nil
--   ctx.sell(itemID)      -> what one is worth to you when sold (Wowconomist value: AH after cut, or vendor)
--   ctx.owned(itemID)     -> units you have, counted as free ("owned reagents are free"); top-level reagents only
-- A reagent costs the cheapest of buying it on the AH, buying it from a vendor, or crafting it
-- (worked out recursively, up to MAX_DEPTH levels, never through an item already being worked out).
local _, ns = ...

local Cost = {}
ns.Cost = Cost

Cost.MAX_DEPTH = 4

local function yield(r)
	return ((r.qmin or 1) + (r.qmax or r.qmin or 1)) / 2
end

-- Cheapest way to get one itemID: cost, source ("ah" | "vendor" | "craft"), recipe used when crafted.
function Cost.Item(itemID, ctx, depth, visiting)
	depth = depth or 0
	ctx.memo = ctx.memo or {}
	local m = ctx.memo[itemID]
	if m and depth >= m.depth then
		return m.cost, m.source, m.recipe
	end
	local best, source, recipe
	local ah = ctx.buy and ctx.buy(itemID)
	if ah and ah > 0 then
		best, source = ah, "ah"
	end
	local v = ctx.vendorBuy and ctx.vendorBuy(itemID)
	if v and v > 0 and (not best or v < best) then
		best, source = v, "vendor"
	end
	visiting = visiting or {}
	if depth < Cost.MAX_DEPTH and not visiting[itemID] then
		local list = ctx.makers and ctx.makers(itemID)
		if list then
			visiting[itemID] = true
			for _, r in ipairs(list) do
				local total = Cost.Reagents(r, ctx, depth + 1, visiting)
				if total then
					local each = total / yield(r)
					if not best or each < best then
						best, source, recipe = each, "craft", r
					end
				end
			end
			visiting[itemID] = nil
		end
	end
	ctx.memo[itemID] = { cost = best, source = source, recipe = recipe, depth = depth }
	return best, source, recipe
end

-- Total reagent cost of one craft, or nil when a reagent has no price at all. Also returns the parts.
function Cost.Reagents(r, ctx, depth, visiting)
	local total, parts, missing = 0, {}, false
	for _, x in ipairs(r.reagents or {}) do
		local itemID, qty = x[1], x[2]
		-- What you own covers part (or all) of the quantity; only the rest is bought or crafted.
		-- Intermediates (depth > 0) ignore it: one bag count can't be spent on every craft at once.
		local have = 0
		if ctx.owned and (depth or 0) == 0 then
			have = math.min(qty, math.max(0, ctx.owned(itemID) or 0))
		end
		local buy = qty - have
		local unit, source, via
		if buy > 0 then
			unit, source, via = Cost.Item(itemID, ctx, depth or 0, visiting)
		else
			unit, source = 0, "owned"
		end
		local part = { itemID = itemID, qty = qty, owned = have, buy = buy, unit = unit, source = source, recipe = via }
		parts[#parts + 1] = part
		if unit then
			part.total = unit * buy
			total = total + part.total
		else
			missing = true
		end
	end
	if missing then
		return nil, parts
	end
	return total, parts
end

-- Everything the browser shows for one recipe.
--   cost: reagents for one craft; value: what the output is worth (average yield); profit, margin (0..1)
--   noItem: the recipe makes no item (most enchants), so it has no value to sell
--   missing: a reagent has no price anywhere, so the cost is incomplete
function Cost.Evaluate(r, ctx)
	local cost, parts = Cost.Reagents(r, ctx, 0, {})
	local out = { recipe = r, cost = cost, parts = parts, missing = cost == nil, noItem = r.out == nil, yield = yield(r) }
	if r.out then
		local each = ctx.sell and ctx.sell(r.out)
		if each then
			out.value = math.floor(each * out.yield + 0.5)
		end
	end
	if out.cost and out.value then
		out.profit = out.value - out.cost
		out.margin = out.cost > 0 and (out.profit / out.cost) or nil
	end
	return out
end

-- ------------------------------------------------------------------ game context
-- The context the addon uses. Intermediates are crafted only through recipes one of your
-- characters knows; anything else is bought.
function Cost:Context()
	local profile = ns.DB.profile.crafting
	local ctx = {}
	ctx.buy = function(itemID)
		local p = ns.PriceDB:Get(itemID)
		return p and p.market or nil
	end
	ctx.vendorBuy = function(itemID)
		return ns.DB.global.vendorBuy[itemID]
	end
	ctx.makers = function(itemID)
		local list = ns.RecipeDB:Makers(itemID)
		if not list then
			return nil
		end
		local known = {}
		for _, r in ipairs(list) do
			if ns.RecipeDB:KnownByAny(r.id) then
				known[#known + 1] = r
			end
		end
		return #known > 0 and known or nil
	end
	ctx.sell = function(itemID)
		return (ns.Value:Get(itemID))
	end
	if profile.ownedFree then
		ctx.owned = function(itemID)
			return C_Item.GetItemCount(itemID, true) or 0
		end
	end
	return ctx
end

Cost.SOURCE_LABEL = { ah = "AH", vendor = "vendor", craft = "craft", owned = "owned" }

-- Pure (unit-tested): the From column, e.g. "AH", "owned", "5 own+AH".
function Cost.FromText(part)
	local label = Cost.SOURCE_LABEL[part.source] or ""
	if (part.owned or 0) > 0 and (part.buy or 0) > 0 then
		return part.owned .. " own+" .. label
	end
	return label
end

-- Hover text for a reagent row.
function Cost.Explain(part, fmt)
	local lines = {}
	local how = { ah = "bought on the AH", vendor = "bought from a vendor", craft = "crafted (cheaper than buying)" }
	if (part.owned or 0) > 0 then
		lines[#lines + 1] = string.format("Need %d. You have %d, counted as free.", part.qty, part.owned)
	else
		lines[#lines + 1] = string.format("Need %d.", part.qty)
	end
	if (part.buy or 0) > 0 then
		if part.unit then
			lines[#lines + 1] = string.format("%d %s at %s each = %s.", part.buy, how[part.source] or "", fmt(part.unit), fmt(part.total or 0))
		else
			lines[#lines + 1] = string.format("%d more needed, with no price anywhere yet.", part.buy)
		end
	end
	return lines
end
