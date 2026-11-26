-- Healing Meter: game API access and capability probing.
--
-- This is the only file the collector uses to talk to the game. Every
-- wrapper returns a plain Lua value or nil: secret values (the Midnight
-- restriction model, active on WoW Forever) are never handed to the rest
-- of the addon. Each wrapper also counts how often it got a readable
-- value, a secret one, a missing function or an error, so that /hm test
-- can report what this client really provides.

local ADDON_NAME, ns = ...

local api = {}
ns.api = api

local status = {}
api.status = status

local issecret = issecretvalue

local function mark(name, key)
	local s = status[name]
	if not s then
		s = { ok = 0, secret = 0, missing = 0, err = 0 }
		status[name] = s
	end
	s[key] = s[key] + 1
end

-- Returns v when it is readable, nil when it is secret or nil.
local function plain(name, v)
	if issecret and issecret(v) then
		mark(name, "secret")
		return nil
	end
	if v == nil then
		return nil
	end
	mark(name, "ok")
	return v
end

local function num(name, v)
	v = plain(name, v)
	if type(v) == "number" then
		return v
	end
end

local function str(name, v)
	v = plain(name, v)
	if type(v) == "string" and v ~= "" then
		return v
	end
end

local function call(name, f, ...)
	if type(f) ~= "function" then
		mark(name, "missing")
		return nil
	end
	local ok, a, b = pcall(f, ...)
	if not ok then
		mark(name, "err")
		return nil
	end
	return a, b
end

------------------------------------------------------------------------
-- Time
------------------------------------------------------------------------

function api.Now()
	return GetTime()
end

function api.Time()
	return time()
end

function api.After(seconds, fn)
	C_Timer.After(seconds, fn)
end

------------------------------------------------------------------------
-- Units
------------------------------------------------------------------------

function api.Health(unit)
	return num("UnitHealth", call("UnitHealth", UnitHealth, unit))
end

function api.HealthMax(unit)
	local v = num("UnitHealthMax", call("UnitHealthMax", UnitHealthMax, unit))
	if v and v > 0 then
		return v
	end
end

-- Health percentage (0-100). Falls back to UnitHealthPercent, which the
-- game may still answer when UnitHealth itself is secret.
function api.HealthPct(unit)
	local h, m = api.Health(unit), api.HealthMax(unit)
	if h and m then
		return h / m * 100
	end
	local scale = CurveConstants and CurveConstants.ScaleTo100
	if scale then
		return num("UnitHealthPercent", call("UnitHealthPercent", UnitHealthPercent, unit, false, scale))
	end
end

function api.IsDead(unit)
	return plain("UnitIsDeadOrGhost", call("UnitIsDeadOrGhost", UnitIsDeadOrGhost, unit)) == true
end

function api.Mana()
	return num("UnitPower", call("UnitPower", UnitPower, "player", 0))
end

function api.Level()
	return num("UnitLevel", call("UnitLevel", UnitLevel, "player"))
end

-- index: 4 = intellect, 5 = spirit.
function api.Stat(index)
	local base, effective = call("UnitStat", UnitStat, "player", index)
	return num("UnitStat", effective) or num("UnitStat", base)
end

function api.BonusHealing()
	return num("GetSpellBonusHealing", call("GetSpellBonusHealing", GetSpellBonusHealing))
end

-- Spell critical chance, holy school (index 2).
function api.CritChance()
	return num("GetSpellCritChance", call("GetSpellCritChance", GetSpellCritChance, 2))
end

function api.InCombat()
	return call("InCombatLockdown", InCombatLockdown) == true
end

function api.Zone()
	return str("GetRealZoneText", call("GetRealZoneText", GetRealZoneText))
end

-- "none", "party", "raid", "pvp", "arena" ...
function api.InstanceType()
	local _, kind = call("IsInInstance", IsInInstance)
	return str("IsInInstance", kind)
end

function api.TargetName()
	return str("UnitName", call("UnitName", UnitName, "target"))
end

-- Tokens that always mean the same unit first; target, focus and
-- mouseover can change during a cast and are a last resort.
local UNITS = { "player", "pet" }
for i = 1, 4 do
	UNITS[#UNITS + 1] = "party" .. i
end
for i = 1, 40 do
	UNITS[#UNITS + 1] = "raid" .. i
end
UNITS[#UNITS + 1] = "focus"
UNITS[#UNITS + 1] = "target"
UNITS[#UNITS + 1] = "mouseover"

-- Unit token for a cast target name, or nil when it cannot be resolved
-- (for example when unit names are secret).
function api.UnitForName(name)
	if not name then
		return nil
	end
	for i = 1, #UNITS do
		local unit = UNITS[i]
		if str("UnitName", call("UnitName", UnitName, unit)) == name then
			return unit
		end
	end
end

-- True when the unit token still names the given unit.
function api.SameUnit(unit, name)
	return name ~= nil and str("UnitName", call("UnitName", UnitName, unit)) == name
end

-- Sorted, comma separated spell IDs of the player's buffs, or nil when
-- aura contents are not readable.
function api.Auras()
	local f = C_UnitAuras and C_UnitAuras.GetBuffDataByIndex
	if type(f) ~= "function" then
		mark("C_UnitAuras", "missing")
		return nil
	end
	local ids = {}
	for i = 1, 40 do
		local ok, data = pcall(f, "player", i)
		if not ok or not data then
			break
		end
		local ok2, id = pcall(function() return data.spellId end)
		id = ok2 and num("C_UnitAuras", id)
		if not id then
			return nil
		end
		ids[#ids + 1] = id
	end
	table.sort(ids)
	return table.concat(ids, ",")
end

------------------------------------------------------------------------
-- Spells
------------------------------------------------------------------------

-- Mana cost the client lists for the spell right now. 0 when the spell
-- has no mana cost, nil when the cost cannot be read.
function api.SpellCost(id)
	local f = C_Spell and C_Spell.GetSpellPowerCost
	if type(f) ~= "function" then
		mark("GetSpellPowerCost", "missing")
		return nil
	end
	local ok, cost = pcall(function()
		local costs = f(id)
		if costs == nil then
			return 0
		end
		for i = 1, #costs do
			local entry = costs[i]
			if entry.type == 0 then
				return entry.cost
			end
		end
		return 0
	end)
	if not ok then
		mark("GetSpellPowerCost", "err")
		return nil
	end
	return num("GetSpellPowerCost", cost)
end

-- name, subtext (the rank, when the client has one).
function api.SpellInfo(id)
	local name = C_Spell and str("GetSpellName", call("GetSpellName", C_Spell.GetSpellName, id))
	local sub = C_Spell and str("GetSpellSubtext", call("GetSpellSubtext", C_Spell.GetSpellSubtext, id))
	return name, sub
end

------------------------------------------------------------------------
-- Built-in damage meter (the only source of heal amounts in combat)
------------------------------------------------------------------------

local function readSpells(source, out)
	local spells = source and source.combatSpells
	if not spells then
		return true
	end
	for i = 1, #spells do
		local spell = spells[i]
		local id, amount = spell.spellID, spell.totalAmount
		if issecret and (issecret(id) or issecret(amount)) then
			return false
		end
		if type(id) == "number" and type(amount) == "number" and amount > 0 then
			out[id] = (out[id] or 0) + amount
		end
	end
	return true
end

-- kind: "heal" or "absorb". Returns { [spellID] = amount } for the
-- player's own spells in the most recent fight, or nil plus a reason:
-- "missing", "disabled", "secret" or "error".
function api.ReadMeter(kind)
	local meter = C_DamageMeter
	local types = Enum and Enum.DamageMeterType
	local sessions = Enum and Enum.DamageMeterSessionType
	if not (meter and types and sessions and meter.GetCombatSessionSourceFromType) then
		mark("C_DamageMeter", "missing")
		return nil, "missing"
	end
	local meterType = kind == "absorb" and types.Absorbs or types.HealingDone
	if meterType == nil or sessions.Current == nil then
		mark("C_DamageMeter", "missing")
		return nil, "missing"
	end
	if meter.IsDamageMeterAvailable then
		local ok, available = pcall(meter.IsDamageMeterAvailable)
		if ok and plain("C_DamageMeter", available) == false then
			return nil, "disabled"
		end
	end
	local ok, result, reason = pcall(function()
		local guid = UnitGUID("player")
		local out = {}
		if not readSpells(meter.GetCombatSessionSourceFromType(sessions.Current, meterType, guid), out) then
			return nil, "secret"
		end
		if next(out) == nil and meter.GetAvailableCombatSessions and meter.GetCombatSessionSourceFromID then
			-- The "current" session may already be empty: use the last stored one.
			local list = meter.GetAvailableCombatSessions()
			local last = list and list[#list]
			if last and not readSpells(meter.GetCombatSessionSourceFromID(last.sessionID, meterType, guid), out) then
				return nil, "secret"
			end
		end
		return out
	end)
	if not ok then
		mark("C_DamageMeter", "err")
		return nil, "error"
	end
	if not result then
		mark("C_DamageMeter", "secret")
		return nil, reason
	end
	mark("C_DamageMeter", "ok")
	return result
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------

local PLAYER_EVENTS = {
	"UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED",
	"UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
	"UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_POWER_UPDATE", "UNIT_AURA",
}
local GLOBAL_EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ENCOUNTER_START" }

-- Sends the player's cast, power and combat events to handler(event, ...).
-- Arguments are passed only when readable; a secret fourth argument (the
-- interrupting unit) is replaced by true.
function api.Listen(handler)
	local frame = CreateFrame("Frame")
	for _, event in ipairs(PLAYER_EVENTS) do
		if not pcall(frame.RegisterUnitEvent, frame, event, "player") then
			mark(event, "missing")
		end
	end
	for _, event in ipairs(GLOBAL_EVENTS) do
		if not pcall(frame.RegisterEvent, frame, event) then
			mark(event, "missing")
		end
	end
	frame:SetScript("OnEvent", function(_, event, a, b, c, d)
		if issecret and issecret(d) then
			d = true
		end
		handler(event, plain(event, a), plain(event, b), plain(event, c), d)
	end)
end

local watcher

-- Watches health and heal events of one unit; handler("health") or
-- handler("combat", action, descriptor, amount). Watch(nil) stops.
function api.Watch(unit, handler)
	if not watcher then
		watcher = CreateFrame("Frame")
		watcher:SetScript("OnEvent", function(self, event, _, action, descriptor, amount)
			if not self.handler then
				return
			end
			if event == "UNIT_COMBAT" then
				self.handler("combat", plain("UNIT_COMBAT", action), plain("UNIT_COMBAT", descriptor),
					num("UNIT_COMBAT", amount))
			else
				self.handler("health")
			end
		end)
	end
	watcher:UnregisterAllEvents()
	watcher.handler = handler
	if unit and handler then
		pcall(watcher.RegisterUnitEvent, watcher, "UNIT_HEALTH", unit)
		if not pcall(watcher.RegisterUnitEvent, watcher, "UNIT_COMBAT", unit) then
			mark("UNIT_COMBAT", "missing")
		end
	end
end

------------------------------------------------------------------------
-- Capability report (/hm test)
------------------------------------------------------------------------

local function describe(name)
	local s = status[name]
	if not s then
		return "not used yet"
	end
	local parts = {}
	if s.ok > 0 then parts[#parts + 1] = "readable x" .. s.ok end
	if s.secret > 0 then parts[#parts + 1] = "SECRET x" .. s.secret end
	if s.missing > 0 then parts[#parts + 1] = "MISSING" end
	if s.err > 0 then parts[#parts + 1] = "error x" .. s.err end
	if #parts == 0 then
		return "no value returned"
	end
	return table.concat(parts, ", ")
end

local combatLogOpen

-- probeCombatLog: also try to register the combat log event (only on
-- request: the addon does not use it).
function api.Report(probeCombatLog)
	-- Exercise each probe once, in the current state (in or out of combat).
	api.Health("player")
	api.HealthMax("player")
	api.HealthPct("player")
	api.Mana()
	api.Level()
	api.Stat(4)
	api.BonusHealing()
	api.CritChance()
	api.Auras()
	api.SpellCost(2050)
	api.SpellInfo(2050)

	local lines = {}
	local version, build, _, interface = GetBuildInfo()
	lines[#lines + 1] = ("Client %s build %s, interface %s, %s"):format(tostring(version), tostring(build),
		tostring(interface), api.InCombat() and "IN COMBAT" or "out of combat")
	lines[#lines + 1] = "issecretvalue: " .. (issecret and "present (secret values active)" or "absent")

	if probeCombatLog and combatLogOpen == nil then
		local probe = CreateFrame("Frame")
		combatLogOpen = pcall(probe.RegisterEvent, probe, "COMBAT_LOG_EVENT_UNFILTERED")
		probe:UnregisterAllEvents()
	end
	if combatLogOpen ~= nil then
		lines[#lines + 1] = "Combat log events: " .. (combatLogOpen
			and "registration accepted (not used by this addon)" or "closed to addons")
	end

	local meter = "missing"
	if C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable then
		local okMeter, available, reason = pcall(C_DamageMeter.IsDamageMeterAvailable)
		if okMeter and not (issecret and issecret(available)) then
			meter = available and "available" or ("not available: " .. tostring(reason))
		else
			meter = "state not readable"
		end
	elseif C_DamageMeter then
		meter = "present"
	end
	lines[#lines + 1] = "Built-in damage meter: " .. meter

	local names = {}
	for name in pairs(status) do
		names[#names + 1] = name
	end
	table.sort(names)
	for _, name in ipairs(names) do
		lines[#lines + 1] = ("  %s: %s"):format(name, describe(name))
	end
	return lines
end
