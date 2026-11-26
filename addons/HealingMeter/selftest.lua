-- Healing Meter: self-test of the statistics on synthetic data.
--
-- Run in game with /hm test, or outside the game with run-tests.lua.
-- Every expected value below is worked out by hand from the synthetic
-- casts, so a failure means the statistics changed.

local ADDON_NAME, ns = ...

local function cast(fields)
	fields.o = fields.o or 1
	return fields
end

-- A fight with a damage meter reading (60 s).
local function fight()
	return { combat = true, dur = 60, lv = 60, meterState = "ok",
		meter = { [100] = 3000, [200] = 2400 }, absorb = { [300] = 900 },
		casts = {
			cast({ id = 100, t = 0, ct = 3, cl = 400, cm = 380, tg = "Bob" }),
			cast({ id = 100, t = 4, ct = 1.5, cl = 400, o = 2 }),
			cast({ id = 100, t = 6, ct = 3, cl = 400 }),
			cast({ id = 200, t = 10, ct = 1.5, cl = 200 }),
			cast({ id = 200, t = 12, ct = 1.5, cl = 200 }),
			cast({ id = 200, t = 14, ct = 1.5, cl = 200 }),
			cast({ id = 300, t = 16, ct = 0, cl = 500 }),
		} }
end

-- Casts out of combat, each with its own heal sample.
local function samples()
	return { lv = 60, casts = {
		cast({ id = 200, t = 0, ct = 1.5, cl = 200, bh = 100, hl = 900, cr = false, ef = 600,
			h0 = 50, h1 = 40, mx = 2000, dd = 200 }),
		cast({ id = 200, t = 2, ct = 1.5, cl = 200, bh = 100, hl = 1350, cr = true, ef = 1350 }),
		cast({ id = 200, t = 4, ct = 1.5, cl = 200, bh = 300, hl = 1000, cr = false, ef = 1000 }),
		cast({ id = 200, t = 6, ct = 1.5, cl = 200, bh = 200, hl = 950, cr = false, ef = 950 }),
	} }
end

function ns.SelfTest()
	local Stats, Graphs = ns.Stats, ns.Graphs
	local passed, failures = 0, {}

	local function check(name, got, want)
		local ok
		if type(want) == "number" and type(got) == "number" then
			ok = math.abs(got - want) <= 1e-6 * math.max(1, math.abs(want))
		else
			ok = got == want
		end
		if ok then
			passed = passed + 1
		else
			failures[#failures + 1] = ("%s: got %s, expected %s"):format(name, tostring(got), tostring(want))
		end
	end

	-- Meter-based fight.
	local agg = Stats.Aggregate({ fight() }, { gcd = 1.5 })
	local big = Stats.Metrics(agg.rows[100], 1.5)
	check("big casts", big.casts, 2)
	check("big cancelled", agg.rows[100].cancelled, 1)
	check("big wasted time", big.wasteTime, 1.5)
	check("big mana", big.mana, 780)
	check("big avg cost", big.avgCost, 390)
	check("big listed share", big.manaListedPct, 50)
	check("big eff HPM", big.effHPM, 3000 / 780)
	check("big eff HPS", big.effHPS, 500)
	check("big encounter HPS", big.encHPS, 50)
	check("big avg eff", big.avgEff, 1500)
	check("big eff per GCD", big.effPerGCD, 750)
	check("big raw HPM unavailable", big.rawHPM, nil)
	check("big overheal unavailable", big.overPct, nil)
	check("big crit unavailable", big.critPct, nil)
	check("big delay", big.delay, 3)
	local fast = Stats.Metrics(agg.rows[200], 1.5)
	check("fast eff HPM", fast.effHPM, 4)
	check("fast eff HPS", fast.effHPS, 2400 / 4.5)
	check("fast eff per GCD", fast.effPerGCD, 800)
	local shield = Stats.Metrics(agg.rows[300], 1.5)
	check("shield direct heal (the meter read none)", shield.eff, 0)
	check("shield absorb", shield.absorb, 900)
	check("shield HPM", shield.effHPM, 1.8)
	check("shield cast-time HPS unavailable", shield.effHPS, nil)
	local total = Stats.Metrics(agg.total, 1.5)
	check("total eff HPM", total.effHPM, 6300 / 1880)
	check("total encounter HPS", total.encHPS, 105)

	-- A target filter cannot use the meter: no healing, not zero healing.
	local byTarget = Stats.Aggregate({ fight() }, { target = "Bob" })
	check("target filter casts", byTarget.rows[100].casts, 1)
	check("target filter eff unavailable", Stats.Metrics(byTarget.rows[100]).eff, nil)

	-- Per-cast samples.
	local s = Stats.Metrics(Stats.Aggregate({ samples() }).rows[200])
	check("sample raw", s.raw, 4200)
	check("sample raw HPM", s.rawHPM, 5.25)
	check("sample eff HPM", s.effHPM, 3900 / 800)
	check("sample raw HPS", s.rawHPS, 700)
	check("sample overheal %", s.overPct, 300 / 4200 * 100)
	check("sample avg waste", s.avgWaste, 75)
	check("sample mana wasted", s.manaWasted, 800 * 300 / 4200)
	check("sample crit %", s.critPct, 25)
	check("sample avg normal", s.avgNormal, 950)
	check("sample avg crit", s.avgCrit, 1350)
	check("sample min", s.min, 900)
	check("sample max", s.max, 1350)
	check("sample hp at start", s.hp0, 50)
	check("sample hp at delivery", s.hp1, 40)
	check("sample missing at start", s.miss0, 1000)
	check("sample missing at delivery", s.miss1, 1200)
	check("sample damage in cast", s.dmg, 200)
	check("sample interval", s.interval, 2)

	-- Totals are accumulated, not averaged: 6300 healing for 1400 mana.
	local both = Stats.Metrics(Stats.Aggregate({ fight(), samples() }).rows[200])
	check("combined eff HPM", both.effHPM, 4.5)

	-- A cast with no known mana cost makes HPM unavailable.
	local unknown = samples()
	unknown.casts[1].cl = nil
	local u = Stats.Metrics(Stats.Aggregate({ unknown }).rows[200])
	check("unknown mana: eff HPM unavailable", u.effHPM, nil)
	check("unknown mana: raw HPM unavailable", u.rawHPM, nil)

	-- The meter reports a heal under another ID with the same spell name.
	local renew = { combat = true, dur = 30, meterState = "ok", meter = { [401] = 1200 },
		casts = { cast({ id = 400, t = 0, ct = 0, cl = 300 }) } }
	local named = Stats.Aggregate({ renew }, { names = { [400] = "Renew", [401] = "Renew" } })
	check("name merge row", named.rows[401], nil)
	check("name merge HPM", Stats.Metrics(named.rows[400]).effHPM, 4)

	-- A fight whose meter could not be read has no healing.
	local blind = fight()
	blind.meterState, blind.meter, blind.absorb = "secret", nil, nil
	check("unread meter", Stats.Metrics(Stats.Aggregate({ blind }).rows[100]).effHPM, nil)

	-- Regression and uncertainty.
	local fit = Stats.Regress({ { 0, 1 }, { 1, 3 }, { 2, 4 }, { 3, 8 } })
	check("fit slope", fit.slope, 2.2)
	check("fit intercept", fit.intercept, 0.7)
	check("fit slope SE", fit.seSlope, math.sqrt(0.9 / 5))
	check("fit intercept SE", fit.seIntercept, math.sqrt(0.9 * 0.7))
	check("fit r2", fit.r2, 1 - 1.8 / 26)
	check("fit needs two x values", Stats.Regress({ { 1, 1 }, { 1, 2 } }), nil)
	local n, mean, sd, sem = Stats.MeanSd({ 2, 4, 4, 4, 5, 5, 7, 9 })
	check("mean n", n, 8)
	check("mean", mean, 5)
	check("sd", sd, math.sqrt(32 / 7))
	check("sem", sem, math.sqrt(32 / 7) / math.sqrt(8))

	-- Coefficient: non-critical heals 900, 950, 1000 at bonus 100, 200, 300.
	local co = Stats.Coefficient({ samples() }, 200)
	check("coefficient samples", co.nNormal, 3)
	check("coefficient", co.fit.slope, 0.5)
	check("coefficient base", co.fit.intercept, 850)
	check("coefficient crit known", co.critUnknown, nil)
	check("coefficient by level", co.levels[1].level, 60)

	check("equivalent mana", Stats.EquivalentMana(4, 10000), 2500)
	check("equivalent mana unavailable", Stats.EquivalentMana(nil, 10000), nil)

	-- Every graph builds from the same data.
	local segments = { fight(), samples() }
	local data = Stats.Aggregate(segments)
	local rows = {}
	for id, r in pairs(data.rows) do
		rows[#rows + 1] = { id = id, label = "Spell " .. id, r = r, m = Stats.Metrics(r) }
	end
	table.sort(rows, function(a, b) return a.id < b.id end)
	for i = 1, Graphs.count do
		for _, spell in ipairs({ false, 200 }) do
			local ok, g = pcall(Graphs.Build, i, { segments = segments, rows = rows, spell = spell or nil,
				label = function(id) return "Spell " .. id end })
			check(("graph %d builds (%s)"):format(i, tostring(spell)), ok and type(g.series), "table")
		end
	end
	local hpm = Graphs.Build(1, { segments = segments, rows = rows })
	check("graph HPM value", hpm.series[1].values[2], 4.5)
	local cumulative = Graphs.Build(7, { segments = segments, rows = rows })
	local points = cumulative.series[1].points
	check("graph cumulative healing", points[#points][2], 6300 + 3900)

	return passed, failures
end
