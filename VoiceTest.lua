-- VoiceTest (temporary): /cr voicetest. Plays recorded test fragments of the voices on
-- the short list, put together as the addon would say them: a countdown, the name of a
-- spell alone or after "Use" / "Cast" / "Don't use", and the early warning "name in
-- ten". Every fragment is a file of its own (tools/gen_voice.py), played one after the
-- other. Remove this file, VoiceTestData.lua and Media/voicetest/ once a voice is chosen.
local _, ns = ...

local VoiceTest = {}
ns.VoiceTest = VoiceTest

local FOLDER = "Interface\\AddOns\\CritReminder\\Media\\voicetest\\"
local GAP = 0.04 -- seconds between two fragments of one phrase
local NAME_W, BUTTON_W, ROW_H = 96, 96, 26

-- What each button plays: fragments in order ("name" = the chosen spell).
local PHRASES = {
	{ label = "Countdown", countdown = true, tip = "Five to one, each number on its second, then the name." },
	{ label = "Name", parts = { "name" } },
	{ label = "Use ...", parts = { "use", "name" } },
	{ label = "Cast ...", parts = { "cast", "name" } },
	{ label = "Don't use ...", parts = { "dontuse", "name" } },
	{ label = "... in ten", parts = { "name", "in10" }, tip = "The early warning." },
}

local win, last
local levelIndex, spellIndex = 2, 1
local levelButtons, spellButtons = {}, {}
local token = 0 -- a newer phrase or Stop cancels what is still to come
local handles = {}

local function Stop()
	token = token + 1
	for _, handle in ipairs(handles) do StopSound(handle) end
	handles = {}
end

local function PlayClip(voice, clip)
	local level = ns.VoiceTestData.levels[levelIndex]
	local ok, handle = PlaySoundFile(FOLDER .. voice.id .. "_" .. clip .. "_" .. level.key .. ".ogg", "Master")
	if ok and handle then table.insert(handles, handle) end
	return ok
end

--- Play fragments at set times: `list` holds { clip, seconds from now }.
local function PlayAt(voice, list)
	Stop()
	local mine = token
	for _, item in ipairs(list) do
		local clip, at = item[1], item[2]
		if at <= 0 then
			if not PlayClip(voice, clip) then
				last:SetText("Could not play the clips (restart the game after new files)")
				return
			end
		else
			C_Timer.After(at, function()
				if token == mine then PlayClip(voice, clip) end
			end)
		end
	end
end

local function Play(voice, phrase)
	local data = ns.VoiceTestData
	local spell = data.spells[spellIndex]
	local list = {}
	if phrase.countdown then
		for i = 5, 1, -1 do table.insert(list, { "n" .. i, 5 - i }) end
		table.insert(list, { spell.key, 5 })
	else
		local at = 0
		for _, part in ipairs(phrase.parts) do
			local clip = part == "name" and spell.key or part
			table.insert(list, { clip, at })
			at = at + (voice.length[clip] or 0.6) + GAP
		end
	end
	last:SetText("Playing: " .. voice.name .. " - " .. phrase.label .. " - " .. data.levels[levelIndex].name)
	PlayAt(voice, list)
end

local function RefreshChoices()
	for i, button in ipairs(levelButtons) do button:SetSelected(i == levelIndex) end
	for i, button in ipairs(spellButtons) do button:SetSelected(i == spellIndex) end
end

local function Build()
	local W = ns.W
	local data = ns.VoiceTestData
	local width = 36 + NAME_W + #PHRASES * (BUTTON_W + 4)
	win = W.Window("CritReminderVoiceTest", "Voice test", width, 214 + math.max(1, #data.voices) * ROW_H)
	win:SetFrameStrata("DIALOG")

	local intro = W.Label(win, "Every word is a recording of its own, put together when played. Sounds play on the Master channel, so set Master volume as you raid.", "GameFontDisableSmall")
	intro:SetPoint("TOPLEFT", 18, -40)
	intro:SetWidth(width - 36)

	local levelLabel = W.Label(win, "Loudness:")
	levelLabel:SetPoint("TOPLEFT", 18, -76)
	for i, level in ipairs(data.levels) do
		local button = W.Button(win, level.name, 80, 22, function()
			levelIndex = i
			RefreshChoices()
		end)
		button:SetPoint("LEFT", levelLabel, "LEFT", NAME_W + (i - 1) * 84, 0)
		levelButtons[i] = button
	end
	local spellLabel = W.Label(win, "Spell name:")
	spellLabel:SetPoint("TOPLEFT", levelLabel, "BOTTOMLEFT", 0, -14)
	for i, spell in ipairs(data.spells) do
		local button = W.Button(win, spell.name, 130, 22, function()
			spellIndex = i
			RefreshChoices()
		end)
		button:SetPoint("LEFT", spellLabel, "LEFT", NAME_W + (i - 1) * 134, 0)
		spellButtons[i] = button
	end
	if levelIndex > #data.levels then levelIndex = math.max(1, #data.levels) end

	if #data.voices == 0 then
		local none = W.Label(win, "No clips yet: run tools/gen_voice.py and restart the game.")
		none:SetPoint("TOPLEFT", 18, -150)
	end
	for index, voice in ipairs(data.voices) do
		local name = W.Label(win, voice.name .. (voice.gender == "female" and " (f)" or voice.gender == "male" and " (m)" or ""))
		name:SetPoint("TOPLEFT", 18, -146 - (index - 1) * ROW_H)
		name:SetWidth(NAME_W - 6)
		name:SetWordWrap(false)
		for i, phrase in ipairs(PHRASES) do
			local button = W.Button(win, phrase.label, BUTTON_W, 22, function() Play(voice, phrase) end)
			button:SetPoint("LEFT", name, "LEFT", NAME_W + (i - 1) * (BUTTON_W + 4), 0)
			if phrase.tip then
				button:HookScript("OnEnter", function(self)
					GameTooltip:SetOwner(self, "ANCHOR_TOP")
					GameTooltip:AddLine(phrase.tip, 1, 1, 1, true)
					GameTooltip:Show()
				end)
				button:HookScript("OnLeave", GameTooltip_Hide)
			end
		end
	end

	last = W.Label(win, "", "GameFontNormal")
	last:SetPoint("BOTTOMLEFT", 18, 52)
	last:SetWidth(width - 36)

	W.Footer(win)
	local close = W.Button(win, "Close", 90, 24, function() win:Hide() end)
	close:SetPoint("BOTTOMRIGHT", -16, 14)
	local stop = W.Button(win, "Stop", 70, 24, Stop)
	stop:SetPoint("RIGHT", close, "LEFT", -6, 0)
	-- For comparison: the numbers as the addon says them today (BigWigs voice or text-to-speech).
	local current = W.Button(win, "Compare: current countdown", 200, 24, function()
		Stop()
		local mine = token
		last:SetText("Playing: the countdown as set under Appearance & sound")
		for i = 5, 1, -1 do
			C_Timer.After(5 - i, function()
				if token == mine then ns.Voice.SayNumber(i) end
			end)
		end
	end)
	current:SetPoint("BOTTOMLEFT", 16, 14)
	win:SetScript("OnHide", Stop)
	RefreshChoices()
end

function VoiceTest:Toggle()
	if not win then Build() end
	win:SetShown(not win:IsShown())
end
