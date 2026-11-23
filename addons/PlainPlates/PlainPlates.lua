-- PlainPlates: simple, clear nameplates for WoW Forever (interface 16001).
--
-- How it works:
--   1. Almost everything (threat, auras, health text, cast bar) is driven by
--      the game's own settings (CVars), which the addon sets at login.
--   2. The rest is cosmetic, on top of Blizzard's nameplates: flat bar, dark
--      background, crisp white border on the target, dimmed non-targets.
--
-- The addon never reads health, names or threat: on this client those are
-- "secret values" and the game draws them itself.

local ADDON_NAME = ...

------------------------------------------------------------------------
-- CONFIGURATION: edit here, then /reload
------------------------------------------------------------------------
local CFG = {
	-- Looks
	restyle         = true,                      -- false = only change the game settings
	flatBars        = true,                      -- flat-colored health bar
	barTexture      = "Interface\\Buttons\\WHITE8x8",
	background      = { 0.07, 0.07, 0.07 },      -- color behind the bar (opaque)
	targetOutline   = 2,                         -- target border thickness (0 = Blizzard's border)
	dimNonTarget    = 0.25,                      -- veil on non-target bars (0 = none, 1 = black)

	-- What to show (applied through the game settings)
	healthPercent   = false,   -- health percentage on the bar
	rarityIcon      = true,    -- small icon for elites / rares
	enemyDebuffs    = true,    -- debuffs on enemies (game's own filter)
	enemyBuffs      = false,   -- enemy buffs
	crowdControl    = true,    -- crowd control icon (stun, sheep...)
	castSpellName   = true,
	castSpellIcon   = true,
	castTargetName  = false,   -- name of the cast's target
	importantCasts  = true,    -- highlight casts the game considers important
	castOnYou       = true,    -- highlight casts aimed at you
	friendlyNameOnly = true,   -- friendly players: name only, class colored
	classColors     = true,    -- class-colored player bars
}
------------------------------------------------------------------------

local WHITE = "Interface\\Buttons\\WHITE8x8"

local function Print(msg)
	print("|cff66ccffPlainPlates|r: " .. msg)
end

------------------------------------------------------------------------
-- Game settings (CVars)
------------------------------------------------------------------------

-- Bitfield CVars: { name, enum name, { bit = value } }
local BITFIELDS = {
	-- No threat display: all three indicators off.
	{ "nameplateThreatDisplay", "NamePlateThreatDisplay", {
		Progressive = false, Flash = false, HealthBarColor = false,
	} },
	{ "nameplateInfoDisplay", "NamePlateInfoDisplay", {
		CurrentHealthPercent = CFG.healthPercent,
		CurrentHealthValue = false,
		RarityIcon = CFG.rarityIcon,
	} },
	{ "nameplateCastBarDisplay", "NamePlateCastBarDisplay", {
		SpellName = CFG.castSpellName,
		SpellIcon = CFG.castSpellIcon,
		SpellTarget = CFG.castTargetName,
		HighlightImportantCasts = CFG.importantCasts,
		HighlightWhenCastTarget = CFG.castOnYou,
	} },
	{ "nameplateEnemyNpcAuraDisplay", "NamePlateEnemyNpcAuraDisplay", {
		Buffs = CFG.enemyBuffs, Debuffs = CFG.enemyDebuffs, CrowdControl = CFG.crowdControl,
	} },
	{ "nameplateEnemyPlayerAuraDisplay", "NamePlateEnemyPlayerAuraDisplay", {
		Buffs = CFG.enemyBuffs, Debuffs = CFG.enemyDebuffs, LossOfControl = CFG.crowdControl,
	} },
}

-- Plain CVars: { name, value }
local PLAIN = {
	{ "nameplateShowOnlyNameForFriendlyPlayerUnits", CFG.friendlyNameOnly },
	{ "nameplateUseClassColorForFriendlyPlayerUnitNames", CFG.friendlyNameOnly },
	{ "nameplateShowClassColor", CFG.classColors },
	{ "nameplateShowFriendlyClassColor", CFG.classColors },
}

local function CVarExists(name)
	return C_CVar.GetCVar(name) ~= nil
end

-- Save the original values once, so /pp off can restore them.
local function BackupCVars()
	if PlainPlatesDB.backup then
		return
	end
	local backup = {}
	for _, entry in ipairs(BITFIELDS) do
		backup[entry[1]] = C_CVar.GetCVar(entry[1])
	end
	for _, entry in ipairs(PLAIN) do
		backup[entry[1]] = C_CVar.GetCVar(entry[1])
	end
	PlainPlatesDB.backup = backup
end

local function ApplyCVars()
	BackupCVars()
	local missing = 0
	for _, entry in ipairs(BITFIELDS) do
		local name, enum = entry[1], Enum[entry[2]]
		if enum and CVarExists(name) then
			for key, value in pairs(entry[3]) do
				local index = enum[key]
				if index then
					if not C_CVar.SetCVarBitfield(name, index, value and true or false) then
						missing = missing + 1
					end
				else
					missing = missing + 1
				end
			end
		else
			missing = missing + 1
		end
	end
	for _, entry in ipairs(PLAIN) do
		if CVarExists(entry[1]) then
			C_CVar.SetCVar(entry[1], entry[2] and "1" or "0")
		else
			missing = missing + 1
		end
	end
	return missing
end

local function RestoreCVars()
	local backup = PlainPlatesDB.backup
	if not backup then
		return false
	end
	for name, value in pairs(backup) do
		C_CVar.SetCVar(name, value)
	end
	PlainPlatesDB.backup = nil
	return true
end

------------------------------------------------------------------------
-- Nameplate looks
------------------------------------------------------------------------

local stylingBroken = false

local function StyleUnitFrame(unitFrame)
	if unitFrame:IsForbidden() then
		return
	end

	-- The game's "Classic" style has custom-fitted border art: leave it alone.
	if NamePlateSetupOptions and NamePlateSetupOptions.useClassicHealthBar then
		return
	end

	local container = unitFrame.HealthBarsContainer
	local bar = container and container.healthBar
	if not bar then
		return
	end

	if CFG.flatBars then
		if bar.barTexture then
			bar.barTexture:SetTexture(CFG.barTexture)
		end

		local bg = bar.bgTexture
		if bg then
			bg:ClearAllPoints()
			bg:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1)
			bg:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1)
			bg:SetColorTexture(CFG.background[1], CFG.background[2], CFG.background[3], 1)
		end
	end

	-- Target border: the game shows, hides and colors it (white = target,
	-- orange = focus). We only change its shape: a solid rectangle behind
	-- the background, sticking out as a crisp outline.
	local border = bar.selectedBorder
	if border and CFG.targetOutline > 0 and CFG.flatBars then
		local size = CFG.targetOutline + 1
		border:SetTexture(WHITE)
		border:SetDrawLayer("BACKGROUND", -1)
		border:ClearAllPoints()
		border:SetPoint("TOPLEFT", bar, "TOPLEFT", -size, size)
		border:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", size, -size)
	end

	-- Dark veil on non-targets: also toggled by the game.
	local dim = bar.deselectedOverlay
	if dim then
		dim:ClearAllPoints()
		dim:SetAllPoints(bar)
		dim:SetColorTexture(0, 0, 0, CFG.dimNonTarget)
	end
end

local function Style(unitFrame)
	if stylingBroken then
		return
	end
	local ok, err = pcall(StyleUnitFrame, unitFrame)
	if not ok then
		-- If a patch changes the nameplates, stop instead of flooding the screen with errors.
		stylingBroken = true
		Print("restyling disabled after an error: " .. tostring(err))
	end
end

local hooked = {}

local function OnPlateAdded(unit, isRetry)
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	local unitFrame = plate and plate.UnitFrame
	if not unitFrame then
		-- The game may not have attached its UnitFrame yet: retry next frame.
		if not isRetry then
			C_Timer.After(0, function() OnPlateAdded(unit, true) end)
		end
		return
	end

	if not hooked[unitFrame] then
		hooked[unitFrame] = true
		-- The game reapplies its textures on every UpdateAnchors: run right after it.
		hooksecurefunc(unitFrame, "UpdateAnchors", Style)
	end
	Style(unitFrame)
end

local function StyleAllPlates()
	for _, plate in pairs(C_NamePlate.GetNamePlates()) do
		if plate.UnitFrame then
			if not hooked[plate.UnitFrame] then
				hooked[plate.UnitFrame] = true
				hooksecurefunc(plate.UnitFrame, "UpdateAnchors", Style)
			end
			Style(plate.UnitFrame)
		end
	end
end

------------------------------------------------------------------------
-- Startup and slash commands
------------------------------------------------------------------------

local function ApplySettings()
	local missing = ApplyCVars()
	if missing > 0 then
		Print(missing .. " settings could not be applied on this client (skipped).")
	end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			PlainPlatesDB = PlainPlatesDB or {}
			self:UnregisterEvent("ADDON_LOADED")
		end
	elseif event == "PLAYER_LOGIN" then
		if PlainPlatesDB.disabled then
			return
		end
		if CFG.restyle then
			self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
			StyleAllPlates()
		end
		-- Nameplate settings can't be changed in combat (e.g. /reload
		-- mid-fight): wait until it ends.
		if InCombatLockdown() then
			self:RegisterEvent("PLAYER_REGEN_ENABLED")
		else
			ApplySettings()
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		self:UnregisterEvent("PLAYER_REGEN_ENABLED")
		ApplySettings()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		OnPlateAdded(arg1)
	end
end)

SLASH_PLAINPLATES1 = "/plainplates"
SLASH_PLAINPLATES2 = "/pp"
SlashCmdList.PLAINPLATES = function(msg)
	msg = (msg or ""):lower():match("^%s*(%S*)")

	if InCombatLockdown() then
		Print("not available in combat, try again afterwards.")
		return
	end

	if msg == "off" then
		PlainPlatesDB.disabled = true
		if RestoreCVars() then
			Print("original settings restored. /reload to remove the restyling too.")
		else
			Print("disabled. /reload to apply.")
		end
	elseif msg == "on" then
		PlainPlatesDB.disabled = nil
		Print("enabled. /reload to apply.")
	else
		Print("/pp off = restore original settings and disable; /pp on = enable again.")
	end
end
