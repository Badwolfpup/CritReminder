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
local PREFIX_TEXT = { cast = "Cast", use = "Use", zero = "Zero" }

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
	local own = entry and ns.Look(entry).voice
	if own and Voice.IsRecordedVoice(own) then return own end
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

--- The word of a part of the entry's look ("prefix": before the name, "suffix": at its
--- time) when it is read out: "cast", "use", "zero" or nil. An entry's own phrase
--- (`entry.phrase`: "cast" / "use" / "name") comes before the look's word.
local function PartWord(entry, part)
	if entry.kind ~= "spell" and entry.kind ~= "item" then return nil end
	if ns.IsDefensive(entry) and (ns.picked[entry] == false or not (ns.picked[entry] or entry.spellID)) then
		return nil -- "No defensive ready" / "Defensive"
	end
	if entry.phrase == "name" then return nil end
	if not ns.Look(entry)[part].say then return nil end
	local word = ns.LookWord(entry, part)
	if word and (entry.phrase == "cast" or entry.phrase == "use") then word = entry.phrase end
	return word
end

--- "cast", "use" or nil: the word before the name when the whole phrase is said at the
--- entry's time (no countdown): the look's word before the name, else its word at the end.
function Voice.PrefixFor(entry)
	local word = PartWord(entry, "prefix") or PartWord(entry, "suffix")
	return word ~= "zero" and word or nil
end

--- The short word at zero when the name was said before the countdown, or nil.
function Voice.ActionFor(entry)
	return PartWord(entry, "suffix")
end

--- Where the name of `entry` comes from: "recorded", "tts" or "off".
function Voice.NameSource(entry)
	if entry and entry.voice == "tts" then return "tts" end
	if entry and entry.voice and Voice.IsRecordedVoice(entry.voice) then return "recorded" end
	-- The look: read out, or a sound effect or nothing instead.
	local look = entry and ns.Look(entry)
	if look and look.sound ~= "voice" then return "off" end
	if look and look.voice == "tts" then return "tts" end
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

--- The word before a name that is said ahead of the countdown.
local function AheadPrefix(entry)
	local word = PartWord(entry, "prefix")
	return word ~= "zero" and word or nil
end

--- Say one countdown number with the configured source. `entry`: whose countdown it is.
--- `first`: the number that follows the name is said as "in 5" ("Arcane Surge, in 5, 4...";
--- the user, 2026-12-15).
function Voice.SayNumber(n, entry, first)
	local v = ns.db.voice
	if v.mode == "off" then return end
	if first and not (v.mode == "bigwigs" and Voice.HasBigWigs()) then
		if v.mode ~= "tts" and not (entry and entry.voice == "tts") and ns.VoiceData and n <= ns.VoiceData.inTo then
			local voice = Voice.RecordedVoice(entry)
			if voice and PlayWord(voice, "in" .. n) then return end
		end
		Voice.Speak("in " .. n)
		return
	end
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
	local look = ns.Look(entry)
	if look.name.say and not (named[entry] and now - named[entry] < NAMED_FOR) then
		local who = entry
		local plan = NamePlan(who, AheadPrefix(who))
		if plan and upcoming.remaining <= from + plan.length + NAME_GAP + Voice.Lead(who) then
			named[entry] = now
			PlayPlan(plan)
			quietUntil = now + plan.length
		end
	end
	if v.mode == "off" or not look.count.say or Voice.NameSource(entry) == "off" then return end
	local n = Voice.NextNumber(spoken[entry], upcoming.remaining, upcoming.from or v.from)
	if n then
		local first = spoken[entry] == nil and named[entry] ~= nil and now - named[entry] < NAMED_FOR
		spoken[entry] = n
		if now >= quietUntil - 0.2 then Voice.SayNumber(n, entry, first) end
	end
end

--- Was the name of `entry` just said ahead of its countdown? The text is shown from then.
function Voice.Named(entry)
	local at = named[entry]
	return at ~= nil and GetTime() - at < NAMED_FOR
end

--- Early heads-up: "Combustion in 10".
function Voice.OnEarly(entry, remaining)
	local source = Voice.NameSource(entry)
	if source == "off" or not ns.Look(entry).name.say then return end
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
	local source = Voice.NameSource(entry)
	if source == "off" then return end
	if ahead then
		local action = Voice.ActionFor(entry)
		if not action then return end
		if source == "recorded" and Voice.PlayWords(Voice.RecordedVoice(entry), { action }) then return end
		Voice.Speak(PREFIX_TEXT[action])
		return
	end
	if not ns.Look(entry).name.say then
		-- The name is text only: just the word at its time, if any.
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

--------------------------------------------------------------------------------
-- Who is read out when two come close (the user's rule, 2026-12-15: two things were read
-- out on top of each other, a defensive's countdown and then at once an offensive
-- cooldown). Two readings never overlap, and there is at least GRACE seconds between
-- them. Of two that would, the one of higher rank is read and the other is text only:
--   1 raid cooldowns and externals of a raid note (somebody dies without them)
--   2 Big defensive
--   3 offensive and healing cooldowns, and everything else
--   4 Defensive, and an external that somebody else casts on the player
-- Within a rank the one planned at a fixed time comes before a tracked spell, tracked
-- spells in the player's order, and else the earlier one. It is decided when a reading is
-- about to begin, by looking ahead at what is known to come; a reading that has begun is
-- never cut off, so one that could not be foreseen is text only whatever its rank.

local Speech = {}
ns.Speech = Speech
local GRACE = 1
local offers = {} -- [entry] = { at = GetTime() of its time, order, seen }
local decided = {} -- [entry] = { speak, at }

function Speech.Rank(entry)
	if entry.rank then return entry.rank end
	if ns.IsDefensive(entry) then return 4 end
	return 3
end

--- From when to when the entry is read out, given its time: the name ahead of the
--- countdown, the numbers, and the word at its time.
function Speech.Span(entry, at)
	local lead = 0
	if entry.auto and not ns.Tracker.Length(entry.spellID) then
		return at, at + 1.5 -- told the moment it is ready
	end
	local look = ns.Look(entry)
	local count = math.min(ns.db.voice.from or 5, ns.WarnSeconds(entry))
	lead = count
	if look.name.say then
		local plan = NamePlan(entry, AheadPrefix(entry))
		lead = lead + (plan and plan.length or 1) + NAME_GAP
	end
	return at - lead, at + 0.8
end

function Speech.Voiced(entry)
	return Voice.NameSource(entry) ~= "off"
end

--- What is known to come: called every tick for an entry that has not had its time yet.
--- `order`: 0 for one at a fixed time, the place in the list for a tracked spell.
function Speech.Offer(entry, at, order)
	local offer = offers[entry]
	if not offer then
		offer = {}
		offers[entry] = offer
	end
	offer.at, offer.order, offer.seen = at, order or 0, GetTime()
end

--- May the entry, whose time is `at`, be read out? True until its reading is about to
--- begin; decided then, once.
function Speech.MaySpeak(entry, at)
	local now = GetTime()
	local known = decided[entry]
	if known and math.abs(known.at - at) < 3 then return known.speak end
	local from, to = Speech.Span(entry, at)
	if now < from - 0.15 then return true end
	local speak = true
	local rank = Speech.Rank(entry)
	local order = offers[entry] and offers[entry].order or 0
	for other, offer in pairs(offers) do
		if other ~= entry and now - offer.seen < 1.5 and Speech.Voiced(other) then
			local otherFrom, otherTo = Speech.Span(other, offer.at)
			if otherFrom < to + GRACE and from < otherTo + GRACE then
				local theirs = decided[other]
				if theirs and math.abs(theirs.at - offer.at) < 3 then
					-- Already being read (or already silenced, which cannot be in the way).
					if theirs.speak then speak = false end
				else
					local otherRank = Speech.Rank(other)
					if otherRank < rank or (otherRank == rank and (offer.order < order
						or (offer.order == order and offer.at < at))) then
						speak = false
					end
				end
			end
		end
	end
	decided[entry] = { speak = speak, at = at }
	return speak
end

--- The entry is not read out this time, by a rule of its own (a tracked spell with a spell
--- above it): it is then in nobody's way.
function Speech.Mute(entry, at)
	decided[entry] = { speak = false, at = at }
end

function Speech.Forget(entry)
	offers[entry], decided[entry] = nil, nil
end

function Speech.Reset()
	offers, decided = {}, {}
end

--- Settings test: a whole reminder as it sounds (`entry`; without one, an example).
function Voice.Test(entry)
	entry = entry or { kind = "spell", spellID = 365350 } -- Arcane Surge
	local from = ns.db.voice.mode == "off" and 0 or ns.db.voice.from
	local start = 0
	if ns.Look(entry).name.say then
		local plan = NamePlan(entry, AheadPrefix(entry))
		if plan then
			named[entry] = GetTime()
			PlayPlan(plan)
			start = plan.length + NAME_GAP
		end
	end
	from = math.min(from, ns.WarnSeconds(entry))
	if not ns.Look(entry).count.say then from = 0 end
	for i = from, 1, -1 do
		C_Timer.After(start + from - i, function() Voice.SayNumber(i, entry, i == from and start > 0) end)
	end
	C_Timer.After(start + from, function() Voice.OnFire(entry) end)
end
