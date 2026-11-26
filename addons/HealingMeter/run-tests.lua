-- Healing Meter: tests outside the game.
--
--   cd addons/HealingMeter && lua run-tests.lua
--
-- Runs the statistics self-test, then drives the collector with synthetic
-- game events through a fake ns.api, and checks the records it writes.
-- Not listed in the .toc: the game never loads this file.

local ns = {}
local function load(file)
	local chunk = assert(loadfile(file))
	chunk("HealingMeter", ns)
end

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

------------------------------------------------------------------------
-- Fake game
------------------------------------------------------------------------

local game = { now = 100, timers = {}, health = {}, max = {}, mana = 1000, bonus = 100, combat = false,
	readable = true, meter = nil, meterReason = nil, meterReads = 0 }

local api = {}
ns.api = api
function api.Now() return game.now end
function api.Time() return 1700000000 + math.floor(game.now) end
function api.After(seconds, fn) table.insert(game.timers, { at = game.now + seconds, fn = fn }) end
function api.Health(unit) return game.readable and game.health[unit] or nil end
function api.HealthMax(unit) return game.max[unit] end
function api.HealthPct(unit)
	local h, m = api.Health(unit), api.HealthMax(unit)
	return h and m and h / m * 100 or nil
end
function api.IsDead(unit) return game.health[unit] == 0 end
function api.Mana() return game.readable and game.mana or nil end
function api.Level() return 60 end
function api.Stat() return 200 end
function api.BonusHealing() return game.bonus end
function api.CritChance() return 10 end
function api.InCombat() return game.combat end
function api.Zone() return "Test Zone" end
function api.InstanceType() return "none" end
function api.TargetName() return "Boar" end
function api.UnitForName(name) return name == "Me" and "player" or nil end
function api.SameUnit(unit) return unit == "player" and not game.retargeted end
function api.Auras() return "1,2" end
function api.SpellCost() return 210 end
function api.SpellInfo(id) return "Spell" .. id, "Rank 1" end
function api.Watch(unit, handler) game.watch = unit and handler or nil end
function api.ReadMeter(kind)
	game.meterReads = game.meterReads + 1
	if kind == "absorb" then return {} end
	return game.meter, game.meterReason
end

local function advance(seconds)
	local target = game.now + seconds
	while true do
		local nextIndex
		for i, timer in ipairs(game.timers) do
			if timer.at <= target and (not nextIndex or timer.at < game.timers[nextIndex].at) then
				nextIndex = i
			end
		end
		if not nextIndex then
			break
		end
		local timer = table.remove(game.timers, nextIndex)
		game.now = timer.at
		timer.fn()
	end
	game.now = target
end

load("stats.lua")
load("graphs.lua")
load("collector.lua")
load("store.lua")
load("selftest.lua")

local event = ns.Collector.OnEvent
local function setHealth(value)
	game.health.player = value
	if game.watch then game.watch("health") end
end
local function setMana(value)
	game.mana = value
	event("UNIT_POWER_UPDATE", "player", "MANA")
end
local function healEvent(amount, critical)
	if game.watch then game.watch("combat", "HEAL", critical and "CRITICAL" or "", amount) end
end
local function begin(guid, id)
	event("UNIT_SPELLCAST_SENT", "player", "Me", guid, id)
	event("UNIT_SPELLCAST_START", "player", guid, id)
end

------------------------------------------------------------------------
-- Statistics
------------------------------------------------------------------------

do
	local p, f = ns.SelfTest()
	passed = passed + p
	for _, failure in ipairs(f) do
		failures[#failures + 1] = "self-test: " .. failure
	end
end

------------------------------------------------------------------------
-- Collector
------------------------------------------------------------------------

date = os.date
HealingMeterDB = nil
ns.Store.Init()
local session = ns.Store.NewSession("normal")
game.max.player = 1000

-- 1. Cast-time heal out of combat: damage during the cast, mana drop,
--    heal event, no overhealing.
game.health.player = 600
begin("g1", 2050)
advance(1)
setHealth(500)
advance(1.5)
setMana(800)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g1", 2050)
event("UNIT_SPELLCAST_STOP", "player", "g1", 2050)
healEvent(450, false)
setHealth(950)
advance(1)
local c = session.segments[1].casts[1]
check("1 outcome", c.o, 1)
check("1 cast time", c.ct, 2.5)
check("1 listed cost", c.cl, 210)
check("1 measured mana", c.cm, 200)
check("1 hp at start", c.h0, 60)
check("1 hp at delivery", c.h1, 50)
check("1 damage in cast", c.dd, 100)
check("1 heal", c.hl, 450)
check("1 crit", c.cr, false)
check("1 effective", c.ef, 450)
check("1 bonus healing", c.bh, 100)
check("1 target", c.tg, "Me")
check("1 aura set", session.auraSets[c.au], "1,2")
check("1 spell name", session.spells[2050].name, "Spell2050")

-- 2. Critical heal that overheals: 600 healed, 100 missing.
game.health.player = 900
begin("g2", 2050)
advance(2.5)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g2", 2050)
healEvent(600, true)
setHealth(1000)
setMana(600)
advance(1)
c = session.segments[1].casts[2]
check("2 heal", c.hl, 600)
check("2 crit", c.cr, true)
check("2 effective", c.ef, 100)
check("2 measured mana", c.cm, 200)

-- 3. Cancelled cast.
begin("g3", 2050)
advance(1)
event("UNIT_SPELLCAST_STOP", "player", "g3", 2050)
advance(1)
c = session.segments[1].casts[3]
check("3 outcome", c.o, 2)
check("3 cast time", c.ct, 1)
check("3 no heal", c.hl, nil)

-- 4. A failed second key press (other cast GUID) does not end the cast;
--    an interrupt does.
begin("g4", 2050)
advance(1)
event("UNIT_SPELLCAST_FAILED", "player", "g5", 2050)
advance(1.5)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g4", 2050)
advance(1)
check("4 outcome", session.segments[1].casts[4].o, 1)
check("4 cast time", session.segments[1].casts[4].ct, 2.5)
begin("g6", 2050)
advance(0.5)
event("UNIT_SPELLCAST_INTERRUPTED", "player", "g6", 2050, "Creature-1")
event("UNIT_SPELLCAST_STOP", "player", "g6", 2050)
advance(1)
check("4 interrupted", session.segments[1].casts[5].o, 3)
check("4 no extra record", #session.segments[1].casts, 5)

-- 5. Free instant cast: the pool is readable and does not drop.
event("UNIT_SPELLCAST_SENT", "player", "Me", "g7", 17)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g7", 17)
advance(1)
c = session.segments[1].casts[6]
check("5 instant cast time", c.ct, 0)
check("5 free cast", c.cm, 0)

-- 6. No heal event: the health gain is the sample, target not topped off.
game.health.player = 300
begin("g8", 2050)
advance(2.5)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g8", 2050)
setHealth(700)
advance(1)
c = session.segments[1].casts[7]
check("6 no heal event", c.hl, nil)
check("6 effective from health", c.ef, 400)
check("6 not topped off", c.nt, true)

-- 6b. FAILED before STOP is still one stopped cast, classified as cancelled.
begin("g8b", 2050)
advance(1)
event("UNIT_SPELLCAST_FAILED", "player", "g8b", 2050)
event("UNIT_SPELLCAST_STOP", "player", "g8b", 2050)
advance(1)
check("6b one record", #session.segments[1].casts, 8)
check("6b outcome", session.segments[1].casts[8].o, 2)

-- 6c. The unit token changed during the cast: no health or heal sample.
game.health.player = 300
begin("g8c", 2050)
advance(2.5)
game.retargeted = true
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g8c", 2050)
healEvent(500, false)
setHealth(800)
advance(1)
game.retargeted = false
c = session.segments[1].casts[9]
check("6c cast kept", c.o, 1)
check("6c no heal sample", c.hl, nil)
check("6c no effective sample", c.ef, nil)
check("6c no health sample", c.h0, nil)
check("6c no damage figure", c.dd, nil)

-- 7. A proc with no key press is not a cast.
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g9", 999)
check("7 proc ignored", #session.segments[1].casts, 9)

-- 8. A fight where health and mana are secret; healing comes from the meter.
game.readable, game.combat = false, true
event("PLAYER_REGEN_DISABLED")
begin("g10", 2050)
advance(2.5)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g10", 2050)
advance(5)
game.combat, game.meter = false, { [2050] = 1234 }
event("PLAYER_REGEN_ENABLED")
advance(2)
local fight = session.segments[2]
check("8 out-of-combat segment closed", session.segments[1].dur ~= nil, true)
check("8 fight flagged", fight.combat, true)
check("8 fight name", fight.name, "Boar")
check("8 fight duration", fight.dur, 7.5)
check("8 meter state", fight.meterState, "ok")
check("8 meter amount", fight.meter[2050], 1234)
c = fight.casts[1]
check("8 mana not measured", c.cm, nil)
check("8 listed cost kept", c.cl, 210)
check("8 health not measured", c.h0, nil)
check("8 heal not sampled", c.hl, nil)
local m = ns.Stats.Metrics(ns.Stats.Aggregate({ fight }).rows[2050])
check("8 eff HPM from meter and listed cost", m.effHPM, 1234 / 210)
check("8 overheal unavailable", m.overPct, nil)

-- 9. The meter stays secret: retried three times, then given up.
game.combat, game.meter, game.meterReason, game.meterReads = true, nil, "secret", 0
event("PLAYER_REGEN_DISABLED")
begin("g11", 2050)
advance(2.5)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "g11", 2050)
game.combat = false
event("PLAYER_REGEN_ENABLED")
advance(20)
check("9 meter retries", game.meterReads, 3)
check("9 meter state", session.segments[3].meterState, "secret")
check("5 zero damage is recorded when health was readable", session.segments[1].casts[6].dd, 0)
check("9 no healing invented", ns.Stats.Metrics(ns.Stats.Aggregate({ session.segments[3] }).rows[2050]).eff, nil)

-- 10. Store: selection, export, reset.
game.readable = true
check("10 select current", #ns.Store.Select({ session = "current" }), 3)
check("10 select zone", #ns.Store.Select({ session = "all", zone = "Elsewhere" }), 0)
local csv = ns.Store.ExportCsv(ns.Store.Select({ session = "current" }), ns.Store.Spells())
local _, lines = csv:gsub("\n", "\n")
check("10 csv line breaks", lines, 14) -- 15 lines: header, 11 casts, blank, header, 1 meter row
check("10 csv meter row", csv:find("meter,2,7.5,ok,heal,2050,Spell2050,Rank 1,1234", 1, true) ~= nil, true)
local text = ns.Store.ExportJson(ns.Store.SelectSessions({ session = "current" }))
check("10 json start", text:sub(1, 24), '{"addon":"HealingMeter",')
check("10 json meter", text:find('"meter":{"2050":1234}', 1, true) ~= nil, true)
ns.Store.Reset()
check("10 reset keeps one session", #ns.Store.Sessions(), 1)
check("10 reset empties it", #ns.Store.Current().segments, 0)

------------------------------------------------------------------------

print(("%d checks passed, %d failed"):format(passed, #failures))
for _, failure in ipairs(failures) do
	print("FAILED " .. failure)
end
if #failures > 0 then
	error("tests failed", 0)
end
