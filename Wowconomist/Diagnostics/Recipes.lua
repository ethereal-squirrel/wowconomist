-- Recipe probes: can we read recipe schematics for recipes this character does NOT know?
-- This decides how the shipped recipe database gets built.
local _, ns = ...
local Compat = ns.Compat
local Report = ns.Report
local S_ = Compat.S

local Recipes = {}
ns.Recipes = Recipes

-- Classic-era recipe spell IDs, used as known reference points (labels are expectations, not facts).
local KNOWN = {
	{ 2657, "Smelt Copper (Mining)" },
	{ 3275, "Linen Bandage (First Aid)" },
	{ 2330, "Minor Healing Potion (Alchemy)" },
	{ 2660, "Rough Sharpening Stone (Blacksmithing)" },
	{ 2881, "Light Leather (Leatherworking)" },
	{ 7418, "Enchant Bracer - Minor Health (Enchanting)" },
	{ 2538, "Charred Wolf Meat (Cooking)" },
	{ 3913, "Brown Linen Shirt? (Tailoring)" },
	{ 3918, "Rough Blasting Powder? (Engineering)" },
}

-- Which profession a spell ID belongs to, or nil when it is not a trade skill recipe
-- (GetRecipeSchematic also answers for ordinary spells such as Blind).
local function professionOf(id)
	if C_TradeSkillUI.GetTradeSkillLineForRecipe then
		local ok, skillLineID, name = pcall(C_TradeSkillUI.GetTradeSkillLineForRecipe, id)
		if ok and skillLineID and skillLineID ~= 0 then
			return name or tostring(skillLineID)
		end
	end
	if C_TradeSkillUI.GetProfessionInfoByRecipeID then
		local ok, p = pcall(C_TradeSkillUI.GetProfessionInfoByRecipeID, id)
		if ok and type(p) == "table" and p.professionName and p.professionName ~= "" then
			return p.professionName
		end
	end
	return nil
end

-- true / false / nil(unknown). IsPlayerSpell works without the profession window open.
local function knownState(id, info)
	if IsPlayerSpell then
		local ok, known = pcall(IsPlayerSpell, id)
		if ok and known ~= nil then
			return known and true or false
		end
	end
	if info then
		return info.learned and true or false
	end
	return nil
end

local function describe(id)
	local prof = professionOf(id)
	if not prof then
		return nil
	end
	local okI, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
	local okS, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
	if not okS or type(sch) ~= "table" then
		return nil, info
	end
	-- An empty schematic (no output, no reagents) means "not a recipe".
	local nReagents = sch.reagentSlotSchematics and #sch.reagentSlotSchematics or 0
	if not sch.outputItemID and nReagents == 0 then
		return nil, info
	end
	local reagents = {}
	for _, slot in ipairs(sch.reagentSlotSchematics or {}) do
		local r = slot.reagents and slot.reagents[1]
		reagents[#reagents + 1] = string.format("%s x%s", S_(r and r.itemID), S_(slot.quantityRequired))
	end
	return {
		prof = prof,
		name = okI and info and info.name or sch.name,
		learned = knownState(id, okI and info or nil),
		out = sch.outputItemID,
		qmin = sch.quantityMin,
		qmax = sch.quantityMax,
		reagents = table.concat(reagents, ", "),
	}, info
end

local function fixedSet()
	local S = "Test: Recipes"
	local foundUnlearned = 0
	for _, entry in ipairs(KNOWN) do
		local id, label = entry[1], entry[2]
		local d = describe(id)
		if d then
			if d.learned == false then
				foundUnlearned = foundUnlearned + 1
			end
			Report:Set(S, string.format("%d %s", id, label), Report.OK, string.format(
				"%s [%s] | known=%s | -> item %s x%s-%s | %s", S_(d.name), d.prof, S_(d.learned), S_(d.out), S_(d.qmin), S_(d.qmax), d.reagents))
		else
			Report:Set(S, string.format("%d %s", id, label), Report.WARN, "no schematic (ID differs on Forever, or unknown recipes unreadable)")
		end
	end
	Report:Set(S, "Unknown recipes readable", foundUnlearned > 0 and Report.OK or Report.PENDING,
		foundUnlearned > 0 and (foundUnlearned .. " schematics read for recipes this character has not learned")
		or "none confirmed yet; try a range probe, e.g. /wc recipes 2000 4000")
end

local running = false
local function rangeProbe(from, to)
	local S = "Test: Recipes"
	if running then
		ns.WC:Print("A range probe is already running.")
		return
	end
	if to - from > 400000 then
		ns.WC:Print("Range too large (max 400000 IDs per run).")
		return
	end
	running = true
	local found, known, unlearned, unsure, samples, ids, perProf = 0, 0, 0, 0, {}, {}, {}
	local t0 = debugprofilestop()
	ns.WC:Print(string.format("Probing recipe IDs %d-%d in the background...", from, to))
	Compat.Budgeted(from, to, function(id)
		local d = describe(id)
		if d then
			found = found + 1
			ids[#ids + 1] = id
			perProf[d.prof] = (perProf[d.prof] or 0) + 1
			if d.learned == true then
				known = known + 1
			elseif d.learned == false then
				unlearned = unlearned + 1
				if #samples < 5 then
					samples[#samples + 1] = string.format("%d %s (%s) -> %s", id, S_(d.name), d.prof, S_(d.out))
				end
			else
				unsure = unsure + 1
			end
		end
	end, function()
		running = false
		local ms = debugprofilestop() - t0
		local key = string.format("Range %d-%d", from, to)
		local profs = {}
		for p, n in pairs(perProf) do
			profs[#profs + 1] = p .. "=" .. n
		end
		table.sort(profs)
		Report:Set(S, key, found > 0 and Report.OK or Report.WARN, string.format(
			"%d recipes (known %d, not learned %d, unknown state %d) in %.1fs (%.3f ms/id). By profession: %s. Samples: %s",
			found, known, unlearned, unsure, ms / 1000, ms / (to - from + 1), table.concat(profs, ", "), table.concat(samples, " | ")))
		if unlearned > 0 then
			Report:Set(S, "Unknown recipes readable", Report.OK, "range probe found " .. unlearned .. " unlearned recipes with schematics")
		end
		ns.DB.global.harvest["probe:" .. from .. "-" .. to] = { ids = ids, at = time() }
		ns.WC:Print(string.format("Range probe done: %d recipes (%d known, %d not learned). See /wc report.", found, known, unlearned))
		Report:Snapshot()
	end, 6)
end

function Recipes:Run(arg)
	if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
		Report:Set("Test: Recipes", "C_TradeSkillUI.GetRecipeSchematic", Report.MISSING)
		ns.WC:Print("C_TradeSkillUI.GetRecipeSchematic is missing.")
		return
	end
	local from, to = string.match(arg or "", "^(%d+)%s+(%d+)$")
	if from then
		from, to = tonumber(from), tonumber(to)
		if to < from then
			from, to = to, from
		end
		rangeProbe(from, to)
	else
		fixedSet()
		Report:Snapshot()
		ns.WC:Print("Recipe check done. See /wc report.")
	end
end
