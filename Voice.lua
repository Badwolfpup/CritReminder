-- Voice: spoken countdown ("5, 4, 3, 2, 1") before each reminder, an optional early
-- heads-up ("Combustion in 10"), and the reminder's name. In which order is a setting
-- (db.voice.order): "before" says the name first, so you know what is coming, then the
-- numbers, and a short "Cast" / "Use" at zero; "after" counts first and says
-- "Cast Combustion" at zero.
--
-- Sources, chosen apart for the numbers (db.voice.mode) and for names (db.voice.names):
--   recorded - the addon's own voice clips (Media/voice, tools/gen_voice_pack.py). Every
--              word is a file of its own; a phrase is its words played one after another.
--   bigwigs  - numbers only: BigWigs' countdown voices through its public API
--              (BigWigsAPI). Nothing is copied; the sounds play from BigWigs' install.
--   tts      - WoW's built-in text-to-speech (C_VoiceChat.SpeakText, Windows voices).
--              Also says what has no recording: own texts, player names, other spells.
--   off
-- An entry of an own timeline can have a voice (entry.voice: a recorded voice or "tts")
-- and a phrase (entry.phrase) of its own.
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

function Voice.Speak(text)
	local id = TtsVoiceID()
	if not id or not text or text == "" then return end
	local v = ns.db.voice
	C_VoiceChat.SpeakText(id, text, v.ttsRate, v.ttsVolume, true)
end

--------------------------------------------------------------------------------
-- Recorded voices
--

local FOLDER = "Interface\\AddOns\\CritReminder\\Media\\voice\\"
local WORD_GAP = 0.04 -- seconds between two words of a phrase
local HEALTHSTONES = { [5512] = true, [224464] = true }

--- What is said before a name. "auto": "Cast" for spells, "Use" for items.
Voice.PHRASES = {
	{ key = "auto", name = "Automatic: Cast for spells, Use for items" },
	{ key = "cast", name = "Cast ..." },
	{ key = "use", name = "Use ..." },
	{ key = "name", name = "Only the name" },
}
local PREFIX_TEXT = { cast = "Cast", use = "Use" }

--- When the name is said: before the countdown or at its end.
Voice.ORDERS = {
	{ key = "before", name = "Name, then the countdown, then Cast / Use" },
	{ key = "after", name = "Countdown, then Cast + the name" },
}
local NAME_GAP = 0.3 -- seconds between the end of the name and the first number
local NAMED_FOR = 30 -- seconds a name said ahead counts for the reminder that follows
-- [entry] = GetTime() when its name was said ahead of its countdown
local named = setmetatable({}, { __mode = "k" })
local quietUntil = 0 -- numbers wait while a name is being said

function Voice.GetRecordedVoices()
	return ns.VoiceData and ns.VoiceData.voices or {}
end

function Voice.GetLevels()
	return ns.VoiceData and ns.VoiceData.levels or {}
end

function Voice.IsRecordedVoice(id)
	for _, voice in ipairs(Voice.GetRecordedVoices()) do
		if voice.id == id then return true end
	end
	return false
end

function Voice.GetRecordedVoiceName(id)
	for _, voice in ipairs(Voice.GetRecordedVoices()) do
		if voice.id == id then return voice.name end
	end
	return "?"
end

--- The recorded voice for `entry` (its own, else the default), or nil when there are none.
function Voice.RecordedVoice(entry)
	if entry and entry.voice and Voice.IsRecordedVoice(entry.voice) then return entry.voice end
	local chosen = ns.db.voice.recVoice
	if Voice.IsRecordedVoice(chosen) then return chosen end
	local first = Voice.GetRecordedVoices()[1]
	return first and first.id
end

local function Level()
	local chosen = ns.db.voice.recLevel
	for _, level in ipairs(Voice.GetLevels()) do
		if level.key == chosen then return chosen end
	end
	return "loud"
end

local function PlayWord(voice, word)
	return PlaySoundFile(FOLDER .. voice .. "\\" .. Level() .. "\\" .. word .. ".ogg", "Master") and true or false
end

--- Play words one after another. False when the first one cannot be played (no such
--- file), so the caller can fall back to text-to-speech.
function Voice.PlayWords(voice, words)
	if not voice or not words[1] or not PlayWord(voice, words[1]) then return false end
	local lengths = ns.VoiceData.length[voice] or {}
	local at = 0
	for i = 2, #words do
		at = at + (lengths[words[i - 1]] or 0.6) + WORD_GAP
		local word = words[i]
		C_Timer.After(at, function() PlayWord(voice, word) end)
	end
	return true
end

--- The recorded word for what an entry is, or nil when there is none (own texts, own
--- display texts, spells without a recording).
function Voice.WordFor(entry)
	local data = ns.VoiceData
	if not data then return nil end
	if entry.word then return entry.word end -- raid note events in the player's view
	if entry.kind == "spell" then
		if ns.IsDefensive(entry) then
			local pick = ns.picked[entry]
			if pick == false then return entry.noneWord or "nodef" end
			local id = pick or entry.spellID
			local itemID = ns.DefItem(id)
			if itemID then return HEALTHSTONES[itemID] and "healthstone" or "potion" end
			return id and data.spells[id] or (not id and "ev_defensive") or nil
		end
		-- An own display text replaces the name. The label of a raid note's cooldown is
		-- "Spell on Name": the recorded voice says the spell.
		if entry.label and entry.label ~= "" and not entry.fromNote then return nil end
		return data.spells[entry.spellID]
	elseif entry.kind == "item" and entry.itemID then
		if entry.label and entry.label ~= "" then return nil end
		local slot = ns.ItemSlot(entry.itemID)
		if slot then return "trinket" .. (slot - 12) end
		if HEALTHSTONES[entry.itemID] then return "healthstone" end
		if select(4, C_Item.GetItemInfoInstant(entry.itemID)) == "INVTYPE_TRINKET" then return "trinket" end
		return "potion"
	end
	return nil
end

--- "cast", "use" or nil: the word before the name of `entry` at its time.
function Voice.PrefixFor(entry)
	if entry.kind ~= "spell" and entry.kind ~= "item" then return nil end
	if ns.IsDefensive(entry) and (ns.picked[entry] == false or not (ns.picked[entry] or entry.spellID)) then
		return nil -- "No defensive ready" / "Defensive"
	end
	local phrase = entry.phrase or ns.db.voice.phrase or "auto"
	if phrase == "name" then return nil end
	if phrase == "auto" then
		local isItem = entry.kind == "item" or (ns.IsDefensive(entry) and ns.DefItem(ns.picked[entry] or entry.spellID) ~= nil)
		return isItem and "use" or "cast"
	end
	return PREFIX_TEXT[phrase] and phrase or nil
end

--- "cast", "use" or nil: the short word at zero when the name was said before the
--- countdown. "Only the name" as the phrase leaves it out.
function Voice.ActionFor(entry)
	if (entry.phrase or ns.db.voice.phrase or "auto") == "name" then return nil end
	return Voice.PrefixFor(entry)
end

--- Where the name of `entry` comes from: "recorded", "tts" or "off".
function Voice.NameSource(entry)
	if entry and entry.voice == "tts" then return "tts" end
	if entry and entry.voice and Voice.IsRecordedVoice(entry.voice) then return "recorded" end
	local names = ns.db.voice.names
	if names == "recorded" and #Voice.GetRecordedVoices() == 0 then return "tts" end
	return names or "recorded"
end

--- Seconds to send speech ahead of time. Text-to-speech takes a moment to start, so it
--- is sent early to be heard on time; a recording starts at once.
function Voice.Lead(entry)
	if Voice.NameSource(entry) ~= "tts" then return 0 end
	return ns.Clamp(ns.db.voice.ttsLead or 0, 0, 1)
end

--- How a name is going to be said: the words of a recording or the text for
--- text-to-speech, and how long it takes. nil when names are off.
local function NamePlan(entry, prefix)
	local source = Voice.NameSource(entry)
	if source == "off" then return nil end
	if source == "recorded" then
		local word = Voice.WordFor(entry)
		local voice = Voice.RecordedVoice(entry)
		if word and voice then
			local words = prefix and { prefix, word } or { word }
			local lengths = ns.VoiceData.length[voice] or {}
			local length = 0
			for _, w in ipairs(words) do length = length + (lengths[w] or 0.6) + WORD_GAP end
			return { voice = voice, words = words, length = length, entry = entry, prefix = prefix }
		end
	end
	local _, name = ns.GetEntryDisplay(entry)
	local text = prefix and (PREFIX_TEXT[prefix] .. " " .. name) or name
	-- Text-to-speech: a guess, it does not say how long it takes.
	return { text = text, length = 0.5 + 0.06 * #text, entry = entry, prefix = prefix }
end

local function PlayPlan(plan)
	if plan.words and Voice.PlayWords(plan.voice, plan.words) then return end
	local text = plan.text
	if not text then
		local _, name = ns.GetEntryDisplay(plan.entry)
		text = plan.prefix and (PREFIX_TEXT[plan.prefix] .. " " .. name) or name
	end
	Voice.Speak(text)
end

--- The word before a name that is said ahead of the countdown: only when "Cast ..." or
--- "Use ..." was chosen outright; "Automatic" keeps it for zero.
local function AheadPrefix(entry)
	local phrase = entry.phrase or ns.db.voice.phrase or "auto"
	if phrase ~= "cast" and phrase ~= "use" then return nil end
	return Voice.PrefixFor(entry)
end

local function NameFirst()
	return (ns.db.voice.order or "before") == "before"
end

--- Say one countdown number with the configured source. `entry`: whose countdown it is.
function Voice.SayNumber(n, entry)
	local v = ns.db.voice
	if v.mode == "off" then return end
	if v.mode == "bigwigs" and Voice.HasBigWigs() then
		local sound = BigWigsAPI:GetCountdownSound(v.bigwigsVoice or DEFAULT_BIGWIGS_VOICE, n)
		if sound then
			PlaySoundFile(sound, "Master")
		end
		return
	end
	-- BigWigs chosen but not installed: the recorded voice stands in.
	if v.mode ~= "tts" and not (entry and entry.voice == "tts") and ns.VoiceData and n <= ns.VoiceData.countTo then
		local voice = Voice.RecordedVoice(entry)
		if voice and PlayWord(voice, "n" .. n) then return end
	end
	Voice.Speak(tostring(n))
end

--------------------------------------------------------------------------------
-- Engine hooks
--

--- Called by the engine every tick with the soonest entry in its countdown.
--- Only that one is counted, so overlapping countdowns don't talk over each other.
--- `spoken` is per-run state: { [entry] = lastNumber }. `upcoming.from` caps the
--- first number (an entry with a 3 s countdown counts from 3).
--- With the name first (db.voice.order), the name is said so that it ends just as the
--- numbers begin; numbers that would fall inside it are left out.
function Voice.Tick(spoken, upcoming)
	local v = ns.db.voice
	if not upcoming then return end
	local entry = upcoming.entry
	local from = v.mode == "off" and 0 or (upcoming.from or v.from)
	local now = GetTime()
	if NameFirst() and not (named[entry] and now - named[entry] < NAMED_FOR) then
		local who = ns.Tracker.SpokenFor(entry)
		local plan = NamePlan(who, AheadPrefix(who))
		if plan and upcoming.remaining <= from + plan.length + NAME_GAP + Voice.Lead(who) then
			named[entry] = now
			PlayPlan(plan)
			quietUntil = now + plan.length
		end
	end
	if v.mode == "off" then return end
	local n = Voice.NextNumber(spoken[entry], upcoming.remaining, upcoming.from or v.from)
	if n then
		spoken[entry] = n
		if now >= quietUntil - 0.2 then Voice.SayNumber(n, entry) end
	end
end

--- Early heads-up: "Combustion in 10".
function Voice.OnEarly(entry, remaining)
	entry = ns.Tracker.SpokenFor(entry)
	local source = Voice.NameSource(entry)
	if source == "off" then return end
	local seconds = math.floor(remaining + 0.5)
	if source == "recorded" then
		local word = Voice.WordFor(entry)
		if word then
			local words = { word }
			if seconds >= 1 and seconds <= ns.VoiceData.inTo then words[2] = "in" .. seconds end
			if Voice.PlayWords(Voice.RecordedVoice(entry), words) then return end
		end
	end
	local _, name = ns.GetEntryDisplay(entry)
	Voice.Speak(string.format("%s in %d", name, seconds))
end

--- At the entry's time: its name, after "Cast" or "Use" when the phrase says so. When the
--- name was already said ahead of the countdown, only the short "Cast" / "Use".
function Voice.OnFire(entry)
	local ahead = named[entry]
	ahead = ahead ~= nil and GetTime() - ahead < NAMED_FOR
	-- Speech can be sent a moment before zero: the name is not said again in that moment.
	named[entry] = ahead and (GetTime() - NAMED_FOR + 3) or nil
	entry = ns.Tracker.SpokenFor(entry)
	local source = Voice.NameSource(entry)
	if source == "off" then return end
	if ahead then
		local action = Voice.ActionFor(entry)
		if not action then return end
		if source == "recorded" and Voice.PlayWords(Voice.RecordedVoice(entry), { action }) then return end
		Voice.Speak(PREFIX_TEXT[action])
		return
	end
	local prefix = Voice.PrefixFor(entry)
	if source == "recorded" then
		local word = Voice.WordFor(entry)
		if word then
			local words = prefix and { prefix, word } or { word }
			if Voice.PlayWords(Voice.RecordedVoice(entry), words) then return end
		end
	end
	local _, name = ns.GetEntryDisplay(entry)
	Voice.Speak(prefix and (PREFIX_TEXT[prefix] .. " " .. name) or name)
end

--- Settings test: a whole reminder as it sounds with the chosen order.
function Voice.Test()
	local entry = { kind = "spell", spellID = 365350 } -- Arcane Surge
	local from = ns.db.voice.mode == "off" and 0 or ns.db.voice.from
	local start = 0
	if NameFirst() then
		local plan = NamePlan(entry, AheadPrefix(entry))
		if plan then
			named[entry] = GetTime()
			PlayPlan(plan)
			start = plan.length + NAME_GAP
		end
	end
	for i = from, 1, -1 do
		C_Timer.After(start + from - i, function() Voice.SayNumber(i) end)
	end
	C_Timer.After(start + from, function() Voice.OnFire(entry) end)
end
