-- Healing Meter: data collection.
--
-- Turns the player's spellcast, power and health events into raw cast
-- records, grouped in segments (one per fight, plus the casts made
-- between fights). All game access goes through ns.api, so the tests can
-- drive this file with synthetic events.
--
-- Cast record fields (absent = not measured):
--   id   spell ID                      t    start time, s from segment start
--   ct   time spent casting, s         o    1 ok, 2 cancelled, 3 interrupted, 4 failed
--   tg   target name                   cl   mana cost listed by the client
--   cm   mana measured from the pool   bh   bonus healing at cast start
--   cc   spell crit chance             h0   target health % at cast start
--   h1   target health % at delivery   mx   target maximum health
--   dd   damage taken during the cast  dth  target died during the cast
--        (0 = none; absent = health not readable)
--   hl   heal amount (heal event)      cr   heal was critical (with hl)
--   ef   effective healing             nt   target not topped off (ef = full heal)
--   au   index in session.auraSets

local ADDON_NAME, ns = ...

local C = {}
ns.Collector = C

local OK, CANCELLED, INTERRUPTED, FAILED = 1, 2, 3, 4
local HEAL_WINDOW = 0.4    -- s after cast success in which the heal must land
local SAME_FRAME = 0.05    -- s: events this close to cast success belong to it
local MANA_WINDOW = 0.5    -- s after cast success in which the mana must drop
local METER_DELAYS = { 1, 3, 7 }
local STOP_RANK = { [FAILED] = 1, [CANCELLED] = 2, [INTERRUPTED] = 3 }

local session, segment
local sent, current, watch, pendingWatch
local lastOk, lastStopped, lastStoppedAt, channel
local lastMana, manaWait, dropAt, dropAmount
local auraDirty, auraIndex = true, nil

local function round(v, digits)
	if not v then
		return nil
	end
	local m = 10 ^ (digits or 2)
	return math.floor(v * m + 0.5) / m
end

local function changed()
	if ns.OnDataChanged then
		ns.OnDataChanged()
	end
end

------------------------------------------------------------------------
-- Segments
------------------------------------------------------------------------

local function newSegment(combat)
	local A = ns.api
	local s = {
		t = A.Time(), g = A.Now(), combat = combat or nil,
		zone = A.Zone(), itype = A.InstanceType(),
		lv = A.Level(), int = A.Stat(4), spi = A.Stat(5),
		casts = {},
	}
	if combat then
		s.name = A.TargetName()
	end
	session.segments[#session.segments + 1] = s
	return s
end

local function removeSegment(s)
	local list = session.segments
	for i = #list, 1, -1 do
		if list[i] == s then
			table.remove(list, i)
			return
		end
	end
end

local function rememberSpell(id)
	local info = session.spells[id]
	if not info then
		info = {}
		session.spells[id] = info
	end
	if not (info.name and info.sub) then
		-- Asked again while incomplete: spell data may load late.
		local name, sub = ns.api.SpellInfo(id)
		info.name, info.sub = info.name or name, info.sub or sub
	end
end

local function finalize(s, owner)
	if #s.casts == 0 and not s.meter and not s.absorb then
		-- Nothing happened in this segment.
		local list = owner.segments
		for i = #list, 1, -1 do
			if list[i] == s then
				table.remove(list, i)
				break
			end
		end
	end
	changed()
end

local function readMeter(s, owner, attempt)
	local A = ns.api
	A.After(METER_DELAYS[attempt], function()
		if segment and segment.combat or A.InCombat() then
			-- A new fight started: the meter no longer shows this one.
			s.meterState = "missed"
			return finalize(s, owner)
		end
		local heal, reason = A.ReadMeter("heal")
		if heal then
			if next(heal) then
				s.meter = heal
			end
			local absorb = A.ReadMeter("absorb")
			if absorb and next(absorb) then
				s.absorb = absorb
			end
			s.meterState = "ok"
			for id in pairs(heal) do
				if not owner.spells[id] then
					local name, sub = A.SpellInfo(id)
					owner.spells[id] = { name = name, sub = sub }
				end
			end
			finalize(s, owner)
		elseif reason ~= "missing" and reason ~= "disabled" and attempt < #METER_DELAYS then
			-- Secret or unreadable so soon after the fight: try again later.
			readMeter(s, owner, attempt + 1)
		else
			s.meterState = reason or "error"
			finalize(s, owner)
		end
	end)
end

local function closeSegment()
	local s = segment
	segment = nil
	if not s then
		return
	end
	s.dur = round(ns.api.Now() - s.g)
	if s.combat then
		readMeter(s, session, 1)
	elseif #s.casts == 0 then
		removeSegment(s)
	end
end

local function openSegment()
	if not segment then
		segment = newSegment(ns.api.InCombat())
	end
	return segment
end

------------------------------------------------------------------------
-- Heal delivery watch
------------------------------------------------------------------------

local startWatch

local function finishWatch()
	local w = watch
	watch = nil
	if w then
		ns.api.Watch(nil)
	end
	local queued = pendingWatch
	pendingWatch = nil
	if queued and queued == current and queued.unit then
		startWatch(queued.unit, queued)
	end
	local c = w and w.cast
	if not c or not ns.api.SameUnit(w.unit, c.tg) then
		-- No delivered cast, or the unit token now points at someone else.
		return
	end
	if w.heal then
		c.hl = w.heal
		c.cr = w.crit
		if w.base and c.mx then
			c.ef = math.min(w.heal, math.max(0, c.mx - w.base))
		end
	elseif w.up and c.ct > 0 then
		-- No heal event: fall back to the health gain, for spells with a
		-- cast time only (an instant spell may be a periodic heal or a
		-- shield, and the gain would be someone else's).
		c.ef = w.up
		if w.base and c.mx and w.base + w.up < c.mx then
			c.nt = true
		end
	end
end

local function onWatch(kind, action, descriptor, amount)
	local w = watch
	if not w then
		return
	end
	local A = ns.api
	local now = A.Now()
	if kind == "health" then
		if not w.done then
			if A.IsDead(w.unit) then
				w.dead = true
			end
			local pct = A.HealthPct(w.unit)
			if pct then
				w.pct = pct
			end
		end
		local h = A.Health(w.unit)
		if not h then
			return
		end
		if w.last then
			if h < w.last then
				if not w.done then
					w.dd = w.dd + (w.last - h)
				end
			elseif h > w.last then
				if w.done then
					if not w.up then
						w.up = h - w.last
					end
				else
					w.preUp, w.preUpAt, w.preUpBase = h - w.last, now, w.last
				end
			end
		end
		w.last = h
	elseif kind == "combat" and action == "HEAL" and amount then
		if w.done then
			if not w.heal then
				w.heal, w.crit = amount, descriptor == "CRITICAL"
			end
		else
			w.preHeal, w.preCrit, w.preHealAt = amount, descriptor == "CRITICAL", now
		end
	end
end

function startWatch(unit, s)
	local A = ns.api
	watch = { unit = unit, s = s, last = A.Health(unit), pct = s.h0, dd = 0 }
	A.Watch(unit, onWatch)
end

-- Called at cast success: freezes the "before delivery" state.
local function deliver(w, c, now)
	if not ns.api.SameUnit(w.unit, c.tg) then
		-- The unit token (target, mouseover...) changed during the cast:
		-- what was watched is not the cast's target.
		c.h0, c.mx = nil, nil
		watch = nil
		ns.api.Watch(nil)
		return
	end
	w.cast, w.done = c, now
	if w.preHealAt and now - w.preHealAt <= SAME_FRAME then
		w.heal, w.crit = w.preHeal, w.preCrit
	end
	if w.preUpAt and now - w.preUpAt <= SAME_FRAME then
		w.up, w.base = w.preUp, w.preUpBase
	else
		w.base = w.last
	end
	if w.base and c.mx then
		c.h1 = round(w.base / c.mx * 100, 1)
	else
		c.h1 = round(w.pct, 1)
	end
	if w.base then
		c.dd = w.dd -- 0 is a measurement: health was readable and did not drop
	end
	if w.dead then
		c.dth = true
	end
	ns.api.After(HEAL_WINDOW, function()
		if watch == w then
			finishWatch()
		end
	end)
end

------------------------------------------------------------------------
-- Casts
------------------------------------------------------------------------

local function record(s, outcome, castTime)
	local seg = openSegment()
	local c = {
		id = s.id, t = round((s.t0 or s.now) - seg.g), ct = round(castTime), o = outcome,
		tg = s.tg, cl = s.cl, bh = s.bh, cc = round(s.cc), h0 = round(s.h0, 1), mx = s.mx,
	}
	seg.casts[#seg.casts + 1] = c
	rememberSpell(s.id)
	return c
end

local function recordAuras(c)
	if auraDirty then
		auraDirty = false
		auraIndex = nil
		local key = ns.api.Auras()
		if key then
			local sets = session.auraSets
			for i = 1, #sets do
				if sets[i] == key then
					auraIndex = i
					break
				end
			end
			if not auraIndex then
				sets[#sets + 1] = key
				auraIndex = #sets
			end
		end
	end
	c.au = auraIndex
end

local function measureMana(c, now)
	local A = ns.api
	local mana = A.Mana()
	if not (mana and lastMana) then
		return
	end
	if mana < lastMana then
		c.cm = lastMana - mana
		lastMana = mana
	elseif dropAt and now - dropAt <= SAME_FRAME then
		c.cm = dropAmount
		dropAt = nil
	else
		manaWait = c
		A.After(MANA_WINDOW, function()
			if manaWait == c then
				-- The pool was readable and did not drop: a free cast.
				manaWait = nil
				c.cm = 0
			end
		end)
	end
end

local function onSent(target, guid, id)
	if not id or not session then
		return
	end
	local A = ns.api
	local unit = A.UnitForName(target)
	sent = {
		id = id, tg = target, unit = unit, now = A.Now(),
		cl = A.SpellCost(id), bh = A.BonusHealing(), cc = A.CritChance(),
	}
	if unit then
		sent.h0 = A.HealthPct(unit)
		sent.mx = A.HealthMax(unit)
	end
	if not current then
		-- Otherwise this cast is queued behind the one in progress and
		-- its watch starts when it does.
		finishWatch()
		if unit then
			startWatch(unit, sent)
		end
	end
	local mana = A.Mana()
	if mana then
		lastMana = mana
	end
end

local function onStart(guid, id)
	if not id or not session then
		return
	end
	local A = ns.api
	if sent and sent.id == id and not sent.done then
		current = sent
	else
		current = { id = id, now = A.Now(), cl = A.SpellCost(id), bh = A.BonusHealing(), cc = A.CritChance() }
	end
	current.t0 = A.Now()
	current.guid = guid
	if current.unit and not (watch and watch.s == current) then
		if watch and watch.done then
			pendingWatch = current -- let the previous heal land first
		else
			finishWatch()
			startWatch(current.unit, current)
		end
	end
end

local function onSucceeded(id)
	if not id or not session then
		return
	end
	local s
	if current and current.id == id then
		s = current
		current = nil
	elseif sent and sent.id == id and not sent.done then
		s = sent
	else
		return -- not started by the player (proc, passive effect)
	end
	s.done = true
	local now = ns.api.Now()
	local c = record(s, OK, s.t0 and (now - s.t0) or 0)
	lastOk = c
	recordAuras(c)
	measureMana(c, now)
	if watch and watch.s == s then
		deliver(watch, c, now)
	end
end

local function onStop(guid, id, outcome)
	local now = ns.api.Now()
	-- The cast GUID tells a real stop from a failed second key press.
	if current and current.id == id and (not guid or not current.guid or guid == current.guid) then
		local s = current
		current = nil
		s.done = true
		lastStopped = record(s, outcome, now - s.t0)
		lastStoppedAt = now
		if watch and watch.s == s then
			finishWatch()
		end
	elseif lastStopped and lastStopped.id == id and now - lastStoppedAt <= SAME_FRAME
		and STOP_RANK[outcome] > STOP_RANK[lastStopped.o] then
		-- The same stop reported by a second event (their order is not
		-- guaranteed): keep the most specific outcome.
		lastStopped.o = outcome
	end
end

local function onPower()
	local mana = ns.api.Mana()
	if not mana then
		return
	end
	if lastMana and mana < lastMana then
		local drop = lastMana - mana
		if manaWait then
			manaWait.cm = drop
			manaWait = nil
		else
			dropAt, dropAmount = ns.api.Now(), drop
		end
	end
	lastMana = mana
end

------------------------------------------------------------------------
-- Entry points
------------------------------------------------------------------------

function C.OnEvent(event, a, b, c, d)
	if not session then
		return
	end
	if event == "UNIT_POWER_UPDATE" then
		onPower()
	elseif event == "UNIT_AURA" then
		auraDirty = true
	elseif event == "UNIT_SPELLCAST_SENT" then
		onSent(b, c, d)                    -- unit, target, castGUID, spellID
	elseif event == "UNIT_SPELLCAST_START" then
		onStart(b, c)                      -- unit, castGUID, spellID
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		onSucceeded(c)
	elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
		-- d: the interrupting unit (a GUID, or true when it is secret)
		onStop(b, c, (type(d) == "string" or d == true) and INTERRUPTED or CANCELLED)
	elseif event == "UNIT_SPELLCAST_STOP" then
		onStop(b, c, CANCELLED)
	elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_FAILED_QUIET" then
		onStop(b, c, FAILED)
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		if lastOk and lastOk.id == c then
			channel = { cast = lastOk, t0 = ns.api.Now() }
		end
	elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		if channel then
			channel.cast.ct = round(ns.api.Now() - channel.t0)
			channel = nil
		end
	elseif event == "PLAYER_REGEN_DISABLED" then
		closeSegment()
		segment = newSegment(true)
	elseif event == "PLAYER_REGEN_ENABLED" then
		closeSegment()
	elseif event == "ENCOUNTER_START" then
		if segment and segment.combat then
			segment.name = b or segment.name   -- encounterID, encounterName
			segment.boss = true
		end
	end
end

-- Starts collecting into the given session table.
function C.SetSession(s)
	if session and segment then
		segment.dur = round(ns.api.Now() - segment.g)
		if #segment.casts == 0 then
			removeSegment(segment)
		end
	end
	finishWatch()
	session, segment = s, nil
	sent, current, lastOk, lastStopped, channel, manaWait, pendingWatch = nil, nil, nil, nil, nil, nil, nil
	auraDirty = true
end

function C.Session()
	return session
end
