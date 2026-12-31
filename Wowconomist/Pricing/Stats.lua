-- Pure price statistics (no WoW API): market value from a set of listings.
local _, ns = ...

local Stats = {}
ns.Stats = Stats

Stats.CHEAPEST_SHARE = 0.15 -- consider the cheapest 15% of quantity...
Stats.MIN_LISTINGS = 3 -- ...but at least this many listings
Stats.OUTLIER_FACTOR = 1.5 -- drop listings priced above 1.5x the subset median

-- units: array of unit prices (copper), qtys: parallel array of quantities.
-- Returns marketValue, minUnit, totalQty (all nil when there is nothing priced).
function Stats.Market(units, qtys)
	local n = #units
	if n == 0 then
		return nil
	end
	local idx = {}
	local total = 0
	for i = 1, n do
		idx[i] = i
		total = total + qtys[i]
	end
	table.sort(idx, function(a, b)
		return units[a] < units[b]
	end)

	-- Cheapest share of quantity, with a floor on the number of listings. Once the listing floor is met,
	-- only the part of the boundary listing needed to reach the share is taken, so one huge expensive
	-- stack cannot dominate the result.
	local target = total * Stats.CHEAPEST_SHARE
	local subset, take, acc = {}, {}, 0
	for k = 1, n do
		local i = idx[k]
		local q = qtys[i]
		if #subset >= Stats.MIN_LISTINGS and acc + q > target then
			q = math.max(target - acc, 0)
		end
		if q > 0 then
			subset[#subset + 1] = i
			take[#take + 1] = q
			acc = acc + q
		end
		if acc >= target and #subset >= Stats.MIN_LISTINGS then
			break
		end
	end

	-- Quantity-weighted median of the subset.
	local half, run, median = acc / 2, 0, units[subset[1]]
	for k, i in ipairs(subset) do
		run = run + take[k]
		if run >= half then
			median = units[i]
			break
		end
	end

	-- Weighted mean of the subset after dropping outliers above the median.
	local limit = median * Stats.OUTLIER_FACTOR
	local sum, q = 0, 0
	for k, i in ipairs(subset) do
		if units[i] <= limit then
			sum = sum + units[i] * take[k]
			q = q + take[k]
		end
	end
	local market = q > 0 and math.floor(sum / q + 0.5) or median
	return market, units[idx[1]], total
end
