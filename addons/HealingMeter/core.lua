-- Healing Meter: startup and slash commands.

local ADDON_NAME, ns = ...

local function Print(msg)
	print("|cff66ccffHealing Meter|r: " .. msg)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			ns.Store.Init()
			self:UnregisterEvent("ADDON_LOADED")
		end
	elseif event == "PLAYER_LOGIN" then
		ns.Store.NewSession("normal")
		ns.api.Listen(ns.Collector.OnEvent)
	end
end)

local function Test()
	local passed, failures = ns.SelfTest()
	Print(("self-test: %d checks passed, %d failed."):format(passed, #failures))
	for _, failure in ipairs(failures) do
		Print("  FAILED: " .. failure)
	end
	Print("what this client provides:")
	for _, line in ipairs(ns.api.Report(true)) do
		print("  " .. line)
	end
end

SLASH_HEALINGMETER1 = "/hm"
SLASH_HEALINGMETER2 = "/healingmeter"
SlashCmdList.HEALINGMETER = function(msg)
	local command, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
	command = command:lower()
	if command == "" then
		ns.UI.Toggle()
	elseif command == "reset" then
		ns.Store.Reset()
		ns.UI.Refresh()
		Print("current session reset. History is kept; delete it from the History tab.")
	elseif command == "export" then
		ns.UI.Export(rest:lower() == "json" and "json" or "csv")
	elseif command == "test" then
		Test()
	elseif command == "experiment" then
		if rest:lower() == "stop" then
			ns.Store.NewSession("normal")
			Print("experiment stopped, normal session started.")
		else
			ns.Store.NewSession("experiment", rest ~= "" and rest or nil)
			Print("experimental session started. /hm experiment stop to end it.")
		end
		ns.UI.Refresh()
	else
		Print("/hm = window; /hm reset; /hm export [csv|json]; /hm test; /hm experiment [name|stop]")
	end
end
