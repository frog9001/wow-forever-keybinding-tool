-- Healing Meter: persistence, sessions and export.
--
-- HealingMeterDB (SavedVariables) holds only raw observations:
--   settings  user settings
--   sessions  list of { id, t, kind, name, spells, auraSets, segments }
-- A session starts at every login or /hm reset; "experiment" sessions are
-- started by hand. Segments and casts are described in collector.lua.

local ADDON_NAME, ns = ...

local Store = {}
ns.Store = Store

local DEFAULTS = {
	gcd = 1.5,            -- s, used for "effective healing per GCD"
	showAll = false,      -- also list spells that never healed
	compareAmount = 10000, -- effective healing used by the mana projection
	maxCasts = 20000,     -- history size limit, in stored casts
}

local db

function Store.Init()
	HealingMeterDB = HealingMeterDB or {}
	db = HealingMeterDB
	db.version = 1
	db.settings = db.settings or {}
	for key, value in pairs(DEFAULTS) do
		if db.settings[key] == nil then
			db.settings[key] = value
		end
	end
	db.sessions = db.sessions or {}
	db.nextId = db.nextId or 1
	Store.Prune()
	return db
end

function Store.Settings()
	return db.settings
end

function Store.Sessions()
	return db.sessions
end

local function countCasts(session)
	local n = 0
	for _, seg in ipairs(session.segments) do
		n = n + #seg.casts
	end
	return n
end
Store.CountCasts = countCasts

-- Drops empty sessions and, above the size limit, the oldest ones.
function Store.Prune()
	local list = db.sessions
	local current = ns.Collector.Session()
	for i = #list, 1, -1 do
		if list[i] ~= current and #list[i].segments == 0 then
			table.remove(list, i)
		end
	end
	local total = 0
	for _, session in ipairs(list) do
		total = total + countCasts(session)
	end
	while total > db.settings.maxCasts and #list > 1 and list[1] ~= current do
		total = total - countCasts(list[1])
		table.remove(list, 1)
	end
end

-- kind: "normal" or "experiment".
function Store.NewSession(kind, name)
	local session = {
		id = db.nextId, t = ns.api.Time(), kind = kind or "normal", name = name,
		spells = {}, auraSets = {}, segments = {},
	}
	db.nextId = db.nextId + 1
	db.sessions[#db.sessions + 1] = session
	ns.Collector.SetSession(session)
	Store.Prune()
	return session
end

function Store.Current()
	return ns.Collector.Session()
end

-- Discards the current session's data and starts a new one of the same kind.
function Store.Reset()
	local old = Store.Current()
	local session = Store.NewSession(old and old.kind, old and old.name)
	Store.Delete(old and old.id)
	return session
end

function Store.Delete(id)
	for i, session in ipairs(db.sessions) do
		if session.id == id and session ~= Store.Current() then
			table.remove(db.sessions, i)
			return true
		end
	end
	return false
end

function Store.DeleteHistory()
	local current = Store.Current()
	for i = #db.sessions, 1, -1 do
		if db.sessions[i] ~= current then
			table.remove(db.sessions, i)
		end
	end
end

-- filter.session: "current", "all" or a session ID.
function Store.SelectSessions(filter)
	local out = {}
	local which = filter and filter.session or "current"
	for _, session in ipairs(db.sessions) do
		if which == "all" or (which == "current" and session == Store.Current()) or session.id == which then
			out[#out + 1] = session
		end
	end
	return out
end

-- Segments matching filter { session, zone, segment }, oldest first.
function Store.Select(filter)
	local out = {}
	for _, session in ipairs(Store.SelectSessions(filter)) do
		for _, seg in ipairs(session.segments) do
			if (not filter.zone or seg.zone == filter.zone) and (not filter.segment or seg == filter.segment) then
				out[#out + 1] = seg
			end
		end
	end
	return out
end

-- { [spellID] = { name, sub } } over every stored session.
function Store.Spells()
	local out = {}
	for _, session in ipairs(db.sessions) do
		for id, info in pairs(session.spells) do
			if not out[id] or (info.name and not out[id].name) then
				out[id] = info
			end
		end
	end
	return out
end

function Store.SessionLabel(session)
	local label = date("%m-%d %H:%M", session.t)
	if session.kind == "experiment" then
		label = label .. " exp" .. (session.name and (" " .. session.name) or "")
	end
	if session == Store.Current() then
		label = label .. " (current)"
	end
	return label
end

function Store.SegmentLabel(seg)
	local label = date("%H:%M", seg.t) .. " "
	if seg.combat then
		label = label .. (seg.name or "fight")
	else
		label = label .. "out of combat"
	end
	return label
end

------------------------------------------------------------------------
-- Export
------------------------------------------------------------------------

local CAST_FIELDS = { "id", "t", "ct", "o", "tg", "cl", "cm", "bh", "cc", "h0", "h1", "mx", "dd", "dth",
	"hl", "cr", "ef", "nt", "au" }

local function csvValue(v)
	if v == nil then
		return ""
	end
	if type(v) == "boolean" then
		return v and "1" or "0"
	end
	v = tostring(v)
	if v:find('[,"\n]') then
		v = '"' .. v:gsub('"', '""') .. '"'
	end
	return v
end

-- One line per raw cast, then one line per meter reading. Empty = not measured.
function Store.ExportCsv(segments, spells)
	local lines = { "record,segment,segment_start,combat,zone,level,spell,rank," .. table.concat(CAST_FIELDS, ",") }
	for index, seg in ipairs(segments) do
		local head = ("%d,%s,%s,%s,%s"):format(index, date("%Y-%m-%d %H:%M:%S", seg.t), seg.combat and "1" or "0",
			csvValue(seg.zone), csvValue(seg.lv))
		for _, c in ipairs(seg.casts) do
			local info = spells[c.id] or {}
			local cells = { "cast", head, csvValue(info.name), csvValue(info.sub) }
			for _, field in ipairs(CAST_FIELDS) do
				cells[#cells + 1] = csvValue(c[field])
			end
			lines[#lines + 1] = table.concat(cells, ",")
		end
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "record,segment,duration,meter_state,kind,spell_id,spell,rank,amount"
	for index, seg in ipairs(segments) do
		for _, kind in ipairs({ "meter", "absorb" }) do
			for id, amount in pairs(seg[kind] or {}) do
				local info = spells[id] or {}
				lines[#lines + 1] = table.concat({ "meter", index, csvValue(seg.dur), csvValue(seg.meterState),
					kind == "meter" and "heal" or "absorb", id, csvValue(info.name), csvValue(info.sub), amount }, ",")
			end
		end
	end
	return table.concat(lines, "\n")
end

local function json(v, out)
	local kind = type(v)
	if kind == "table" then
		if #v > 0 or next(v) == nil then
			out[#out + 1] = "["
			for i = 1, #v do
				if i > 1 then out[#out + 1] = "," end
				json(v[i], out)
			end
			out[#out + 1] = "]"
		else
			local keys = {}
			for key in pairs(v) do
				keys[#keys + 1] = key
			end
			table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
			out[#out + 1] = "{"
			for i, key in ipairs(keys) do
				if i > 1 then out[#out + 1] = "," end
				json(tostring(key), out)
				out[#out + 1] = ":"
				json(v[key], out)
			end
			out[#out + 1] = "}"
		end
	elseif kind == "string" then
		out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(ch)
			if ch == '"' then return '\\"' end
			if ch == "\\" then return "\\\\" end
			return ("\\u%04x"):format(ch:byte())
		end) .. '"'
	elseif kind == "number" then
		out[#out + 1] = (v ~= v or v == math.huge or v == -math.huge) and "null" or tostring(v)
	elseif kind == "boolean" then
		out[#out + 1] = v and "true" or "false"
	else
		out[#out + 1] = "null"
	end
end

-- Raw sessions as JSON text.
function Store.ExportJson(sessions)
	local out = {}
	json({ addon = "HealingMeter", version = db.version, sessions = sessions }, out)
	return table.concat(out)
end
Store.Json = json
