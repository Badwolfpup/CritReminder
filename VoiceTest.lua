-- VoiceTest (temporary): /cr voicetest. Plays the recorded test clips ("Five, four,
-- three, two, one, Arcane Surge") of every voice at each loudness level, to choose a
-- voice and a level by ear. The clips come from tools/gen_voice.py. Remove this file,
-- VoiceTestData.lua and Media/voicetest/ once a voice is chosen.
local _, ns = ...

local VoiceTest = {}
ns.VoiceTest = VoiceTest

local FOLDER = "Interface\\AddOns\\CritReminder\\Media\\voicetest\\"
local COLUMNS = 2
local ROW_H = 24
local win, last, handle

local function Stop()
	if handle then StopSound(handle) end
	handle = nil
end

local function Play(voice, level)
	Stop()
	local ok, soundHandle = PlaySoundFile(FOLDER .. voice.id .. "_" .. level.key .. ".ogg", "Master")
	handle = ok and soundHandle or nil
	if ok then
		last:SetText("Playing: " .. voice.name .. " - " .. level.name)
	else
		last:SetText("Could not play " .. voice.name .. " - " .. level.name .. " (restart the game after new files)")
	end
end

local function Build()
	local W = ns.W
	local data = ns.VoiceTestData
	local rows = math.max(1, math.ceil(#data.voices / COLUMNS))
	win = W.Window("CritReminderVoiceTest", "Voice test", 40 + COLUMNS * 320, 150 + rows * ROW_H)
	win:SetFrameStrata("DIALOG")

	local intro = W.Label(win, "Each button plays \"Five, four, three, two, one, Arcane Surge\". Sounds play on the Master channel, so set Master volume as you raid.", "GameFontDisableSmall")
	intro:SetPoint("TOPLEFT", 18, -40)
	intro:SetWidth(COLUMNS * 320)

	if #data.voices == 0 then
		local none = W.Label(win, "No clips yet: run tools/gen_voice.py and restart the game.")
		none:SetPoint("TOPLEFT", 18, -76)
	end
	for index, voice in ipairs(data.voices) do
		local column = (index - 1) % COLUMNS
		local row = math.floor((index - 1) / COLUMNS)
		local name = W.Label(win, voice.name .. (voice.gender == "female" and " (f)" or voice.gender == "male" and " (m)" or ""))
		name:SetPoint("TOPLEFT", 18 + column * 320, -80 - row * ROW_H)
		name:SetWidth(84)
		name:SetWordWrap(false)
		for i, level in ipairs(data.levels) do
			local button = W.Button(win, level.name, 64, 20, function() Play(voice, level) end)
			button:SetPoint("LEFT", name, "LEFT", 88 + (i - 1) * 68, 0)
		end
	end

	last = W.Label(win, "", "GameFontNormal")
	last:SetPoint("BOTTOMLEFT", 18, 52)
	last:SetWidth(COLUMNS * 320)

	W.Footer(win)
	local close = W.Button(win, "Close", 90, 24, function() win:Hide() end)
	close:SetPoint("BOTTOMRIGHT", -16, 14)
	local stop = W.Button(win, "Stop", 70, 24, Stop)
	stop:SetPoint("RIGHT", close, "LEFT", -6, 0)
	-- For comparison: the numbers as the addon says them today (BigWigs voice or text-to-speech).
	local current = W.Button(win, "Compare: current countdown", 200, 24, function()
		Stop()
		last:SetText("Playing: the countdown as set under Appearance & sound")
		for i = 5, 1, -1 do
			C_Timer.After(5 - i, function() ns.Voice.SayNumber(i) end)
		end
	end)
	current:SetPoint("BOTTOMLEFT", 16, 14)
	win:SetScript("OnHide", Stop)
end

function VoiceTest:Toggle()
	if not win then Build() end
	win:SetShown(not win:IsShown())
end
