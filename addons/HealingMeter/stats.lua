-- Healing Meter: statistics.
--
-- Pure Lua, no game API: takes the raw segments written by the collector
-- and computes totals and metrics on demand. Nothing computed here is
-- stored. A metric that cannot be computed from the data is nil, never 0.
--
-- Where healing comes from, per segment:
--   * fights with a damage meter reading: the meter's total per spell
--     (effective healing), set against every successful cast of the fight;
--   * anything else, or when filtering by target: the casts that have a
--     per-cast sample, set against those casts only.
-- Ratios are always accumulated totals divided by accumulated totals.

local ADDON_NAME, ns = ...

local S = {}
ns.Stats = S

local OK, CANCELLED, INTERRUPTED = 1, 2, 3

local function newRow(id)
	return {
		id = id,
		casts = 0, cancelled = 0, interrupted = 0, failed = 0,
		time = 0, wasteTime = 0,
		mana = 0, manaN = 0, manaMeasured = 0, manaUnknown = 0,
		-- per-cast heal samples (heal events)
		raw = 0, rawN = 0, rawMana = 0, rawManaUnknown = 0, rawTime = 0,
		crits = 0, sumNormal = 0, nNormal = 0, sumCrit = 0, nCrit = 0,
		over = 0, overRaw = 0, overN = 0,
		-- effective healing and the casts it is set against (the basis)
		eff = 0, effMeter = 0, effN = 0, absorb = 0,
		bCasts = 0, bMana = 0, bManaUnknown = 0, bTime = 0, bSlots = 0,
		meterSegs = 0, encTime = 0,
		-- responsiveness
		hp0 = 0, hp0N = 0, hp1 = 0, hp1N = 0, miss0 = 0, miss0N = 0, miss1 = 0, miss1N = 0,
		dmg = 0, dmgN = 0, deaths = 0, interval = 0, intervalN = 0,
		targets = {},
	}
end

local function newSub()
	return { casts = 0, mana = 0, manaUnknown = 0, time = 0, slots = 0,
		ef = 0, efN = 0, efMana = 0, efManaUnknown = 0, efTime = 0, efSlots = 0 }
end

-- The meter may report a heal under another spell ID than the one cast.
-- When exactly one spell cast in the segment has the same name, the
-- amount goes to that spell; otherwise it stays on its own row.
local function resolve(id, castIds, names)
	if castIds[id] or not names then
		return id
	end
	local name = names[id]
	if not name then
		return id
	end
	local found
	for castId in pairs(castIds) do
		if names[castId] == name then
			if found then
				return id
			end
			found = castId
		end
	end
	return found or id
end

-- Sum of rows (any table of rows). Fight time is not additive across
-- spells: the caller sets encTime.
function S.Sum(rows)
	local total = newRow(0)
	for _, r in pairs(rows) do
		for key, value in pairs(r) do
			if type(value) == "number" and key ~= "id" and key ~= "min" and key ~= "max" then
				total[key] = total[key] + value
			end
		end
		if r.min and (not total.min or r.min < total.min) then total.min = r.min end
		if r.max and (not total.max or r.max > total.max) then total.max = r.max end
		for name in pairs(r.targets) do
			total.targets[name] = true
		end
	end
	return total
end

-- segments: list of segment tables.
-- opts: gcd (s), spell (ID filter), target (name filter), names ({ id = name }).
-- Returns { rows = { [id] = row }, total = row, encTime = s, segments = n }.
function S.Aggregate(segments, opts)
	opts = opts or {}
	local gcd = opts.gcd or 1.5
	local rows = {}
	local encTime = 0

	local function row(id)
		local r = rows[id]
		if not r then
			r = newRow(id)
			rows[id] = r
		end
		return r
	end

	for _, seg in ipairs(segments) do
		local per, castIds = {}, {}
		local prevEnd
		for _, c in ipairs(seg.casts) do
			local finish = (c.t or 0) + (c.ct or 0)
			local gap
			if c.o == OK then
				castIds[c.id] = true
				gap = prevEnd and (finish - prevEnd)
				prevEnd = finish
			end
			if (not opts.target or c.tg == opts.target) and (not opts.spell or c.id == opts.spell) then
				local r = row(c.id)
				local ct = c.ct or 0
				if c.o == OK then
					local p = per[c.id]
					if not p then
						p = newSub()
						per[c.id] = p
					end
					local mana = c.cm or c.cl
					local slot = ct > gcd and ct or gcd
					r.casts = r.casts + 1
					r.time = r.time + ct
					p.casts, p.time, p.slots = p.casts + 1, p.time + ct, p.slots + slot
					if mana then
						r.mana, r.manaN = r.mana + mana, r.manaN + 1
						p.mana = p.mana + mana
						if c.cm then
							r.manaMeasured = r.manaMeasured + 1
						end
					else
						r.manaUnknown = r.manaUnknown + 1
						p.manaUnknown = p.manaUnknown + 1
					end
					if c.tg then
						r.targets[c.tg] = true
					end
					if c.hl then
						r.raw, r.rawN, r.rawTime = r.raw + c.hl, r.rawN + 1, r.rawTime + ct
						if mana then
							r.rawMana = r.rawMana + mana
						else
							r.rawManaUnknown = r.rawManaUnknown + 1
						end
						if c.cr then
							r.crits, r.sumCrit, r.nCrit = r.crits + 1, r.sumCrit + c.hl, r.nCrit + 1
						else
							r.sumNormal, r.nNormal = r.sumNormal + c.hl, r.nNormal + 1
						end
						if not r.min or c.hl < r.min then r.min = c.hl end
						if not r.max or c.hl > r.max then r.max = c.hl end
						if c.ef then
							r.over, r.overRaw, r.overN = r.over + (c.hl - c.ef), r.overRaw + c.hl, r.overN + 1
						end
					end
					if c.ef then
						p.ef, p.efN, p.efTime, p.efSlots = p.ef + c.ef, p.efN + 1, p.efTime + ct, p.efSlots + slot
						if mana then
							p.efMana = p.efMana + mana
						else
							p.efManaUnknown = p.efManaUnknown + 1
						end
					end
					if c.h0 then
						r.hp0, r.hp0N = r.hp0 + c.h0, r.hp0N + 1
						if c.mx then
							r.miss0, r.miss0N = r.miss0 + (1 - c.h0 / 100) * c.mx, r.miss0N + 1
						end
					end
					if c.h1 then
						r.hp1, r.hp1N = r.hp1 + c.h1, r.hp1N + 1
						if c.mx then
							r.miss1, r.miss1N = r.miss1 + (1 - c.h1 / 100) * c.mx, r.miss1N + 1
						end
					end
					if c.dd then
						r.dmg, r.dmgN = r.dmg + c.dd, r.dmgN + 1
					end
					if c.dth then
						r.deaths = r.deaths + 1
					end
					if gap then
						r.interval, r.intervalN = r.interval + gap, r.intervalN + 1
					end
				else
					if c.o == CANCELLED then
						r.cancelled = r.cancelled + 1
					elseif c.o == INTERRUPTED then
						r.interrupted = r.interrupted + 1
					else
						r.failed = r.failed + 1
					end
					r.wasteTime = r.wasteTime + ct
				end
			end
		end

		local useMeter = seg.meterState == "ok" and not opts.target
		if useMeter then
			local dur = seg.dur or 0
			encTime = encTime + dur
			local touched = {}
			for id, p in pairs(per) do
				local r = row(id)
				r.bCasts, r.bMana, r.bManaUnknown = r.bCasts + p.casts, r.bMana + p.mana, r.bManaUnknown + p.manaUnknown
				r.bTime, r.bSlots = r.bTime + p.time, r.bSlots + p.slots
				touched[id] = true
			end
			for id, amount in pairs(seg.meter or {}) do
				local target = resolve(id, castIds, opts.names)
				if not opts.spell or target == opts.spell then
					local r = row(target)
					r.eff, r.effMeter = r.eff + amount, r.effMeter + amount
					touched[target] = true
				end
			end
			for id, amount in pairs(seg.absorb or {}) do
				local target = resolve(id, castIds, opts.names)
				if not opts.spell or target == opts.spell then
					row(target).absorb = row(target).absorb + amount
					touched[target] = true
				end
			end
			for id in pairs(touched) do
				local r = rows[id]
				r.meterSegs, r.effN, r.encTime = r.meterSegs + 1, r.effN + 1, r.encTime + dur
			end
		else
			for id, p in pairs(per) do
				if p.efN > 0 then
					local r = row(id)
					r.eff, r.effN = r.eff + p.ef, r.effN + p.efN
					r.bCasts, r.bMana, r.bManaUnknown = r.bCasts + p.efN, r.bMana + p.efMana,
						r.bManaUnknown + p.efManaUnknown
					r.bTime, r.bSlots = r.bTime + p.efTime, r.bSlots + p.efSlots
				end
			end
		end
	end

	local total = S.Sum(rows)
	total.encTime = encTime

	return { rows = rows, total = total, encTime = encTime, segments = #segments }
end

local function div(a, b)
	if a and b and b > 0 then
		return a / b
	end
end

-- Derived metrics of one row. nil = not available from the data.
function S.Metrics(r, gcd)
	gcd = gcd or 1.5
	local m = {}
	local healed = r.effN > 0 or r.absorb > 0
	local effTotal = healed and (r.eff + r.absorb) or nil

	m.casts = r.casts
	m.mana = r.manaN > 0 and r.mana or nil
	m.avgCost = div(r.mana, r.manaN)
	m.manaListedPct = r.manaN > 0 and (r.manaN - r.manaMeasured) / r.manaN * 100 or nil

	m.raw = r.rawN > 0 and r.raw or nil
	m.eff = r.effN > 0 and r.eff or nil
	m.absorb = r.absorb > 0 and r.absorb or nil
	m.effTotal = effTotal

	m.rawHPM = r.rawManaUnknown == 0 and r.rawN > 0 and div(r.raw, r.rawMana) or nil
	m.effHPM = r.bManaUnknown == 0 and div(effTotal, r.bMana) or nil
	m.rawHPS = r.rawN > 0 and div(r.raw, r.rawTime) or nil
	m.effHPS = div(effTotal, r.bTime)
	m.encHPS = r.meterSegs > 0 and div(r.effMeter + r.absorb, r.encTime) or nil
	m.avgEff = div(effTotal, r.bCasts)
	local perSlot = div(effTotal, r.bSlots)
	m.effPerGCD = perSlot and perSlot * gcd

	m.over = r.overN > 0 and r.over or nil
	m.overPct = r.overRaw > 0 and r.over / r.overRaw * 100 or nil
	m.avgWaste = div(r.over, r.overN)
	m.manaWasted = m.overPct and m.mana and m.mana * m.overPct / 100 or nil

	m.critPct = r.rawN > 0 and r.crits / r.rawN * 100 or nil
	m.avgNormal = div(r.sumNormal, r.nNormal)
	m.avgCrit = div(r.sumCrit, r.nCrit)
	m.min, m.max = r.min, r.max

	m.delay = div(r.time, r.casts)
	m.hp0 = div(r.hp0, r.hp0N)
	m.hp1 = div(r.hp1, r.hp1N)
	m.miss0 = div(r.miss0, r.miss0N)
	m.miss1 = div(r.miss1, r.miss1N)
	m.dmg = div(r.dmg, r.dmgN)
	m.deaths = r.hp1N > 0 and r.deaths or nil
	m.interval = div(r.interval, r.intervalN)
	m.wasteTime = r.wasteTime
	return m
end

-- Mana needed to deliver `amount` effective healing at a measured
-- effective HPM. A projection, not a measurement.
function S.EquivalentMana(effHPM, amount)
	if effHPM and effHPM > 0 and amount then
		return amount / effHPM
	end
end

-- n, mean, sample standard deviation, standard error of the mean.
function S.MeanSd(values)
	local n = #values
	if n == 0 then
		return 0
	end
	local sum = 0
	for i = 1, n do
		sum = sum + values[i]
	end
	local mean = sum / n
	if n < 2 then
		return n, mean
	end
	local ss = 0
	for i = 1, n do
		ss = ss + (values[i] - mean) ^ 2
	end
	local sd = math.sqrt(ss / (n - 1))
	return n, mean, sd, sd / math.sqrt(n)
end

-- Ordinary least squares of y on x. points: list of { x, y }.
-- Returns nil when the slope is not identified (fewer than 2 points or a
-- single x value). Standard errors need at least 3 points.
function S.Regress(points)
	local n = #points
	if n < 2 then
		return nil
	end
	local sx, sy = 0, 0
	for i = 1, n do
		sx, sy = sx + points[i][1], sy + points[i][2]
	end
	local mx, my = sx / n, sy / n
	local sxx, sxy, syy = 0, 0, 0
	for i = 1, n do
		local dx, dy = points[i][1] - mx, points[i][2] - my
		sxx, sxy, syy = sxx + dx * dx, sxy + dx * dy, syy + dy * dy
	end
	if sxx <= 0 then
		return nil
	end
	local fit = { n = n, slope = sxy / sxx }
	fit.intercept = my - fit.slope * mx
	fit.xMin, fit.xMax = points[1][1], points[1][1]
	for i = 2, n do
		local x = points[i][1]
		if x < fit.xMin then fit.xMin = x end
		if x > fit.xMax then fit.xMax = x end
	end
	if n >= 3 then
		local sse = syy - fit.slope * sxy
		if sse < 0 then
			sse = 0
		end
		local s2 = sse / (n - 2)
		fit.seSlope = math.sqrt(s2 / sxx)
		fit.seIntercept = math.sqrt(s2 * (1 / n + mx * mx / sxx))
		fit.r2 = syy > 0 and (1 - sse / syy) or nil
	end
	return fit
end

-- Healing coefficient of one spell rank: heal amount regressed on bonus
-- healing. The slope is the measured coefficient, the intercept the
-- measured base heal. No game formula is assumed.
--
-- Samples: non-critical heals from heal events. When there are none, the
-- health-gain samples of targets that were not topped off are used
-- instead; their critical status is unknown (result.critUnknown).
function S.Coefficient(segments, spellId)
	local normal, gain, byLevel = {}, {}, {}
	for _, seg in ipairs(segments) do
		for _, c in ipairs(seg.casts) do
			if c.id == spellId and c.o == OK and c.bh then
				if c.hl then
					if not c.cr then
						normal[#normal + 1] = { c.bh, c.hl }
						if seg.lv then
							byLevel[seg.lv] = byLevel[seg.lv] or {}
							table.insert(byLevel[seg.lv], { c.bh, c.hl })
						end
					end
				elseif c.ef and c.nt then
					gain[#gain + 1] = { c.bh, c.ef }
				end
			end
		end
	end
	local result = { nNormal = #normal, nGain = #gain }
	if #normal > 0 then
		result.points = normal
	else
		result.points = gain
		result.critUnknown = #gain > 0 or nil
	end
	result.fit = S.Regress(result.points)
	local values = {}
	for i, p in ipairs(result.points) do
		values[i] = p[2]
	end
	result.n, result.mean, result.sd, result.sem = S.MeanSd(values)
	result.levels = {}
	for level, points in pairs(byLevel) do
		local fit = S.Regress(points)
		if fit then
			result.levels[#result.levels + 1] = { level = level, fit = fit }
		end
	end
	table.sort(result.levels, function(a, b) return a.level < b.level end)
	return result
end
