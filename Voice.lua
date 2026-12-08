-- Voice: spoken countdown ("5, 4, 3, 2, 1") before each reminder, an optional early
-- heads-up ("Combustion in 10"), and optionally the reminder's name at zero.
--
-- Sources:
--   bigwigs - BigWigs' own countdown voices through its public API (BigWigsAPI).
--             Nothing is copied; the sounds are played from BigWigs' install.
--   tts     - WoW's built-in text-to-speech (C_VoiceChat.SpeakText, Windows voices).
--   off     - no countdown.
-- Name at zero and the heads-up always use text-to-speech, since BigWigs voices
-- only say numbers.
local _, ns = ...

local Voice = {}
ns.Voice = Voice

local DEFAULT_BIGWIGS_VOICE = "English: Amy"

--------------------------------------------------------------------------------
-- Pure countdown logic (unit tested)
--

--- Which number to say now, or nil. `lastSpoken` is the last number said for this
--- reminder (nil if none). Each whole number 1..from is said once, just as
--- `remaining` drops below it (5 is said at 5.0s left). If counting starts
--- mid-second (e.g. 3.4s left), it waits for the next whole number instead of
--- saying "4" late.
function Voice.NextNumber(lastSpoken, remaining, from)
	if remaining <= 0 then return nil end
	local n = math.ceil(remaining)
	if n > from then return nil end
	if lastSpoken and n >= lastSpoken then return nil end
	if not lastSpoken and (n - remaining) > 0.25 then
		-- Started mid-second (e.g. 3.4s left): wait for the next whole number.
		return nil
	end
	return n
end

--------------------------------------------------------------------------------
-- Sources
--

function Voice.HasBigWigs()
	return type(BigWigsAPI) == "table" and BigWigsAPI.GetCountdownSound ~= nil
end

--- BigWigs voices as { {id, name}, ... } sorted by name, without "none".
function Voice.GetBigWigsVoices()
	local list = {}
	if not Voice.HasBigWigs() then return list end
	for id, name in pairs(BigWigsAPI:GetCountdownList()) do
		if id ~= "none" then
			table.insert(list, { id = id, name = name })
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

function Voice.GetBigWigsVoiceName(id)
	for _, v in ipairs(Voice.GetBigWigsVoices()) do
		if v.id == id then return v.name end
	end
	return id or "?"
end

function Voice.GetTtsVoices()
	return C_VoiceChat.GetTtsVoices() or {}
end

local function TtsVoiceID()
	local wanted = ns.db.voice.ttsVoice
	local first
	for _, v in ipairs(Voice.GetTtsVoices()) do
		first = first or v.voiceID
		if v.voiceID == wanted then return wanted end
	end
	return first
end

function Voice.GetTtsVoiceName()
	local id = TtsVoiceID()
	for _, v in ipairs(Voice.GetTtsVoices()) do
		if v.voiceID == id then return v.name end
	end
	return "No voice found"
end

--- Seconds to send speech ahead of time, so the voice is heard on time rather than
--- after text-to-speech has warmed up.
function Voice.Lead()
	return ns.Clamp(ns.db.voice.ttsLead or 0, 0, 1)
end

function Voice.Speak(text)
	local id = TtsVoiceID()
	if not id or not text or text == "" then return end
	local v = ns.db.voice
	C_VoiceChat.SpeakText(id, text, v.ttsRate, v.ttsVolume, true)
end

--- Say one countdown number with the configured source.
function Voice.SayNumber(n)
	local v = ns.db.voice
	if v.mode == "bigwigs" and Voice.HasBigWigs() then
		local sound = BigWigsAPI:GetCountdownSound(v.bigwigsVoice or DEFAULT_BIGWIGS_VOICE, n)
		if sound then
			PlaySoundFile(sound, "Master")
		end
	elseif v.mode == "tts" or (v.mode == "bigwigs" and not Voice.HasBigWigs()) then
		Voice.Speak(tostring(n))
	end
end

--------------------------------------------------------------------------------
-- Engine hooks
--

--- Called by the engine every tick with the soonest entry in its countdown.
--- Only that one is counted, so overlapping countdowns don't talk over each other.
--- `spoken` is per-run state: { [entry] = lastNumber }. `upcoming.from` caps the
--- first number (an entry with a 3 s countdown counts from 3).
function Voice.Tick(spoken, upcoming)
	local v = ns.db.voice
	if v.mode == "off" or not upcoming then return end
	local n = Voice.NextNumber(spoken[upcoming.entry], upcoming.remaining, upcoming.from or v.from)
	if n then
		spoken[upcoming.entry] = n
		Voice.SayNumber(n)
	end
end

--- Early heads-up: "Combustion in 10". Always text-to-speech, since BigWigs voices
--- only contain numbers.
function Voice.OnEarly(entry, remaining)
	if ns.db.voice.mode == "off" then return end
	local _, name = ns.GetEntryDisplay(entry)
	Voice.Speak(string.format("%s in %d", name, math.floor(remaining + 0.5)))
end

function Voice.OnFire(entry)
	if not ns.db.voice.sayName then return end
	local _, name = ns.GetEntryDisplay(entry)
	Voice.Speak(name)
end

--- Settings test: a full countdown followed by a spoken name.
function Voice.Test()
	local from = ns.db.voice.from
	for i = from, 1, -1 do
		C_Timer.After(from - i, function()
			if ns.db.voice.mode ~= "off" then Voice.SayNumber(i) end
		end)
	end
	C_Timer.After(from, function()
		if ns.db.voice.sayName then Voice.Speak(C_Spell.GetSpellName(190319) or "Combustion") end
	end)
end
