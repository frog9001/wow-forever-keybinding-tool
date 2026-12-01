-- BarLayout: moves action bars and keybindings between the game and
-- tools/wow-forever-keybindings.html as a block of text.
--
-- Text format, one record per line, fields separated by spaces. Text fields
-- are percent-encoded; "_" is an empty field.
--   WFKB1 <class>
--   bar <bar> <slots> <rows>                      (written by the tool only)
--   slot <bar> <slot> <key> <s|m|i|_> <id> <name> <rank>
--   act <COMMAND> <key> <category> <name>         (category and name: written by the addon only)
--   macro <name> <icon> <body>
-- A bar that has a "bar" line is complete: its slots that have no "slot"
-- line are emptied and unbound. Without a "bar" line only listed slots change.

local ADDON_NAME = ...

local HEADER = "WFKB1"
local SLOTS_PER_BAR = 12
-- Binding command prefix and first action slot (minus one) of Action Bar 1 to 8.
local BARS = {
	{ "ACTIONBUTTON", 0 },
	{ "MULTIACTIONBAR1BUTTON", 60 },
	{ "MULTIACTIONBAR2BUTTON", 48 },
	{ "MULTIACTIONBAR3BUTTON", 24 },
	{ "MULTIACTIONBAR4BUTTON", 36 },
	{ "MULTIACTIONBAR5BUTTON", 144 },
	{ "MULTIACTIONBAR6BUTTON", 156 },
	{ "MULTIACTIONBAR7BUTTON", 168 },
}
local DEFAULT_ICON = "INV_Misc_QuestionMark"

local function Print(msg)
	print("|cff66ccffBarLayout|r: " .. msg)
end

------------------------------------------------------------------------
-- Text fields
------------------------------------------------------------------------

local function enc(s)
	s = tostring(s or "")
	if s == "" then return "_" end
	return (s:gsub("[^%w%-%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end
local function dec(s)
	if not s or s == "_" then return nil end
	return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

------------------------------------------------------------------------
-- Game calls that moved between client generations
------------------------------------------------------------------------

local function spellName(id)
	if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
	if GetSpellInfo then return (GetSpellInfo(id)) end
end
local function spellRank(id)
	local sub
	if C_Spell and C_Spell.GetSpellSubtext then sub = C_Spell.GetSpellSubtext(id)
	elseif GetSpellSubtext then sub = GetSpellSubtext(id) end
	return type(sub) == "string" and sub:match("(%d+)") or nil
end
local function pickupSpell(id)
	if C_Spell and C_Spell.PickupSpell then C_Spell.PickupSpell(id) elseif PickupSpell then PickupSpell(id) end
end
local function itemName(id)
	if C_Item and C_Item.GetItemInfo then return (C_Item.GetItemInfo(id)) end
	if GetItemInfo then return (GetItemInfo(id)) end
end
local function pickupItem(item)
	if C_Item and C_Item.PickupItem then C_Item.PickupItem(item) elseif PickupItem then PickupItem(item) end
end
local function playerClass()
	local _, token = UnitClass("player")
	return (token or ""):lower()
end

------------------------------------------------------------------------
-- The client's binding commands
------------------------------------------------------------------------

local function isBarCommand(command)
	return command:match("^ACTIONBUTTON%d+$") or command:match("^MULTIACTIONBAR%dBUTTON%d+$")
end
-- Every binding command of this client except the bar slots, in the game's
-- order: { command, category, name }. Empty when the client does not list them.
local function gameCommands()
	local list = {}
	if not (GetNumBindings and GetBinding) then return list end
	local header
	for i = 1, GetNumBindings() do
		local command, second = GetBinding(i)
		if type(command) == "string" then
			if command:match("^HEADER_") then
				header = "BINDING_" .. command   -- older clients list the category as a row of its own
			elseif not isBarCommand(command) then
				local category = type(second) == "string" and second:match("^BINDING_HEADER_") and second or header
				local name = GetBindingName and GetBindingName(command) or _G["BINDING_NAME_" .. command]
				list[#list + 1] = { command = command, category = category and (_G[category] or category) or nil,
					name = type(name) == "string" and name or command }
			end
		end
	end
	return list
end

------------------------------------------------------------------------
-- Export
------------------------------------------------------------------------

-- complete: also write a "bar" line per bar, so that applying the text
-- empties and unbinds every slot it does not list. Used for the undo copy;
-- the text shown to the user leaves the bar shapes of the tool alone.
local function Export(complete)
	local lines = { HEADER .. " " .. playerClass() }
	local macros, macroOrder = {}, {}
	for b, bar in ipairs(BARS) do
		if complete then lines[#lines + 1] = ("bar %d %d 1"):format(b, SLOTS_PER_BAR) end
		for i = 1, SLOTS_PER_BAR do
			local slot = bar[2] + i
			local key = GetBindingKey(bar[1] .. i)
			local kind, id = GetActionInfo(slot)
			local t, outId, name, rank = "_", nil, nil, nil
			if kind == "spell" and id then
				t, outId, name, rank = "s", id, spellName(id), spellRank(id)
			elseif kind == "macro" then
				name = GetActionText(slot)
				if not name and id then name = (GetMacroInfo(id)) end
				if name then
					t = "m"
					if not macros[name] then macros[name] = true; macroOrder[#macroOrder + 1] = name end
				end
			elseif kind == "item" and id then
				t, outId, name = "i", id, itemName(id) or ("Item " .. id)
			end
			if t ~= "_" or key then
				lines[#lines + 1] = ("slot %d %d %s %s %s %s %s"):format(b, i, enc(key), t, enc(outId), enc(name), enc(rank))
			end
		end
	end
	for _, c in ipairs(gameCommands()) do
		lines[#lines + 1] = ("act %s %s %s %s"):format(c.command, enc((GetBindingKey(c.command))), enc(c.category), enc(c.name))
	end
	for _, name in ipairs(macroOrder) do
		local _, _, body = GetMacroInfo(name)
		lines[#lines + 1] = ("macro %s _ %s"):format(enc(name), enc(body))
	end
	return table.concat(lines, "\n")
end

------------------------------------------------------------------------
-- Apply
------------------------------------------------------------------------

local function Parse(text)
	local data = { bars = {}, slots = {}, acts = {}, macros = {} }
	local first = true
	for line in (text or ""):gmatch("[^\r\n]+") do
		local f = {}
		for word in line:gmatch("%S+") do f[#f + 1] = word end
		if #f > 0 then
			if first then
				if f[1] ~= HEADER or not f[2] then return nil, "this is not a layout text (it must start with " .. HEADER .. ")" end
				data.class = f[2]:lower()
				first = false
			elseif f[1] == "bar" then
				local b, n = tonumber(f[2]), tonumber(f[3])
				if BARS[b] and n then data.bars[b] = math.max(1, math.min(SLOTS_PER_BAR, n)) end
			elseif f[1] == "slot" then
				local b, i = tonumber(f[2]), tonumber(f[3])
				if BARS[b] and i and i >= 1 and i <= SLOTS_PER_BAR and i == math.floor(i) then
					data.slots[#data.slots + 1] = { bar = b, i = i, key = dec(f[4]), t = f[5] or "_",
						id = tonumber(dec(f[6]) or ""), name = dec(f[7]) }
				end
			elseif f[1] == "act" then
				if f[2] and f[2]:match("^[%u%d_]+$") and not isBarCommand(f[2]) then
					data.acts[#data.acts + 1] = { command = f[2], key = dec(f[3]) }
				end
			elseif f[1] == "macro" then
				local name = dec(f[2])
				if name then data.macros[name] = { icon = dec(f[3]), body = dec(f[4]) or "" } end
			end
		end
	end
	if first then return nil, "the text is empty" end
	return data
end

local function sameAction(slot, s)
	local kind, id = GetActionInfo(slot)
	if s.t == "s" then return kind == "spell" and id == s.id end
	if s.t == "m" then return kind == "macro" and GetActionText(slot) == s.name end
	if s.t == "i" then return kind == "item" and s.id ~= nil and id == s.id end
	return kind == nil
end

-- Puts what the record describes on the cursor. Returns nil, or why it could not.
local function pickup(s, macros)
	if s.t == "s" then
		if not s.id then return "no spell ID" end
		pickupSpell(s.id)
	elseif s.t == "m" then
		if not s.name then return "no macro name" end
		if (GetMacroIndexByName(s.name) or 0) == 0 then
			-- An existing macro of the same name is used as it is; only a missing one is created.
			local m = macros[s.name] or {}
			CreateMacro(s.name, m.icon or DEFAULT_ICON, m.body or "")
			if (GetMacroIndexByName(s.name) or 0) == 0 then return "macro could not be created" end
		end
		PickupMacro(s.name)
	elseif s.t == "i" then
		pickupItem(s.id or s.name)
	end
	if not GetCursorInfo() then
		return s.t == "s" and "spell not known" or s.t == "i" and "item not found" or "nothing to place"
	end
end

local function Apply(text, isUndo)
	if InCombatLockdown() then Print("not in combat: leave combat and try again.") return false end
	local data, err = Parse(text)
	if not data then Print(err .. ".") return false end
	if data.class ~= playerClass() then
		Print(("this layout is for a %s, you are a %s. Nothing changed."):format(data.class, playerClass()))
		return false
	end
	if not isUndo then BarLayoutDB.backup = Export(true) end

	-- A bar with a "bar" line is complete: add an empty record for every slot it does not list.
	local listed = {}
	for _, s in ipairs(data.slots) do listed[s.bar * 100 + s.i] = true end
	for b, count in pairs(data.bars) do
		for i = 1, count do
			if not listed[b * 100 + i] then data.slots[#data.slots + 1] = { bar = b, i = i, t = "_" } end
		end
	end

	local placed, cleared, failed = 0, 0, {}
	ClearCursor()
	for _, s in ipairs(data.slots) do
		local slot = BARS[s.bar][2] + s.i
		if not sameAction(slot, s) then
			if s.t == "_" then
				PickupAction(slot)
				ClearCursor()
				cleared = cleared + 1
			else
				local why = pickup(s, data.macros)
				if not why then
					PlaceAction(slot)
					ClearCursor()   -- drops what was in the slot before
					if sameAction(slot, s) or (s.t == "i" and GetActionInfo(slot) == "item") then placed = placed + 1
					else why = "the game refused it" end
				end
				if why then
					ClearCursor()
					failed[#failed + 1] = ("bar %d slot %d, %s: %s"):format(s.bar, s.i, s.name or tostring(s.id), why)
				end
			end
		end
	end

	-- Bindings: free every command first, then bind, so that a key moving
	-- from one command to another is not lost.
	local binds = {}
	for _, s in ipairs(data.slots) do binds[#binds + 1] = { command = BARS[s.bar][1] .. s.i, key = s.key } end
	-- The tool also lists commands of other client versions: those this client lacks are skipped.
	local known, any, skipped = {}, false, {}
	for _, c in ipairs(gameCommands()) do known[c.command] = true; any = true end
	for _, a in ipairs(data.acts) do
		if known[a.command] or not any then binds[#binds + 1] = a
		elseif a.key then skipped[#skipped + 1] = a.command end
	end
	for _, bind in ipairs(binds) do
		local keys = { GetBindingKey(bind.command) }
		for _, key in ipairs(keys) do SetBinding(key) end
	end
	local bound = 0
	for _, bind in ipairs(binds) do
		if bind.key then
			if SetBinding(bind.key, bind.command) then bound = bound + 1
			else failed[#failed + 1] = ("key %s for %s: the game refused it"):format(bind.key, bind.command) end
		end
	end
	local set = GetCurrentBindingSet and GetCurrentBindingSet() or 1
	if SaveBindings then SaveBindings(set) end

	Print(("%s: %d placed, %d emptied, %d keys bound, %d problems."):format(isUndo and "previous layout restored" or "layout applied",
		placed, cleared, bound, #failed))
	for _, line in ipairs(failed) do Print("  " .. line) end
	if #skipped > 0 then
		local shown = table.concat(skipped, ", ", 1, math.min(#skipped, 12)) .. (#skipped > 12 and ", ..." or "")
		Print(("%d keybindings skipped, this client has no such command: %s"):format(#skipped, shown))
	end
	if not isUndo then Print("use Undo (or /barlayout undo) to go back.") end
	return true
end

local function Undo()
	if not BarLayoutDB.backup then Print("nothing to undo.") return end
	Apply(BarLayoutDB.backup, true)
end

------------------------------------------------------------------------
-- Window
------------------------------------------------------------------------

local window
local function fill(parent, layer, r, g, b, a)
	local tex = parent:CreateTexture(nil, layer)
	tex:SetColorTexture(r, g, b, a)
	return tex
end
local function newButton(parent, label, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(90, 20)
	fill(b, "BACKGROUND", 0.2, 0.2, 0.2, 1):SetAllPoints()
	fill(b, "HIGHLIGHT", 1, 1, 1, 0.12):SetAllPoints()
	local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	text:SetPoint("CENTER")
	text:SetText(label)
	b:SetScript("OnClick", onClick)
	return b
end

local function ShowWindow()
	if not window then
		local f = CreateFrame("Frame", "BarLayoutFrame", UIParent)
		f:SetSize(560, 400)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:EnableMouse(true)
		f:SetMovable(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		fill(f, "BACKGROUND", 0.05, 0.05, 0.05, 0.96):SetAllPoints()
		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 8, -8)
		title:SetText("BarLayout: paste a layout and Apply, or Export and copy (Ctrl+A, Ctrl+C)")

		local scroll = CreateFrame("ScrollFrame", nil, f)
		scroll:SetPoint("TOPLEFT", 8, -30)
		scroll:SetPoint("BOTTOMRIGHT", -8, 36)
		scroll:EnableMouseWheel(true)
		fill(scroll, "BACKGROUND", 0, 0, 0, 0.5):SetAllPoints()
		local edit = CreateFrame("EditBox", nil, scroll)
		edit:SetMultiLine(true)
		edit:SetAutoFocus(false)
		edit:SetFontObject("GameFontHighlightSmall")
		edit:SetWidth(540)
		edit:SetMaxLetters(0)
		edit:SetScript("OnEscapePressed", function() f:Hide() end)
		scroll:SetScrollChild(edit)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = self:GetVerticalScrollRange()
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40)))
		end)
		scroll:SetScript("OnMouseDown", function() edit:SetFocus() end)
		f.edit = edit

		local function show(text)
			edit:SetText(text)
			edit:SetFocus()
			edit:HighlightText()
		end
		local export = newButton(f, "Export", function() show(Export(false)) end)
		export:SetPoint("BOTTOMLEFT", 8, 8)
		local apply = newButton(f, "Apply", function() Apply(edit:GetText()) end)
		apply:SetPoint("LEFT", export, "RIGHT", 6, 0)
		local undo = newButton(f, "Undo", Undo)
		undo:SetPoint("LEFT", apply, "RIGHT", 6, 0)
		local clear = newButton(f, "Clear text", function() show("") end)
		clear:SetPoint("LEFT", undo, "RIGHT", 6, 0)
		local close = newButton(f, "Close", function() f:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -8, 8)
		window = f
	end
	window:Show()
	window.edit:SetFocus()
end

------------------------------------------------------------------------
-- Startup and slash commands
------------------------------------------------------------------------

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, _, name)
	if name ~= ADDON_NAME then return end
	BarLayoutDB = BarLayoutDB or {}
	self:UnregisterEvent("ADDON_LOADED")
end)

SLASH_BARLAYOUT1 = "/barlayout"
SLASH_BARLAYOUT2 = "/bl"
SlashCmdList["BARLAYOUT"] = function(msg)
	local command = (msg or ""):lower():match("^%s*(%S*)")
	if command == "undo" then Undo()
	elseif command == "" then ShowWindow()
	else Print("/barlayout = window; /barlayout undo = restore the layout from before the last Apply") end
end

-- For the test harness.
BarLayout = { Export = Export, Apply = Apply, Parse = Parse }
