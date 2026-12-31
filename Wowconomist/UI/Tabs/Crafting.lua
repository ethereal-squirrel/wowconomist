-- Crafting tab: recipe browser for every profession, recipe details,
-- the craft queue and the destroy advisor for gear in your bags.
local _, ns = ...
local Skin, Widgets, Money, MF = ns.Skin, ns.Widgets, ns.Money, ns.MainFrame

local Tab = {}
ns.CraftingTab = Tab

-- Evaluations are cached until prices, recipes or settings change.
local evalCache, ctx = {}, nil
function Tab.Invalidate()
	evalCache, ctx = {}, nil
end

local function evaluate(r)
	local e = evalCache[r.id]
	if not e then
		ctx = ctx or ns.Cost:Context()
		e = ns.Cost.Evaluate(r, ctx)
		evalCache[r.id] = e
	end
	return e
end

local function recipeName(r)
	if r.out then
		return MF.ItemName(r.out)
	end
	return r.name or ("recipe " .. r.id)
end

local function recipeIcon(r)
	if r.out then
		return MF.ItemIcon(r.out)
	end
	return C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(r.id) or nil
end

local function profitText(p)
	if not p then
		return ""
	end
	return (p >= 0 and "|cff33ff99" or "|cffff6060-") .. Money.Format(math.abs(p), { short = true }) .. "|r"
end

local function sellsOf(r)
	return r.out and ns.SellThrough:For(r.out) or nil
end

-- ------------------------------------------------------------------ build
local function build(c)
	local profile = ns.DB.profile.crafting
	c.view = "recipes"

	-- Top bar.
	c.viewDD = Widgets:Dropdown(c, 120, { { "recipes", "Recipes" }, { "destroy", "Destroy bags" } }, function()
		return c.view
	end, function(v)
		c.view = v
		c.selected = nil
		MF:Refresh()
	end)
	c.viewDD:SetPoint("TOPLEFT", 0, 0)
	c.profDD = Widgets:Dropdown(c, 150, function()
		local o = { { "", "All professions" } }
		for _, p in ipairs(ns.RecipeDB:Professions()) do
			o[#o + 1] = { p, p }
		end
		return o
	end, function()
		return profile.profession
	end, function(v)
		profile.profession = v
		MF:Refresh()
	end)
	c.profDD:SetPoint("LEFT", c.viewDD, "RIGHT", 6, 0)
	c.knownDD = Widgets:Dropdown(c, 170, {
		{ "all", "All recipes" }, { "any", "Known by my characters" }, { "me", "Known by this character" },
	}, function()
		return profile.known
	end, function(v)
		profile.known = v
		MF:Refresh()
	end)
	c.knownDD:SetPoint("LEFT", c.profDD, "RIGHT", 6, 0)
	c.search = Skin:EditBox(c, 130)
	c.search:SetPoint("LEFT", c.knownDD, "RIGHT", 8, 0)
	c.search:SetScript("OnTextChanged", function(_, user)
		if user then
			MF:Refresh()
		end
	end)
	local sl = Skin:Text(c, "dim")
	sl:SetPoint("BOTTOMLEFT", c.search, "TOPLEFT", 2, 1)
	sl:SetText("Search")
	c.harvest = Skin:Button(c, "Build recipe database", 160, 22)
	c.harvest:SetPoint("TOPRIGHT", 0, 0)
	c.harvest:SetScript("OnClick", function()
		ns.RecipeDB:Harvest()
		MF:Refresh()
	end)
	c.status = Skin:Text(c, "dim")
	c.status:SetPoint("TOPLEFT", 2, -28)
	c.status:SetPoint("TOPRIGHT", -510, -28)
	c.status:SetWordWrap(false)
	c.owned = Skin:Check(c, "Owned reagents are free", function()
		return profile.ownedFree
	end, function(v)
		profile.ownedFree = v
		Tab.Invalidate()
		MF:Refresh()
	end)
	c.owned:SetPoint("TOPRIGHT", -180, -24)
	c.haveMats = Skin:Check(c, "Have materials", function()
		return profile.haveMats
	end, function(v)
		profile.haveMats = v
		MF:Refresh()
	end)
	c.haveMats:SetPoint("RIGHT", c.owned, "LEFT", -110, 0)

	-- Left: the browser (recipes or bag items).
	local left = Skin:Panel(c)
	left:SetPoint("TOPLEFT", 0, -46)
	left:SetPoint("BOTTOMLEFT", 0, 0)
	left:SetWidth(590)
	c.recipes = Widgets:Table(left, {
		{ title = "Makes", width = 196, icon = function(r) return recipeIcon(r.recipe) end, text = function(r) return recipeName(r.recipe) end },
		{ title = "Profession", width = 86, text = function(r) return r.recipe.prof end },
		{ title = "Cost", width = 64, align = "RIGHT", sort = function(r) return r.e.cost end,
			text = function(r) return r.e.cost and Money.Format(r.e.cost, { short = true }) or "|cff808080?|r" end },
		{ title = "Value", width = 64, align = "RIGHT", sort = function(r) return r.e.value end,
			text = function(r) return r.e.noItem and "|cff808080no item|r" or (r.e.value and Money.Format(r.e.value, { short = true }) or "|cff808080-|r") end },
		{ title = "Profit", width = 64, align = "RIGHT", sort = function(r) return r.e.profit end, text = function(r) return profitText(r.e.profit) end },
		{ title = "Sells", width = 62, align = "RIGHT", sort = function(r) local s = sellsOf(r.recipe) return s and s.rate end,
			text = function(r) return ns.SellThrough.Text(sellsOf(r.recipe)) or "" end },
	})
	c.recipes:SetPoint("TOPLEFT", 6, -6)
	c.recipes:SetPoint("BOTTOMRIGHT", -6, 6)
	c.recipes:SortBy(5, true)
	c.destroy = Widgets:Table(left, {
		{ title = "Item", width = 210, icon = function(r) return MF.ItemIcon(r.itemID) end, text = function(r) return MF.ItemName(r.itemID) end },
		{ title = "Auction", width = 72, align = "RIGHT", sort = function(r) return r.opts.auction end,
			text = function(r) return Money.Format(r.opts.auction, { short = true }) end },
		{ title = "Vendor", width = 72, align = "RIGHT", sort = function(r) return r.opts.vendor end,
			text = function(r) return Money.Format(r.opts.vendor, { short = true }) end },
		{ title = "Disenchant", width = 76, align = "RIGHT", sort = function(r) return r.opts.disenchant end,
			text = function(r) return r.opts.disenchant and ("|cff808080~|r" .. Money.Format(r.opts.disenchant, { short = true })) or "" end },
		{ title = "Best", width = 90, text = function(r)
			local label = ({ auction = "|cff33ff99Auction|r", vendor = "Vendor", disenchant = "|cffa335eeDisenchant|r" })[r.best]
			return label or "|cff808080-|r"
		end },
	})
	c.destroy:SetPoint("TOPLEFT", 6, -6)
	c.destroy:SetPoint("BOTTOMRIGHT", -6, 6)

	-- Right: details and the queue.
	local right = Skin:Panel(c)
	right:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
	right:SetPoint("BOTTOMRIGHT", 0, 0)
	c.title = Skin:Text(right, "header")
	c.title:SetPoint("TOPLEFT", 8, -8)
	c.title:SetPoint("TOPRIGHT", -8, -8)
	c.title:SetWordWrap(false)
	c.detail = Skin:Text(right, "small")
	c.detail:SetPoint("TOPLEFT", 8, -26)
	c.detail:SetPoint("TOPRIGHT", -8, -26)
	c.detail:SetJustifyV("TOP")
	c.detail:SetWordWrap(true)
	c.detail:SetHeight(54)
	c.parts = Widgets:Table(right, {
		{ title = "Reagent", width = 92, icon = function(r) return MF.ItemIcon(r.itemID) end, text = function(r) return MF.ItemName(r.itemID) end },
		{ title = "Qty", width = 26, align = "RIGHT", text = function(r) return tostring(r.qty) end, sort = function(r) return r.qty end },
		{ title = "Each", width = 58, align = "RIGHT", sort = function(r) return r.unit end,
			text = function(r) return r.unit and Money.Format(r.unit, { short = true }) or "|cffff6060none|r" end },
		{ title = "From", width = 56, text = function(r) return ns.Cost.FromText(r) end },
	}, 16)
	c.parts:SetPoint("TOPLEFT", 4, -84)
	c.parts:SetPoint("TOPRIGHT", -4, -84)
	c.parts:SetHeight(140)

	c.qtyBox = Skin:EditBox(right, 40)
	c.qtyBox:SetPoint("TOPLEFT", 8, -232)
	c.qtyBox:SetText("1")
	c.qtyBox:SetNumeric(true)
	local add = Skin:Button(right, "Add to queue", 100, 22)
	add:SetPoint("LEFT", c.qtyBox, "RIGHT", 6, 0)
	add:SetScript("OnClick", function()
		if c.selected then
			ns.CraftQueue:Add(c.selected, tonumber(c.qtyBox:GetText()) or 1)
		end
	end)
	c.addButton = add

	local qt = Skin:Text(right, "header")
	qt:SetPoint("TOPLEFT", 8, -262)
	qt:SetText("Craft queue")
	c.queue = Widgets:Table(right, {
		{ title = "Recipe (click to remove one)", width = 196, text = function(r) return r.recipe and recipeName(r.recipe) or ("recipe " .. r.recipeID) end },
		{ title = "Count", width = 40, align = "RIGHT", text = function(r) return tostring(r.count) end, sort = function(r) return r.count end },
	}, 16)
	c.queue:SetPoint("TOPLEFT", 4, -280)
	c.queue:SetPoint("BOTTOMRIGHT", -4, 34)
	local shop = Skin:Button(right, "Shopping list", 104, 22)
	shop:SetPoint("BOTTOMLEFT", 8, 8)
	shop:SetScript("OnClick", function()
		ns.CraftQueue:BuildShoppingList()
	end)
	local clear = Skin:Button(right, "Clear", 60, 22)
	clear:SetPoint("LEFT", shop, "RIGHT", 6, 0)
	clear:SetScript("OnClick", function()
		ns.CraftQueue:Clear()
	end)
	c.queueCost = Skin:Text(right, "dim")
	c.queueCost:SetPoint("LEFT", clear, "RIGHT", 8, 0)
	c.queueCost:SetPoint("RIGHT", -8, 0)

	-- Stay current.
	for _, m in ipairs({ "WC_PRICES_UPDATED", "WC_RECIPES_UPDATED" }) do
		ns.WC:RegisterMessage(m, function()
			Tab.Invalidate()
		end)
	end
	for _, m in ipairs({ "WC_HARVEST_PROGRESS", "WC_CRAFT_QUEUE_CHANGED", "WC_RECIPES_UPDATED" }) do
		ns.WC:RegisterMessage(m, function()
			if c:IsVisible() then
				MF:Refresh()
			end
		end)
	end
end

-- ------------------------------------------------------------------ refresh
local function matches(r, profile, needle, me)
	if profile.profession ~= "" and r.prof ~= profile.profession then
		return false
	end
	if profile.known == "any" and not ns.RecipeDB:KnownByAny(r.id) then
		return false
	elseif profile.known == "me" and not (me[r.id]) then
		return false
	end
	if needle then
		local name = (r.out and C_Item.GetItemNameByID(r.out)) or r.name or ""
		if not name:lower():find(needle, 1, true) then
			return false
		end
	end
	if profile.haveMats and ns.RecipeDB:CanMakeNow(r) < 1 then
		return false
	end
	return true
end

local function showRecipe(c, id)
	local r = id and ns.RecipeDB:Get(id)
	if not r then
		c.title:SetText("Select a recipe")
		c.detail:SetText("Click a recipe for its reagents, who can craft it, and to queue it.")
		c.parts:SetData({}, "")
		c.addButton:Disable()
		return
	end
	local e = evaluate(r)
	c.title:SetText(recipeName(r))
	local who = ns.RecipeDB:KnownBy(r.id)
	local lines = {
		string.format("%s. Makes %s.", r.prof, (r.qmin == r.qmax) and tostring(r.qmin) or (r.qmin .. "-" .. r.qmax)),
		#who > 0 and ("Known by: " .. table.concat(who, ", ")) or "|cffff6060None of your characters know this recipe.|r",
	}
	if e.cost then
		lines[#lines + 1] = string.format("Cost %s, value %s, profit %s.", Money.Format(e.cost), e.value and Money.Format(e.value) or "-", profitText(e.profit))
	elseif e.missing then
		lines[#lines + 1] = "|cffff6060A reagent has no price yet: run a full scan or visit the vendor that sells it.|r"
	end
	local s = sellsOf(r)
	if s then
		lines[#lines + 1] = string.format("Your sales: %d sold, %d expired or cancelled in %d days.", s.sold, s.failed, ns.DB.profile.crafting.sellDays)
	end
	c.detail:SetText(table.concat(lines, "\n"))
	for _, part in ipairs(e.parts or {}) do
		part.explain = function()
			return ns.Cost.Explain(part, Money.Format)
		end
		part.explainHint = "Hold Shift for the item tooltip."
	end
	c.parts:SetData(e.parts or {}, "No reagents.")
	c.addButton:Enable()
end

local function showDestroy(c, row)
	c.addButton:Disable()
	c.parts:SetData({}, "")
	if not row then
		c.title:SetText("Destroy advisor")
		c.detail:SetText("Gear in your bags, with what each option is worth. Disenchant values are estimates from the Classic disenchant table.")
		return
	end
	c.title:SetText(MF.ItemName(row.itemID))
	local _, results = ns.Disenchant:ForItem(row.itemID)
	local lines = {}
	for _, x in ipairs(results or {}) do
		lines[#lines + 1] = string.format("%d%%  %sx %s", math.floor(x[2] * 100 + 0.5), (x[3] % 1 == 0) and tostring(x[3]) or string.format("%.1f", x[3]), MF.ItemName(x[1]))
	end
	c.detail:SetText(#lines > 0 and ("Expected from disenchanting:\n" .. table.concat(lines, "\n")) or "Can't be disenchanted.")
end

local function refreshDestroy(c)
	local rows, seen = {}, {}
	for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not seen[info.itemID] and (info.quality or 0) >= 2 then
				local _, _, _, _, _, _, _, _, _, _, _, classID = C_Item.GetItemInfo(info.itemID)
				if classID == 2 or classID == 4 then
					seen[info.itemID] = true
					local best, opts = ns.Disenchant:Advise(info.itemID)
					rows[#rows + 1] = { itemID = info.itemID, best = best, opts = opts, onClick = function(r)
						c.selectedDestroy = r.itemID
						showDestroy(c, r)
					end }
				end
			end
		end
	end
	c.destroy:SetData(rows, "No uncommon or better gear in your bags.")
	local selected
	for _, r in ipairs(rows) do
		if r.itemID == c.selectedDestroy then
			selected = r
		end
	end
	showDestroy(c, selected)
end

local function refresh(c)
	c.viewDD:Refresh()
	c.profDD:Refresh()
	c.knownDD:Refresh()
	c.status:SetText(ns.RecipeDB:StatusText())
	local h = ns.RecipeDB:HarvestState()
	c.harvest:SetText((h and h.done) and "Rebuild recipes" or "Build recipe database")
	c.harvest:SetEnabled(not ns.RecipeDB.harvesting)

	local destroying = c.view == "destroy"
	c.recipes:SetShown(not destroying)
	c.destroy:SetShown(destroying)
	c.profDD:SetShown(not destroying)
	c.knownDD:SetShown(not destroying)
	c.search:SetShown(not destroying)
	if destroying then
		refreshDestroy(c)
	else
		local profile = ns.DB.profile.crafting
		local needle = strtrim(c.search:GetText() or ""):lower()
		needle = needle ~= "" and needle or nil
		local me = ns.DB:Char().recipes or {}
		local rows = {}
		for _, r in pairs(ns.RecipeDB:All()) do
			if matches(r, profile, needle, me) then
				rows[#rows + 1] = { recipe = r, e = evaluate(r), onClick = function(row)
					c.selected = row.recipe.id
					showRecipe(c, c.selected)
				end }
			end
		end
		local empty = ns.RecipeDB:Count() == 0 and "No recipes yet. Open a profession window, or click Build recipe database."
			or "No recipes match. Try All recipes or another profession."
		c.recipes:SetData(rows, empty)
		showRecipe(c, c.selected)
	end

	-- Queue.
	local entries = ns.CraftQueue:Entries()
	local total, complete = 0, true
	for _, e in ipairs(entries) do
		e.onClick = function(r)
			ns.CraftQueue:Add(r.recipeID, -1)
		end
		local ev = e.recipe and evaluate(e.recipe)
		if ev and ev.cost then
			total = total + ev.cost * e.count
		else
			complete = false
		end
	end
	c.queue:SetData(entries, "Empty. Select a recipe and Add to queue.")
	c.queueCost:SetText(#entries > 0 and ("Reagents about " .. Money.Format(total, { short = true }) .. (complete and "" or "+")) or "")
end

ns.MainFrame:RegisterTab("Crafting", { build = build, refresh = refresh })
