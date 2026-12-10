-- Audio: the "Audio" tab of the editor. Which voice counts down and says the names (the
-- addon's recorded voices, BigWigs or text-to-speech), how loud, what is said before a
-- name, and the sound effects. An entry of an own timeline can have a voice and a
-- phrase of its own; those are set in the editor's panel.
local _, ns = ...

local Audio = {}
ns.Audio = Audio

local controls = {}

function Audio:Refresh()
	for _, c in ipairs(controls) do
		if c.Refresh then c:Refresh() end
	end
end

local COUNT_SOURCES = {
	{ key = "recorded", name = "Recorded voice" },
	{ key = "bigwigs", name = "BigWigs voice" },
	{ key = "tts", name = "WoW text-to-speech" },
	{ key = "off", name = "Off" },
}
local NAME_SOURCES = {
	{ key = "recorded", name = "Recorded voice" },
	{ key = "tts", name = "WoW text-to-speech" },
	{ key = "off", name = "Off" },
}

local function NameOf(list, key)
	for _, item in ipairs(list) do
		if item.key == key then return item.name end
	end
	return tostring(key)
end

function Audio:Build(parent)
	local W = ns.W
	local v = ns.db.voice
	local panel = CreateFrame("Frame", nil, parent)
	local LABEL_W = 170

	local function Menu(labelText, above, gap, getText, generator, width)
		local label = W.Label(panel, labelText)
		label:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, gap or -16)
		local button = W.MenuButton(panel, width or 220, getText, generator)
		button:SetPoint("LEFT", label, "LEFT", LABEL_W, 0)
		table.insert(controls, button)
		return label, button
	end
	local function Note(text, above, width)
		local note = W.Label(panel, text, "GameFontDisableSmall")
		note:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -8)
		note:SetWidth(width or 400)
		return note
	end

	----------------------------------------------------------------------------
	-- Left column: who speaks
	--
	local voiceHeader = W.Label(panel, "Voice", "GameFontNormalLarge")
	voiceHeader:SetPoint("TOPLEFT", 10, -6)

	local countLabel = Menu("Countdown (5, 4, 3...):", voiceHeader, -14, function()
		if v.mode == "bigwigs" and not ns.Voice.HasBigWigs() then return "BigWigs voice (not installed)" end
		return NameOf(COUNT_SOURCES, v.mode)
	end, function(_, root)
		for _, source in ipairs(COUNT_SOURCES) do
			local label = source.name
			if source.key == "bigwigs" and not ns.Voice.HasBigWigs() then
				label = label .. " (BigWigs is not installed)"
			end
			root:CreateRadio(label, function(key) return v.mode == key end, function(key)
				v.mode = key
				Audio:Refresh()
			end, source.key)
		end
	end)

	local bigwigsLabel, bigwigs = Menu("BigWigs voice:", countLabel, nil, function()
		return ns.Voice.GetBigWigsVoiceName(v.bigwigsVoice)
	end, function(_, root)
		for _, bw in ipairs(ns.Voice.GetBigWigsVoices()) do
			root:CreateRadio(bw.name, function(id) return v.bigwigsVoice == id end, function(id)
				v.bigwigsVoice = id
				Audio:Refresh()
			end, bw.id)
		end
	end)

	local from = W.Stepper(panel, "Count from (s)", 1, 10, 1,
		function() return v.from end, function(n) v.from = n end)
	from:SetPoint("TOPLEFT", bigwigsLabel, "BOTTOMLEFT", 0, -10)
	table.insert(controls, from)

	local namesLabel = Menu("Names and early warnings:", from, -12, function()
		return NameOf(NAME_SOURCES, v.names)
	end, function(_, root)
		for _, source in ipairs(NAME_SOURCES) do
			root:CreateRadio(source.name, function(key) return v.names == key end, function(key)
				v.names = key
				Audio:Refresh()
			end, source.key)
		end
	end)

	local phraseLabel = Menu("Before the name:", namesLabel, nil, function()
		return NameOf(ns.Voice.PHRASES, v.phrase or "auto")
	end, function(_, root)
		for _, phrase in ipairs(ns.Voice.PHRASES) do
			root:CreateRadio(phrase.name, function(key) return (v.phrase or "auto") == key end, function(key)
				v.phrase = key
				Audio:Refresh()
			end, phrase.key)
		end
	end, 300)

	local orderLabel = Menu("Order:", phraseLabel, nil, function()
		return NameOf(ns.Voice.ORDERS, v.order or "before")
	end, function(_, root)
		for _, order in ipairs(ns.Voice.ORDERS) do
			root:CreateRadio(order.name, function(key) return (v.order or "before") == key end, function(key)
				v.order = key
				Audio:Refresh()
				ns.Voice.Test() -- hear it at once
			end, order.key)
		end
	end, 300)

	-- The recorded voice: which one and how loud. Choosing plays it.
	local recHeader = W.Label(panel, "Recorded voice", "GameFontNormalLarge")
	recHeader:SetPoint("TOPLEFT", orderLabel, "BOTTOMLEFT", 0, -24)
	local function Sample()
		ns.Voice.PlayWords(ns.Voice.RecordedVoice(), { "n3", "n2", "n1" })
	end
	local recLabel = Menu("Voice:", recHeader, -14, function()
		return ns.Voice.GetRecordedVoiceName(ns.Voice.RecordedVoice())
	end, function(_, root)
		for _, voice in ipairs(ns.Voice.GetRecordedVoices()) do
			root:CreateRadio(voice.name .. " (" .. voice.gender .. ")", function(id) return ns.Voice.RecordedVoice() == id end, function(id)
				v.recVoice = id
				Audio:Refresh()
				Sample()
			end, voice.id)
		end
	end)

	local levelLabel = W.Label(panel, "Loudness:")
	levelLabel:SetPoint("TOPLEFT", recLabel, "BOTTOMLEFT", 0, -16)
	local levels = {}
	for i, level in ipairs(ns.Voice.GetLevels()) do
		local button = W.Button(panel, level.name, 70, 22, function()
			v.recLevel = level.key
			Audio:Refresh()
			Sample()
		end)
		button:SetPoint("LEFT", levelLabel, "LEFT", LABEL_W + (i - 1) * 74, 0)
		function button:Refresh() self:SetSelected((v.recLevel or "loud") == level.key) end
		table.insert(controls, button)
		levels[i] = button
	end
	local levelNote = Note("The game cannot turn a sound up, so each voice comes in three loudness levels. They play on the Master channel: \"Max\" is the loudest and the most compressed.", levelLabel)

	local test = W.Button(panel, "Test voice", 110, 22, function() ns.Voice.Test() end, "primary")
	test:SetPoint("TOPLEFT", levelNote, "BOTTOMLEFT", 0, -14)
	local testNote = W.Label(panel, "A countdown, then \"Cast Arcane Surge\", as set above.", "GameFontDisableSmall")
	testNote:SetPoint("LEFT", test, "RIGHT", 10, 0)

	local aiNote = Note("The recorded voices are AI voices (see About). A single event can have another voice or phrase: select it on the Timelines tab and look under \"Voice\" in the panel on the right.", test)
	aiNote:SetPoint("TOPLEFT", test, "BOTTOMLEFT", 0, -14)

	----------------------------------------------------------------------------
	-- Right column: text-to-speech and sound effects
	--
	local ttsHeader = W.Label(panel, "Text-to-speech", "GameFontNormalLarge")
	ttsHeader:SetPoint("TOPLEFT", 480, -6)

	local ttsLabel = Menu("Voice:", ttsHeader, -14, function()
		return ns.Voice.GetTtsVoiceName()
	end, function(_, root)
		for _, tts in ipairs(ns.Voice.GetTtsVoices()) do
			root:CreateRadio(tts.name, function(id) return v.ttsVoice == id end, function(id)
				v.ttsVoice = id
				Audio:Refresh()
			end, tts.voiceID)
		end
	end)

	local rate = W.Stepper(panel, "Speech rate", -10, 10, 1,
		function() return v.ttsRate end, function(n) v.ttsRate = n end)
	rate:SetPoint("TOPLEFT", ttsLabel, "BOTTOMLEFT", 0, -10)
	table.insert(controls, rate)

	-- 100 is the loudest text-to-speech goes; this can only turn the voice down.
	local volume = W.Stepper(panel, "Speech volume", 0, 100, 5,
		function() return v.ttsVolume end, function(n) v.ttsVolume = n end)
	volume:SetPoint("TOPLEFT", rate, "BOTTOMLEFT", 0, -4)
	table.insert(controls, volume)

	-- Text-to-speech takes a moment to start: send it this much early so it is heard on time.
	local lead = W.Stepper(panel, "Speech lead", 0, 1, 0.1,
		function() return v.ttsLead end, function(n) v.ttsLead = n end,
		function(n) return string.format("%.1f s", n) end)
	lead:SetPoint("TOPLEFT", volume, "BOTTOMLEFT", 0, -4)
	table.insert(controls, lead)

	local ttsNote = Note("Text-to-speech can be quiet next to the game and other addons: 100 is as loud as it goes. It is also used for what has no recording: your own texts, player names and spells outside the lists.", lead, 380)

	local soundHeader = W.Label(panel, "Sound effects", "GameFontNormalLarge")
	soundHeader:SetPoint("TOPLEFT", ttsNote, "BOTTOMLEFT", 0, -24)
	local function SoundMenu(labelText, key, above, gap)
		return (Menu(labelText, above, gap, function()
			return ns.GetSoundName(ns.db.sound[key])
		end, function(_, root)
			for _, sound in ipairs(ns.GetSounds()) do
				root:CreateRadio(sound.name, function(k) return ns.db.sound[key] == k end, function(k)
					ns.db.sound[key] = k
					ns.PlaySoundKey(k)
					Audio:Refresh()
				end, sound.key)
			end
		end))
	end
	local zero = SoundMenu("At zero:", "atZero", soundHeader, -14)
	local warn = SoundMenu("When the text shows:", "atWarn", zero)
	local hold = SoundMenu("\"Don't use\" warning:", "atHold", warn)
	Note("The \"Don't use\" and \"Save for\" warnings of tracked spells are never read out: this sound is all you hear. They come 5 seconds before the spell is ready.", hold, 380)

	-- The BigWigs voice is only chosen when BigWigs counts.
	local refresher = {}
	function refresher:Refresh()
		local usesBigWigs = v.mode == "bigwigs" and ns.Voice.HasBigWigs()
		bigwigsLabel:SetAlpha(usesBigWigs and 1 or 0.4)
		bigwigs:SetEnabled(usesBigWigs)
	end
	table.insert(controls, refresher)

	Audio:Refresh()
	return panel
end
