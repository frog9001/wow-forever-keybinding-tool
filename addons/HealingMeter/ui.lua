-- Healing Meter: window, tables and graphs.
--
-- Presentation only: everything shown is computed on demand by stats.lua
-- from the stored observations. Nothing is refreshed while the window is
-- hidden; data only changes when a segment is closed, after a fight.

local ADDON_NAME, ns = ...

local UI = {}
ns.UI = UI

local Stats, Graphs, Store = ns.Stats, ns.Graphs, ns.Store

local WHITE = "Interface\\Buttons\\WHITE8x8"
local FONT = "GameFontHighlightSmall"
local ROW = 16
local NA = "|cff808080n/a|r"
local TABS = { "Overview", "Spell Efficiency", "Spell Comparison", "Responsiveness", "Scaling Analysis",
	"Graphs", "History", "Settings" }

local frame, body, textView, tableView, canvas, noteText, exportFrame
local tabButtons, filterButtons, controlButtons = {}, {}, {}
local state = {
	tab = 1, filter = { session = "current" }, columnSet = 1, graph = 1,
	spell = nil, selected = {}, historySession = nil,
}

------------------------------------------------------------------------
-- Small helpers
------------------------------------------------------------------------

local function fmt(pattern)
	return function(v)
		if v == nil then
			return NA
		end
		return pattern:format(v)
	end
end
local F0, F1, F2, F3, PCT, SEC = fmt("%.0f"), fmt("%.1f"), fmt("%.2f"), fmt("%.3f"), fmt("%.1f%%"), fmt("%.2fs")

local function fill(parent, layer, r, g, b, a)
	local tex = parent:CreateTexture(nil, layer)
	tex:SetColorTexture(r, g, b, a)
	return tex
end

local function newButton(parent, width)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width or 100, 18)
	b.bg = fill(b, "BACKGROUND", 0.2, 0.2, 0.2, 1)
	b.bg:SetAllPoints()
	local hl = fill(b, "HIGHLIGHT", 1, 1, 1, 0.12)
	hl:SetAllPoints()
	b.text = b:CreateFontString(nil, "OVERLAY", FONT)
	b.text:SetPoint("LEFT", 4, 0)
	b.text:SetPoint("RIGHT", -4, 0)
	b.text:SetWordWrap(false)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	return b
end

-- Full width of a label, even when its font string is anchored narrower.
local function textWidth(fontString)
	if fontString.GetUnboundedStringWidth then
		return fontString:GetUnboundedStringWidth()
	end
	return fontString:GetStringWidth()
end

local function spellLabel(id, spells)
	local info = spells[id]
	if not (info and info.name) then
		return "Spell #" .. id
	end
	if info.sub then
		return info.name .. " (" .. info.sub .. ")"
	end
	return info.name .. " #" .. id
end

-- A destructive action needs a second click within 5 s.
local armed
local function confirmed(key)
	if armed == key then
		armed = nil
		return true
	end
	armed = key
	C_Timer.After(5, function()
		if armed == key then
			armed = nil
			UI.Refresh()
		end
	end)
	return false
end

------------------------------------------------------------------------
-- Data for the current filters
------------------------------------------------------------------------

local function compute()
	local settings = Store.Settings()
	local data = { settings = settings, segments = Store.Select(state.filter), spells = Store.Spells(), names = {} }
	for id, info in pairs(data.spells) do
		data.names[id] = info.name
	end
	data.agg = Stats.Aggregate(data.segments, { gcd = settings.gcd, target = state.filter.target, names = data.names })
	data.total = Stats.Metrics(data.agg.total, settings.gcd)
	data.rows = {}
	local best
	for id, r in pairs(data.agg.rows) do
		local m = Stats.Metrics(r, settings.gcd)
		if settings.showAll or m.effTotal or m.raw then
			local row = { id = id, label = spellLabel(id, data.spells), r = r, m = m }
			data.rows[#data.rows + 1] = row
			if m.effHPM and (not best or m.effHPM > best.m.effHPM) then
				best = row
			end
		end
	end
	if best then
		best.best = true
	end
	table.sort(data.rows, function(a, b) return a.label < b.label end)
	return data
end

------------------------------------------------------------------------
-- Sortable table
------------------------------------------------------------------------

local function cellValue(col, row)
	if type(col.key) == "function" then
		return col.key(row)
	end
	return row.m[col.key]
end

local function createTable(parent)
	local t = { heads = {}, lines = {}, offset = 0 }
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	f:EnableMouseWheel(true)
	t.frame = f

	local function newHead(i)
		local h = CreateFrame("Button", nil, f)
		h.bg = fill(h, "BACKGROUND", 0.15, 0.15, 0.22, 1)
		h.bg:SetAllPoints()
		h.text = h:CreateFontString(nil, "OVERLAY", FONT)
		h.text:SetPoint("LEFT", 2, 0)
		h.text:SetPoint("RIGHT", -2, 0)
		h.text:SetWordWrap(false)
		h:SetScript("OnClick", function()
			if t.sortIndex == i then
				t.sortDesc = not t.sortDesc
			else
				t.sortIndex, t.sortDesc = i, i ~= 1
			end
			t:Sort()
			t:Render()
		end)
		t.heads[i] = h
		return h
	end

	local function newLine(i)
		local line = CreateFrame("Button", nil, f)
		line:SetHeight(ROW)
		line:SetPoint("TOPLEFT", 0, -i * ROW)
		line:SetPoint("TOPRIGHT", 0, -i * ROW)
		line.bg = fill(line, "BACKGROUND", 1, 1, 1, 0)
		line.bg:SetAllPoints()
		local hl = fill(line, "HIGHLIGHT", 1, 1, 1, 0.08)
		hl:SetAllPoints()
		line.cells = {}
		line:SetScript("OnClick", function()
			if t.onClick and line.row then
				t.onClick(line.row)
			end
		end)
		t.lines[i] = line
		return line
	end

	function t:Sort()
		local col = self.columns[self.sortIndex or 1]
		local desc = self.sortDesc
		table.sort(self.rows, function(a, b)
			if a.pinned ~= b.pinned then
				return b.pinned == true
			end
			local va, vb = cellValue(col, a), cellValue(col, b)
			if va == vb then
				return a.label < b.label
			end
			if va == nil then return false end
			if vb == nil then return true end
			if desc then
				return va > vb
			end
			return va < vb
		end)
	end

	function t:Set(columns, rows, onClick)
		if columns ~= self.columns then
			self.columns, self.offset = columns, 0
			self.sortIndex, self.sortDesc = columns.sort or 1, columns.sort ~= nil
		end
		self.rows, self.onClick = rows, onClick
		self:Sort()
		self:Render()
	end

	function t:Render()
		local cols, rows = self.columns, self.rows
		local fixed = 0
		for i = 2, #cols do
			fixed = fixed + cols[i].width
		end
		local first = math.max(130, f:GetWidth() - fixed)
		local widths, x = {}, 0
		for i, col in ipairs(cols) do
			local h = self.heads[i] or newHead(i)
			widths[i] = i == 1 and first or col.width
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", x, 0)
			h:SetSize(widths[i] - 1, ROW)
			local arrow = self.sortIndex == i and (self.sortDesc and " v" or " ^") or ""
			h.text:SetText(col.title .. arrow)
			h.text:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
			h:Show()
			x = x + widths[i]
		end
		for i = #cols + 1, #self.heads do
			self.heads[i]:Hide()
		end

		local visible = math.max(0, math.floor(f:GetHeight() / ROW) - 1)
		self.offset = math.max(0, math.min(self.offset, #rows - visible))
		for li = 1, visible do
			local line = self.lines[li] or newLine(li)
			local row = rows[li + self.offset]
			line.row = row
			if row then
				local cx = 0
				for i, col in ipairs(cols) do
					local cell = line.cells[i]
					if not cell then
						cell = line:CreateFontString(nil, "OVERLAY", FONT)
						cell:SetWordWrap(false)
						line.cells[i] = cell
					end
					cell:ClearAllPoints()
					cell:SetPoint("LEFT", cx + 2, 0)
					cell:SetWidth(widths[i] - 4)
					cell:SetJustifyH(i == 1 and "LEFT" or "RIGHT")
					local v = cellValue(col, row)
					cell:SetText(col.format and col.format(v) or (v == nil and NA or tostring(v)))
					cell:Show()
					cx = cx + widths[i]
				end
				for i = #cols + 1, #line.cells do
					line.cells[i]:Hide()
				end
				if row.best then
					line.bg:SetColorTexture(0.1, 0.5, 0.15, 0.45)
				elseif row.selected then
					line.bg:SetColorTexture(0.2, 0.35, 0.7, 0.45)
				elseif row.pinned then
					line.bg:SetColorTexture(0.3, 0.3, 0.3, 0.5)
				else
					line.bg:SetColorTexture(1, 1, 1, li % 2 == 0 and 0.03 or 0)
				end
				line:Show()
			else
				line:Hide()
			end
		end
		for li = visible + 1, #self.lines do
			self.lines[li]:Hide()
		end
	end

	f:SetScript("OnMouseWheel", function(_, delta)
		if t.columns then
			t.offset = math.max(0, t.offset - delta * 3)
			t:Render()
		end
	end)
	f:SetScript("OnSizeChanged", function()
		if t.columns and f:IsShown() then
			t:Render()
		end
	end)
	return t
end

------------------------------------------------------------------------
-- Graph canvas
------------------------------------------------------------------------

local function createCanvas(parent)
	local c = { tex = {}, fs = {}, lines = {}, nTex = 0, nFs = 0, nLines = 0 }
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints()
	c.frame = f

	local function rect(color, x, y, w, h, alpha)
		c.nTex = c.nTex + 1
		local tex = c.tex[c.nTex]
		if not tex then
			tex = f:CreateTexture(nil, "ARTWORK")
			c.tex[c.nTex] = tex
		end
		tex:SetColorTexture(color[1], color[2], color[3], alpha or 1)
		tex:ClearAllPoints()
		tex:SetPoint("BOTTOMLEFT", x, y)
		tex:SetSize(math.max(1, w), math.max(1, h))
		tex:Show()
	end

	local function label(str, point, x, y, width, justify)
		c.nFs = c.nFs + 1
		local fs = c.fs[c.nFs]
		if not fs then
			fs = f:CreateFontString(nil, "OVERLAY", FONT)
			fs:SetWordWrap(false)
			c.fs[c.nFs] = fs
		end
		fs:ClearAllPoints()
		fs:SetPoint(point, f, "BOTTOMLEFT", x, y)
		fs:SetWidth(width or 0)
		fs:SetJustifyH(justify or "LEFT")
		fs:SetText(str)
		fs:Show()
	end

	local function segment(color, x1, y1, x2, y2)
		if c.noLines or not f.CreateLine then
			return
		end
		c.nLines = c.nLines + 1
		local line = c.lines[c.nLines]
		local ok = pcall(function()
			if not line then
				line = f:CreateLine(nil, "ARTWORK")
				c.lines[c.nLines] = line
			end
			line:SetColorTexture(color[1], color[2], color[3], 1)
			line:SetThickness(1.5)
			line:SetStartPoint("BOTTOMLEFT", f, x1, y1)
			line:SetEndPoint("BOTTOMLEFT", f, x2, y2)
			line:Show()
		end)
		if not ok then
			c.noLines = true
		end
	end

	local function legend(series, top)
		local x = 4
		for _, s in ipairs(series) do
			rect(s.color, x, top - 11, 9, 9)
			label(s.name, "BOTTOMLEFT", x + 13, top - 12)
			x = x + 20 + textWidth(c.fs[c.nFs])
		end
	end

	local function drawBars(g, w, h)
		local n = #g.labels
		if n == 0 then
			return label("No data for this graph with the current filters.", "BOTTOMLEFT", 4, h / 2)
		end
		local k = #g.series
		local shown = math.min(n, math.floor(h / (6 * k + 4)))
		local block = h / math.max(shown, 1)
		local barH = math.min(14, (block - 3) / k)
		local labelW = 190
		local maxValue = 0
		for _, s in ipairs(g.series) do
			for i = 1, shown do
				if s.values[i] and s.values[i] > maxValue then
					maxValue = s.values[i]
				end
			end
		end
		local barW = w - labelW - 70
		for i = 1, shown do
			local top = h - (i - 1) * block
			label(g.labels[i], "TOPLEFT", 4, top - 1, labelW - 8)
			for j, s in ipairs(g.series) do
				local v = s.values[i]
				local y = top - j * barH - 1
				if v then
					local len = maxValue > 0 and v / maxValue * barW or 0
					rect(s.color, labelW, y, len, barH - 1)
					if barH >= 9 then
						label(v >= 100 and ("%.0f"):format(v) or ("%.2f"):format(v), "BOTTOMLEFT", labelW + len + 3, y - 1)
					end
				elseif barH >= 9 then
					label(NA, "BOTTOMLEFT", labelW + 3, y - 1)
				end
			end
		end
		if shown < n then
			g.note = ("%d more rows do not fit: enlarge the window. %s"):format(n - shown, g.note or "")
		end
	end

	local function drawXY(g, w, h)
		local x0, x1, y0, y1
		local count = 0
		for _, s in ipairs(g.series) do
			for _, p in ipairs(s.points) do
				count = count + 1
				if not x0 or p[1] < x0 then x0 = p[1] end
				if not x1 or p[1] > x1 then x1 = p[1] end
				if not y0 or p[2] < y0 then y0 = p[2] end
				if not y1 or p[2] > y1 then y1 = p[2] end
			end
		end
		if count == 0 then
			return label("No data for this graph with the current filters.", "BOTTOMLEFT", 4, h / 2)
		end
		if y0 > 0 then y0 = 0 end
		if x1 == x0 then x0, x1 = x0 - 1, x1 + 1 end
		if y1 == y0 then y1 = y0 + 1 end
		local left, bottom = 56, 30
		local pw, ph = w - left - 16, h - bottom - 6
		local grey = { 0.5, 0.5, 0.5 }
		rect(grey, left, bottom, pw, 1)
		rect(grey, left, bottom, 1, ph)
		for i = 0, 2 do
			local fx = i / 2
			label(("%.4g"):format(x0 + (x1 - x0) * fx), "TOP", left + pw * fx, bottom - 3)
			label(("%.4g"):format(y0 + (y1 - y0) * fx), "RIGHT", left - 4, bottom + ph * fx)
		end
		label((g.xlabel or "") .. "   (vertical: " .. (g.ylabel or "") .. ")", "BOTTOMLEFT", left, 2)
		for _, s in ipairs(g.series) do
			local step = math.max(1, math.ceil(#s.points / 300))
			local px, py
			for i = 1, #s.points, step do
				local p = s.points[i]
				local x = left + (p[1] - x0) / (x1 - x0) * pw
				local y = bottom + (p[2] - y0) / (y1 - y0) * ph
				if s.line and px then
					segment(s.color, px, py, x, y)
				end
				if not s.line or c.noLines or not f.CreateLine or #s.points <= 60 then
					rect(s.color, x - 2, y - 2, 5, 5)
				end
				if p[3] and count <= 20 then
					label(p[3], "BOTTOMLEFT", x + 4, y + 2)
				end
				px, py = x, y
			end
		end
	end

	function c:Draw(g)
		for i = 1, #self.tex do self.tex[i]:Hide() end
		for i = 1, #self.fs do self.fs[i]:Hide() end
		for i = 1, #self.lines do self.lines[i]:Hide() end
		self.nTex, self.nFs, self.nLines = 0, 0, 0
		self.graph = g
		local w, h = f:GetWidth(), f:GetHeight()
		if w < 200 or h < 80 then
			return
		end
		legend(g.series, h)
		if g.kind == "bars" then
			drawBars(g, w, h - 18)
		else
			drawXY(g, w, h - 18)
		end
	end

	f:SetScript("OnSizeChanged", function()
		if c.graph and f:IsShown() then
			c:Draw(c.graph)
		end
	end)
	return c
end

------------------------------------------------------------------------
-- Export window
------------------------------------------------------------------------

function UI.ShowExport(text)
	if not exportFrame then
		local f = CreateFrame("Frame", "HealingMeterExportFrame", UIParent)
		f:SetSize(620, 420)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:EnableMouse(true)
		f:SetMovable(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		fill(f, "BACKGROUND", 0.05, 0.05, 0.05, 0.96):SetAllPoints()
		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 8, -6)
		title:SetText("Healing Meter export: Ctrl+A, Ctrl+C to copy")
		local close = newButton(f, 50)
		close:SetPoint("TOPRIGHT", -4, -4)
		close.text:SetText("Close")
		close:SetScript("OnClick", function() f:Hide() end)
		local scroll = CreateFrame("ScrollFrame", nil, f)
		scroll:SetPoint("TOPLEFT", 8, -28)
		scroll:SetPoint("BOTTOMRIGHT", -8, 8)
		scroll:EnableMouseWheel(true)
		local edit = CreateFrame("EditBox", nil, scroll)
		edit:SetMultiLine(true)
		edit:SetAutoFocus(false)
		edit:SetFontObject(FONT)
		edit:SetWidth(600)
		edit:SetMaxLetters(0)
		edit:SetScript("OnEscapePressed", function() f:Hide() end)
		scroll:SetScrollChild(edit)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = self:GetVerticalScrollRange()
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
		end)
		f.edit = edit
		exportFrame = f
	end
	exportFrame.edit:SetText(text)
	exportFrame:Show()
	exportFrame.edit:SetFocus()
	exportFrame.edit:HighlightText()
end

function UI.Export(kind)
	if kind == "json" then
		UI.ShowExport(Store.ExportJson(Store.SelectSessions(state.filter)))
	else
		UI.ShowExport(Store.ExportCsv(Store.Select(state.filter), Store.Spells()))
	end
end

------------------------------------------------------------------------
-- Columns
------------------------------------------------------------------------

local function rowField(name)
	return function(row)
		return row.r and row.r[name]
	end
end
local function labelOf(row)
	return row.label
end

local EFFICIENCY = { sort = 7,
	{ title = "Spell", key = labelOf },
	{ title = "Casts", key = "casts", format = F0, width = 44 },
	{ title = "Mana", key = "mana", format = F0, width = 56 },
	{ title = "Cost", key = "avgCost", format = F1, width = 48 },
	{ title = "Eff heal", key = "eff", format = F0, width = 62 },
	{ title = "Absorb", key = "absorb", format = F0, width = 56 },
	{ title = "Eff HPM", key = "effHPM", format = F2, width = 58 },
	{ title = "Raw HPM", key = "rawHPM", format = F2, width = 58 },
	{ title = "Eff HPS", key = "effHPS", format = F1, width = 56 },
	{ title = "Raw HPS", key = "rawHPS", format = F1, width = 56 },
	{ title = "Enc HPS", key = "encHPS", format = F1, width = 56 },
	{ title = "Eff/GCD", key = "effPerGCD", format = F0, width = 56 },
	{ title = "Avg eff", key = "avgEff", format = F0, width = 54 },
	{ title = "Avg waste", key = "avgWaste", format = F0, width = 62 },
	{ title = "Mana wasted", key = "manaWasted", format = F0, width = 76 },
	{ title = "Listed%", key = "manaListedPct", format = PCT, width = 54 },
}

local DETAIL = { sort = 2,
	{ title = "Spell", key = labelOf },
	{ title = "Casts", key = "casts", format = F0, width = 44 },
	{ title = "Cancel", key = rowField("cancelled"), format = F0, width = 48 },
	{ title = "Interr", key = rowField("interrupted"), format = F0, width = 44 },
	{ title = "Failed", key = rowField("failed"), format = F0, width = 44 },
	{ title = "Cast s", key = rowField("time"), format = F1, width = 52 },
	{ title = "Raw heal", key = "raw", format = F0, width = 62 },
	{ title = "Eff heal", key = "eff", format = F0, width = 62 },
	{ title = "Overheal", key = "over", format = F0, width = 62 },
	{ title = "OH%", key = "overPct", format = PCT, width = 48 },
	{ title = "Samples", key = rowField("rawN"), format = F0, width = 56 },
	{ title = "Crits", key = function(row) return row.r.rawN > 0 and row.r.crits or nil end, format = F0, width = 44 },
	{ title = "Crit%", key = "critPct", format = PCT, width = 48 },
	{ title = "Avg hit", key = "avgNormal", format = F0, width = 54 },
	{ title = "Avg crit", key = "avgCrit", format = F0, width = 54 },
	{ title = "Min", key = "min", format = F0, width = 48 },
	{ title = "Max", key = "max", format = F0, width = 48 },
	{ title = "Targets", key = function(row)
		local n = 0
		for _ in pairs(row.r.targets) do n = n + 1 end
		return n > 0 and n or nil
	end, format = F0, width = 52 },
}

local COMPARISON = { sort = 3,
	{ title = "Spell", key = labelOf },
	{ title = "Raw HPM", key = "rawHPM", format = F2, width = 62 },
	{ title = "Eff HPM", key = "effHPM", format = F2, width = 62 },
	{ title = "Raw HPS", key = "rawHPS", format = F1, width = 62 },
	{ title = "Eff HPS", key = "effHPS", format = F1, width = 62 },
	{ title = "OH%", key = "overPct", format = PCT, width = 52 },
	{ title = "Delay", key = "delay", format = SEC, width = 54 },
	{ title = "Mana", key = "mana", format = F0, width = 62 },
	{ title = "Crit%", key = "critPct", format = PCT, width = 52 },
	{ title = "Projected mana", key = function(row) return row.equivalent end, format = F0, width = 150 },
}

local RESPONSIVENESS = { sort = 2,
	{ title = "Spell", key = labelOf },
	{ title = "Casts", key = "casts", format = F0, width = 44 },
	{ title = "Delay", key = "delay", format = SEC, width = 54 },
	{ title = "HP% start", key = "hp0", format = PCT, width = 66 },
	{ title = "HP% deliv", key = "hp1", format = PCT, width = 66 },
	{ title = "Miss start", key = "miss0", format = F0, width = 66 },
	{ title = "Miss deliv", key = "miss1", format = F0, width = 66 },
	{ title = "Dmg in cast", key = "dmg", format = F0, width = 72 },
	{ title = "Deaths", key = "deaths", format = F0, width = 50 },
	{ title = "Cancel", key = rowField("cancelled"), format = F0, width = 50 },
	{ title = "Interr", key = rowField("interrupted"), format = F0, width = 46 },
	{ title = "Wasted s", key = "wasteTime", format = F1, width = 60 },
	{ title = "Interval", key = "interval", format = SEC, width = 58 },
}

local SCALING = { sort = 2,
	{ title = "Spell", key = labelOf },
	{ title = "Samples", key = "n", format = F0, width = 58 },
	{ title = "Mean heal", key = "mean", format = F1, width = 70 },
	{ title = "+/- SEM", key = "sem", format = F1, width = 60 },
	{ title = "Coefficient", key = "slope", format = F3, width = 76 },
	{ title = "+/- SE", key = "seSlope", format = F3, width = 60 },
	{ title = "Base heal", key = "intercept", format = F1, width = 68 },
	{ title = "+/- SE", key = "seIntercept", format = F1, width = 60 },
	{ title = "R2", key = "r2", format = F2, width = 44 },
	{ title = "Bonus min", key = "xMin", format = F0, width = 68 },
	{ title = "Bonus max", key = "xMax", format = F0, width = 68 },
	{ title = "Crits", key = "crits", width = 70 },
}

local HISTORY = { sort = 2,
	{ title = "Session", key = labelOf },
	{ title = "Started", key = "t", format = function(v) return date("%Y-%m-%d %H:%M", v) end, width = 120 },
	{ title = "Kind", key = "kind", width = 80 },
	{ title = "Fights", key = "fights", format = F0, width = 52 },
	{ title = "Segments", key = "segments", format = F0, width = 64 },
	{ title = "Casts", key = "casts", format = F0, width = 52 },
	{ title = "Eff heal", key = "eff", format = F0, width = 72 },
	{ title = "Eff HPM", key = "effHPM", format = F2, width = 62 },
	{ title = "Zones", key = "zones", width = 220 },
}

------------------------------------------------------------------------
-- Filters and controls
------------------------------------------------------------------------

local function cycle(options, current, backwards)
	local index = 1
	for i, option in ipairs(options) do
		if option.value == current then
			index = i
			break
		end
	end
	index = index + (backwards and -1 or 1)
	if index > #options then index = 1 end
	if index < 1 then index = #options end
	return options[index].value
end

local function sessionOptions()
	local options = { { value = "current", label = "Current" }, { value = "all", label = "All" } }
	local sessions = Store.Sessions()
	for i = #sessions, 1, -1 do
		if sessions[i] ~= Store.Current() then
			options[#options + 1] = { value = sessions[i].id, label = Store.SessionLabel(sessions[i]) }
		end
	end
	return options
end

local function zoneOptions()
	local options, seen = { { label = "All" } }, {}
	for _, seg in ipairs(Store.Select({ session = state.filter.session })) do
		if seg.zone and not seen[seg.zone] then
			seen[seg.zone] = true
			local kind = seg.itype == "party" and " [dungeon]" or seg.itype == "raid" and " [raid]" or ""
			options[#options + 1] = { value = seg.zone, label = seg.zone .. kind }
		end
	end
	return options
end

local function segmentOptions()
	local options = { { label = "All" } }
	local segments = Store.Select({ session = state.filter.session, zone = state.filter.zone })
	for i = #segments, 1, -1 do
		options[#options + 1] = { value = segments[i], label = Store.SegmentLabel(segments[i]) }
	end
	return options
end

local function targetOptions()
	local options, seen = { { label = "All" } }, {}
	for _, seg in ipairs(Store.Select(state.filter)) do
		for _, c in ipairs(seg.casts) do
			if c.tg and not seen[c.tg] then
				seen[c.tg] = true
				options[#options + 1] = { value = c.tg, label = c.tg }
			end
		end
	end
	return options
end

local function spellOptions(data)
	local options = { { label = "All" } }
	for _, row in ipairs(data.rows) do
		options[#options + 1] = { value = row.id, label = row.label }
	end
	return options
end

local function optionLabel(options, value)
	for _, option in ipairs(options) do
		if option.value == value then
			return option.label
		end
	end
	return "All"
end

local FILTERS = {
	{ name = "Session", key = "session", options = sessionOptions, resets = { "zone", "segment", "target" } },
	{ name = "Zone", key = "zone", options = zoneOptions, resets = { "segment", "target" } },
	{ name = "Encounter", key = "segment", options = segmentOptions, resets = { "target" } },
	{ name = "Target", key = "target", options = targetOptions, resets = {} },
}

local function setControls(list)
	local x = 0
	for i, def in ipairs(list) do
		local b = controlButtons[i]
		if not b then
			b = newButton(frame.controls)
			controlButtons[i] = b
		end
		b.text:SetText(def[1])
		b:SetWidth(math.max(70, textWidth(b.text) + 14))
		b:ClearAllPoints()
		b:SetPoint("LEFT", x, 0)
		b:SetScript("OnClick", function(_, mouseButton)
			def[2](mouseButton == "RightButton")
			UI.Refresh()
		end)
		b:Show()
		x = x + b:GetWidth() + 4
	end
	for i = #list + 1, #controlButtons do
		controlButtons[i]:Hide()
	end
end

------------------------------------------------------------------------
-- Tabs
------------------------------------------------------------------------

local function show(view)
	textView:SetShown(view == "text")
	tableView.frame:SetShown(view == "table")
	canvas.frame:SetShown(view == "graph")
end

local function overview(data)
	local t, r = data.total, data.agg.total
	local meterFights, fights = 0, 0
	local states = {}
	for _, seg in ipairs(data.segments) do
		if seg.combat then
			fights = fights + 1
			if seg.meterState == "ok" then
				meterFights = meterFights + 1
			elseif seg.meterState then
				states[seg.meterState] = (states[seg.meterState] or 0) + 1
			end
		end
	end
	local lines = {
		("Segments: %d (%d fights, %d with a damage meter reading)"):format(#data.segments, fights, meterFights),
		("Successful casts: %d   cancelled: %d   interrupted: %d   failed: %d"):format(r.casts, r.cancelled,
			r.interrupted, r.failed),
		"",
		"Effective healing: " .. F0(t.eff) .. "    Absorbs: " .. F0(t.absorb),
		"Raw healing (sampled casts only): " .. F0(t.raw) .. "    Overhealing: " .. PCT(t.overPct),
		"Mana spent: " .. F0(t.mana) .. "    of which from listed costs: " .. PCT(t.manaListedPct),
		"Effective HPM: " .. F2(t.effHPM) .. "    Raw HPM: " .. F2(t.rawHPM),
		"Effective HPS while casting: " .. F1(t.effHPS) .. "    Encounter-wide HPS: " .. F1(t.encHPS)
			.. ("    (fight time: %.0f s)"):format(data.agg.encTime),
		"Time lost on cancelled, interrupted and failed casts: " .. F1(r.wasteTime) .. " s",
		"",
		"Most efficient spell ranks by effective HPM:",
	}
	local ranked = {}
	for _, row in ipairs(data.rows) do
		if row.m.effHPM then
			ranked[#ranked + 1] = row
		end
	end
	table.sort(ranked, function(a, b) return a.m.effHPM > b.m.effHPM end)
	for i = 1, math.min(5, #ranked) do
		local row = ranked[i]
		lines[#lines + 1] = ("  %d. %s: %.2f effective HPM over %d casts"):format(i, row.label, row.m.effHPM,
			row.r.bCasts)
	end
	if #ranked == 0 then
		lines[#lines + 1] = "  " .. NA .. " (no healing measured yet)"
	end
	for reason, count in pairs(states) do
		lines[#lines + 1] = ("|cffff9900%d fights without a damage meter reading (%s).|r"):format(count, reason)
	end
	textView:SetText(table.concat(lines, "\n"))
	setControls({})
	show("text")
	return "n/a = not measurable from the collected data. See the README for where each number comes from."
end

local function efficiency(data)
	local detail = state.columnSet == 2
	setControls({ { "Columns: " .. (detail and "healing detail" or "efficiency"), function()
		state.columnSet = detail and 1 or 2
	end } })
	tableView:Set(detail and DETAIL or EFFICIENCY, data.rows)
	show("table")
	if detail then
		return "Raw heal, overheal, crits, min and max come from per-cast heal samples only (Samples column)."
	end
	return "Green = best effective HPM. Eff HPM/HPS count absorbs. Listed% = share of casts whose mana cost "
		.. "is the listed cost, not a measured one."
end

local function comparison(data)
	local settings = data.settings
	local amounts = { 1000, 5000, 10000, 50000, 100000 }
	COMPARISON[10].title = ("Projected mana / %dk eff"):format(settings.compareAmount / 1000)
	local rows, picked = {}, {}
	for _, row in ipairs(data.rows) do
		row.equivalent = Stats.EquivalentMana(row.m.effHPM, settings.compareAmount)
		row.selected = state.selected[row.id]
		rows[#rows + 1] = row
		if row.selected then
			picked[#picked + 1] = row.r
		end
	end
	if #picked > 0 then
		local sum = Stats.Sum(picked)
		sum.encTime = data.agg.encTime
		local m = Stats.Metrics(sum, settings.gcd)
		rows[#rows + 1] = { label = ("Selected group (%d)"):format(#picked), r = sum, m = m, pinned = true,
			equivalent = Stats.EquivalentMana(m.effHPM, settings.compareAmount) }
	end
	setControls({
		{ ("Amount: %dk"):format(settings.compareAmount / 1000), function(backwards)
			local options = {}
			for i, v in ipairs(amounts) do options[i] = { value = v } end
			settings.compareAmount = cycle(options, settings.compareAmount, backwards)
		end },
		{ "Clear selection", function() state.selected = {} end },
	})
	tableView:Set(COMPARISON, rows, function(row)
		if row.id then
			state.selected[row.id] = not state.selected[row.id] or nil
			UI.Refresh()
		end
	end)
	show("table")
	return "Click rows to build a group. All columns are measured except the last: a projection of the mana "
		.. "needed for that much effective healing at the measured effective HPM."
end

local function responsiveness(data)
	setControls({})
	local rows = {}
	for _, row in ipairs(data.rows) do
		rows[#rows + 1] = row
	end
	rows[#rows + 1] = { label = "All spells", r = data.agg.total, m = data.total, pinned = true }
	tableView:Set(RESPONSIVENESS, rows)
	show("table")
	return "Delay = time from cast start to delivery. Health columns need a readable target health: "
		.. "in combat the game may hide it."
end

local function scaling(data)
	setControls({})
	local rows = {}
	for _, row in ipairs(data.rows) do
		local co = Stats.Coefficient(data.segments, row.id)
		if co.n and co.n > 0 then
			local fit = co.fit or {}
			rows[#rows + 1] = { label = row.label, m = {
				n = co.n, mean = co.mean, sem = co.sem, slope = fit.slope, seSlope = fit.seSlope,
				intercept = fit.intercept, seIntercept = fit.seIntercept, r2 = fit.r2,
				xMin = fit.xMin, xMax = fit.xMax, crits = co.critUnknown and "unknown" or "excluded",
			} }
		end
	end
	tableView:Set(SCALING, rows)
	show("table")
	return "Experimental. Heal = base + coefficient x bonus healing, fitted on your own casts; no game formula "
		.. "is assumed. A coefficient needs samples at two or more bonus healing values (change gear)."
end

local function graphs(data)
	local spells = spellOptions(data)
	if state.spell and optionLabel(spells, state.spell) == "All" then
		state.spell = nil
	end
	setControls({
		{ ("Graph %d/%d: %s"):format(state.graph, Graphs.count, Graphs.Title(state.graph)), function(backwards)
			state.graph = state.graph + (backwards and -1 or 1)
			if state.graph > Graphs.count then state.graph = 1 end
			if state.graph < 1 then state.graph = Graphs.count end
		end },
		{ "Spell: " .. optionLabel(spells, state.spell), function(backwards)
			state.spell = cycle(spells, state.spell, backwards)
		end },
	})
	local g = Graphs.Build(state.graph, {
		segments = data.segments, rows = data.rows, spell = state.spell, names = data.names,
		gcd = data.settings.gcd, label = function(id) return spellLabel(id, data.spells) end,
	})
	show("graph")
	canvas:Draw(g)
	return g.note or "Left click a button for the next option, right click for the previous one."
end

local function history()
	local rows = {}
	local spells = Store.Spells()
	local names = {}
	for id, info in pairs(spells) do
		names[id] = info.name
	end
	for _, session in ipairs(Store.Sessions()) do
		local agg = Stats.Aggregate(session.segments, { gcd = Store.Settings().gcd, names = names })
		local m = Stats.Metrics(agg.total, Store.Settings().gcd)
		local zones, seen, fights = {}, {}, 0
		for _, seg in ipairs(session.segments) do
			if seg.zone and not seen[seg.zone] then
				seen[seg.zone] = true
				zones[#zones + 1] = seg.zone
			end
			if seg.combat then
				fights = fights + 1
			end
		end
		rows[#rows + 1] = { id = session.id, label = Store.SessionLabel(session),
			selected = state.historySession == session.id, m = {
				t = session.t, kind = session.kind, fights = fights, segments = #session.segments,
				casts = agg.total.casts, eff = m.eff, effHPM = m.effHPM, zones = table.concat(zones, ", "),
			} }
	end
	local deleteLabel = armed == "delete" and "Click again to delete" or "Delete selected"
	local wipeLabel = armed == "wipe" and "Click again to delete all" or "Delete all history"
	setControls({
		{ "View selected", function()
			if state.historySession then
				local current = Store.Current()
				state.filter = { session = current and current.id == state.historySession and "current"
					or state.historySession }
				state.tab = 2
			end
		end },
		{ "View all sessions", function()
			state.filter = { session = "all" }
			state.tab = 2
		end },
		{ deleteLabel, function()
			if state.historySession and confirmed("delete") then
				if not Store.Delete(state.historySession) then
					print("|cff66ccffHealing Meter|r: the current session cannot be deleted; use /hm reset.")
				end
				state.historySession = nil
				state.filter = { session = "current" }
			end
		end },
		{ wipeLabel, function()
			if confirmed("wipe") then
				Store.DeleteHistory()
				state.filter = { session = "current" }
			end
		end },
	})
	tableView:Set(HISTORY, rows, function(row)
		state.historySession = row.id
		UI.Refresh()
	end)
	show("table")
	return "Click a session to select it. The filters above do not apply to this tab."
end

local function settingsTab()
	local settings = Store.Settings()
	local current = Store.Current()
	local experiment = current and current.kind == "experiment"
	setControls({
		{ ("GCD: %.1f s"):format(settings.gcd), function()
			settings.gcd = settings.gcd == 1.5 and 1 or 1.5
		end },
		{ "Spells: " .. (settings.showAll and "all casts" or "healing only"), function()
			settings.showAll = not settings.showAll
		end },
		{ experiment and "Stop experiment" or "Start experiment", function()
			Store.NewSession(experiment and "normal" or "experiment")
			state.filter = { session = "current" }
		end },
		{ armed == "reset" and "Click again to reset" or "Reset current session", function()
			if confirmed("reset") then
				Store.Reset()
				state.filter = { session = "current" }
			end
		end },
		{ "Export CSV", function() UI.Export("csv") end },
		{ "Export JSON", function() UI.Export("json") end },
	})
	local lines = {
		"GCD: assumed global cooldown, used only by the Eff/GCD column (not measured).",
		"Spells: list only spells with measured healing, or every spell you cast.",
		"Experiment: a separate session for controlled tests, for example casting one rank out of combat on a",
		"  damaged target with different gear. Out of combat the game shows health and mana, so every cast is",
		"  sampled individually.",
		"Export uses the session, zone and encounter filters above.",
		"",
		"What this client has answered since login (run /hm test for the full probe):",
	}
	for _, line in ipairs(ns.api.Report()) do
		lines[#lines + 1] = "  " .. line
	end
	textView:SetText(table.concat(lines, "\n"))
	show("text")
	return "Destructive buttons need a second click."
end

local RENDER = { overview, efficiency, comparison, responsiveness, scaling, graphs, history, settingsTab }

------------------------------------------------------------------------
-- Window
------------------------------------------------------------------------

function UI.Refresh()
	if not (frame and frame:IsShown()) then
		return
	end
	for i, b in ipairs(tabButtons) do
		b.bg:SetColorTexture(i == state.tab and 0.25 or 0.12, i == state.tab and 0.4 or 0.12,
			i == state.tab and 0.7 or 0.12, 1)
	end
	for i, def in ipairs(FILTERS) do
		local label = optionLabel(def.options(), state.filter[def.key])
		filterButtons[i].text:SetText(def.name .. ": " .. label)
	end
	local tab = state.tab
	local note
	if tab == 7 then
		note = history()
	elseif tab == 8 then
		note = settingsTab()
	else
		note = RENDER[tab](compute())
	end
	if state.tab ~= tab then
		return UI.Refresh() -- a control switched tab
	end
	noteText:SetText(note or "")
end

local function saveWindow()
	local point, _, _, x, y = frame:GetPoint(1)
	Store.Settings().window = { point = point, x = x, y = y, w = frame:GetWidth(), h = frame:GetHeight() }
end

local function create()
	frame = CreateFrame("Frame", "HealingMeterFrame", UIParent)
	local saved = Store.Settings().window
	frame:SetSize(saved and saved.w or 1010, saved and saved.h or 440)
	frame:SetPoint(saved and saved.point or "CENTER", UIParent, saved and saved.point or "CENTER",
		saved and saved.x or 0, saved and saved.y or 0)
	frame:SetFrameStrata("MEDIUM")
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:SetResizable(true)
	if frame.SetResizeBounds then
		frame:SetResizeBounds(640, 260)
	elseif frame.SetMinResize then
		frame:SetMinResize(640, 260)
	end
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		saveWindow()
	end)
	fill(frame, "BACKGROUND", 0.04, 0.04, 0.05, 0.94):SetAllPoints()
	tinsert(UISpecialFrames, "HealingMeterFrame")

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 8, -6)
	title:SetText("Healing Meter")

	local close = newButton(frame, 20)
	close:SetPoint("TOPRIGHT", -4, -4)
	close.text:SetText("x")
	close.text:SetJustifyH("CENTER")
	close:SetScript("OnClick", function() frame:Hide() end)

	local grip = CreateFrame("Button", nil, frame)
	grip:SetSize(14, 14)
	grip:SetPoint("BOTTOMRIGHT")
	fill(grip, "OVERLAY", 0.6, 0.6, 0.6, 0.6):SetAllPoints()
	grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
	grip:SetScript("OnMouseUp", function()
		frame:StopMovingOrSizing()
		saveWindow()
		UI.Refresh()
	end)

	local x = 8
	for i, name in ipairs(TABS) do
		local b = newButton(frame)
		b.text:SetText(name)
		b.text:SetJustifyH("CENTER")
		b:SetWidth(textWidth(b.text) + 16)
		b:SetPoint("TOPLEFT", x, -26)
		b:SetScript("OnClick", function()
			state.tab = i
			UI.Refresh()
		end)
		tabButtons[i] = b
		x = x + b:GetWidth() + 3
	end

	x = 8
	for i, def in ipairs(FILTERS) do
		local b = newButton(frame, 200)
		b:SetPoint("TOPLEFT", x, -48)
		b:SetScript("OnClick", function(_, mouseButton)
			state.filter[def.key] = cycle(def.options(), state.filter[def.key], mouseButton == "RightButton")
			for _, key in ipairs(def.resets) do
				state.filter[key] = nil
			end
			UI.Refresh()
		end)
		filterButtons[i] = b
		x = x + 204
	end

	frame.controls = CreateFrame("Frame", nil, frame)
	frame.controls:SetPoint("TOPLEFT", 8, -70)
	frame.controls:SetPoint("TOPRIGHT", -8, -70)
	frame.controls:SetHeight(18)

	noteText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	noteText:SetPoint("BOTTOMLEFT", 8, 5)
	noteText:SetPoint("BOTTOMRIGHT", -20, 5)
	noteText:SetJustifyH("LEFT")
	noteText:SetWordWrap(false)

	body = CreateFrame("Frame", nil, frame)
	body:SetPoint("TOPLEFT", 8, -94)
	body:SetPoint("BOTTOMRIGHT", -8, 22)

	textView = body:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	textView:SetPoint("TOPLEFT")
	textView:SetPoint("BOTTOMRIGHT")
	textView:SetJustifyH("LEFT")
	textView:SetJustifyV("TOP")
	textView:SetSpacing(3)

	tableView = createTable(body)
	canvas = createCanvas(body)

	frame:SetScript("OnShow", UI.Refresh)
	frame:Hide()
end

function UI.Toggle()
	if not frame then
		create()
	end
	if frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end

-- Data changes only when a segment is finalized, a few seconds after a fight.
ns.OnDataChanged = function()
	UI.Refresh()
end
