-- Healing Meter: graph data.
--
-- Pure Lua. Each builder turns the selected data into a description the
-- UI can draw:
--   { kind = "bars", labels = {...}, series = { { name, color, values = {...} } } }
--   { kind = "xy", xlabel, ylabel, series = { { name, color, line, points = { { x, y, label } } } } }
-- A missing value is nil and is not drawn.
--
-- ctx: segments, rows (list of { id, label, r, m }), spell (selected ID
-- or nil), label (function(id)).

local ADDON_NAME, ns = ...

local G = {}
ns.Graphs = G

local Stats = ns.Stats

local BLUE, GREEN, ORANGE = { 0.35, 0.65, 1 }, { 0.3, 0.85, 0.4 }, { 1, 0.6, 0.2 }
local NEED_SPELL = "Select a spell rank with the Spell button."

local function bars(ctx, a, b)
	local g = { kind = "bars", labels = {}, series = {
		{ name = a[1], color = a[3], values = {} },
		b and { name = b[1], color = b[3], values = {} } or nil,
	} }
	for _, row in ipairs(ctx.rows) do
		local va, vb = row.m[a[2]], b and row.m[b[2]]
		if va or vb then
			local i = #g.labels + 1
			g.labels[i] = row.label
			g.series[1].values[i] = va
			if b then
				g.series[2].values[i] = vb
			end
		end
	end
	return g
end

local function histogram(name, color, values, lo, hi, buckets)
	local counts = {}
	for i = 1, buckets do
		counts[i] = 0
	end
	local width = (hi - lo) / buckets
	for _, v in ipairs(values) do
		local i = math.floor((v - lo) / width) + 1
		if i < 1 then i = 1 end
		if i > buckets then i = buckets end
		counts[i] = counts[i] + 1
	end
	return { name = name .. " (n=" .. #values .. ")", color = color, values = counts }
end

local function percentLabels()
	local labels = {}
	for i = 1, 10 do
		labels[i] = ("%d-%d%%"):format((i - 1) * 10, i * 10)
	end
	return labels
end

-- Calls fn(cast, segment, clock) for every successful cast matching the
-- selected spell; clock is the active time before the segment, in s.
local function eachCast(ctx, fn)
	local clock = 0
	for _, seg in ipairs(ctx.segments) do
		for _, c in ipairs(seg.casts) do
			if c.o == 1 and (not ctx.spell or c.id == ctx.spell) then
				fn(c, seg, clock)
			end
		end
		local last = seg.casts[#seg.casts]
		clock = clock + (seg.dur or (last and (last.t or 0) + (last.ct or 0)) or 0)
	end
end

local builders = {}

builders[1] = { "HP/mana by spell rank", function(ctx)
	return bars(ctx, { "Effective HPM", "effHPM", GREEN }, { "Raw HPM", "rawHPM", BLUE })
end }

builders[2] = { "HP/s by spell rank", function(ctx)
	local g = bars(ctx, { "Effective HPS (cast time)", "effHPS", GREEN }, { "Raw HPS (cast time)", "rawHPS", BLUE })
	g.note = "Instant spells have no cast-time HPS."
	return g
end }

builders[3] = { "Effective HPM versus overhealing", function(ctx)
	local points = {}
	for _, row in ipairs(ctx.rows) do
		if row.m.effHPM and row.m.overPct then
			points[#points + 1] = { row.m.overPct, row.m.effHPM, row.label }
		end
	end
	return { kind = "xy", xlabel = "Overhealing %", ylabel = "Effective HPM",
		series = { { name = "Spell ranks", color = GREEN, points = points } },
		note = "Needs per-cast heal samples (overhealing is not in the damage meter)." }
end }

builders[4] = { "Healing coefficient versus character level", function(ctx)
	if not ctx.spell then
		return { kind = "xy", series = {}, note = NEED_SPELL }
	end
	local points = {}
	for _, entry in ipairs(Stats.Coefficient(ctx.segments, ctx.spell).levels) do
		points[#points + 1] = { entry.level, entry.fit.slope, "n=" .. entry.fit.n }
	end
	return { kind = "xy", xlabel = "Character level", ylabel = "Measured coefficient",
		series = { { name = ctx.label(ctx.spell), color = ORANGE, line = true, points = points } },
		note = "One point per level with at least two bonus healing values." }
end }

builders[5] = { "Healing output versus bonus healing", function(ctx)
	if not ctx.spell then
		return { kind = "xy", series = {}, note = NEED_SPELL }
	end
	local co = Stats.Coefficient(ctx.segments, ctx.spell)
	local series = { { name = co.critUnknown and "Health gain (crit unknown)" or "Non-critical heals",
		color = BLUE, points = co.points } }
	if co.fit then
		local f = co.fit
		series[2] = { name = ("Fit: %.1f + %.3f x bonus"):format(f.intercept, f.slope), color = ORANGE, line = true,
			points = { { f.xMin, f.intercept + f.slope * f.xMin }, { f.xMax, f.intercept + f.slope * f.xMax } } }
	end
	return { kind = "xy", xlabel = "Bonus healing", ylabel = "Heal amount", series = series }
end }

builders[6] = { "Healing efficiency versus critical chance", function(ctx)
	local points = {}
	for _, seg in ipairs(ctx.segments) do
		local sum, n = 0, 0
		for _, c in ipairs(seg.casts) do
			if c.o == 1 and c.cc and (not ctx.spell or c.id == ctx.spell) then
				sum, n = sum + c.cc, n + 1
			end
		end
		if n > 0 then
			local agg = Stats.Aggregate({ seg }, { spell = ctx.spell, names = ctx.names, gcd = ctx.gcd })
			local hpm = Stats.Metrics(agg.total, ctx.gcd).effHPM
			if hpm then
				points[#points + 1] = { sum / n, hpm }
			end
		end
	end
	return { kind = "xy", xlabel = "Spell critical chance %", ylabel = "Effective HPM",
		series = { { name = "One point per segment", color = GREEN, points = points } } }
end }

builders[7] = { "Cumulative effective healing over time", function(ctx)
	local points, total, clock = { { 0, 0 } }, 0, 0
	for _, seg in ipairs(ctx.segments) do
		local last = seg.casts[#seg.casts]
		local dur = seg.dur or (last and (last.t or 0) + (last.ct or 0)) or 0
		if seg.meterState == "ok" then
			-- The meter has no timestamps: the fight's total lands at its end.
			local agg = Stats.Aggregate({ seg }, { spell = ctx.spell, names = ctx.names })
			total = total + agg.total.eff + agg.total.absorb
			points[#points + 1] = { clock + dur, total }
		else
			for _, c in ipairs(seg.casts) do
				if c.o == 1 and c.ef and (not ctx.spell or c.id == ctx.spell) then
					total = total + c.ef
					points[#points + 1] = { clock + (c.t or 0) + (c.ct or 0), total }
				end
			end
		end
		clock = clock + dur
	end
	return { kind = "xy", xlabel = "Active time (s)", ylabel = "Effective healing",
		series = { { name = "Effective healing", color = GREEN, line = true, points = points } },
		note = "Fights read from the damage meter add their total at the end of the fight." }
end }

builders[8] = { "Cumulative mana consumption over time", function(ctx)
	local points, total = { { 0, 0 } }, 0
	eachCast(ctx, function(c, _, clock)
		local mana = c.cm or c.cl
		if mana then
			total = total + mana
			points[#points + 1] = { clock + (c.t or 0) + (c.ct or 0), total }
		end
	end)
	return { kind = "xy", xlabel = "Active time (s)", ylabel = "Mana spent",
		series = { { name = "Mana spent", color = BLUE, line = true, points = points } } }
end }

builders[9] = { "Overhealing distribution by spell rank", function(ctx)
	if not ctx.spell then
		local g = bars(ctx, { "Overhealing %", "overPct", ORANGE })
		g.note = "Select a spell rank to see its per-cast distribution."
		return g
	end
	local values = {}
	eachCast(ctx, function(c)
		if c.hl and c.ef and c.hl > 0 then
			values[#values + 1] = (c.hl - c.ef) / c.hl * 100
		end
	end)
	return { kind = "bars", labels = percentLabels(),
		series = { histogram("Casts by overhealing %", ORANGE, values, 0, 100, 10) } }
end }

builders[10] = { "Target health at cast start and at delivery", function(ctx)
	local start, delivery = {}, {}
	eachCast(ctx, function(c)
		if c.h0 then start[#start + 1] = c.h0 end
		if c.h1 then delivery[#delivery + 1] = c.h1 end
	end)
	return { kind = "bars", labels = percentLabels(), series = {
		histogram("At cast start", BLUE, start, 0, 100, 10),
		histogram("At delivery", GREEN, delivery, 0, 100, 10),
	} }
end }

G.count = #builders

function G.Title(index)
	return builders[index][1]
end

function G.Build(index, ctx)
	local g = builders[index][2](ctx)
	g.title = builders[index][1]
	return g
end
