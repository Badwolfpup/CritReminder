-- Settings: appearance and sound options, shown as a tab in the editor.
local _, ns = ...

StaticPopupDialogs["CRITREMINDER_RELOAD_SKIN"] = {
	text = "The new skin shows after the interface is reloaded. Reload now?",
	button1 = "Reload",
	button2 = "Later",
	OnAccept = function() ReloadUI() end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

local Settings = {}
ns.Settings = Settings

local controls = {}

local function Changed()
	ns.Display:ApplyStyle()
end

function Settings:Refresh()
	for _, c in ipairs(controls) do
		if c.Refresh then c:Refresh() end
	end
	if controls.nowText then
		controls.nowText:SetValue(ns.db.display.nowText)
	end
end

local function Stepper(parent, label, key, minValue, maxValue, step, format)
	local s = ns.W.Stepper(parent, label, minValue, maxValue, step,
		function() return ns.db.display[key] end,
		function(v) ns.db.display[key] = v Changed() end,
		format)
	table.insert(controls, s)
	return s
end

function Settings:Build(parent)
	local W = ns.W
	local d = ns.db.display
	local panel = CreateFrame("Frame", nil, parent)

	-- Left column: sizes and timing
	local col1 = W.Label(panel, "Size & timing", "GameFontNormalLarge")
	col1:SetPoint("TOPLEFT", 10, -6)

	local rows = {
		Stepper(panel, "Countdown, default (s)", "warnTime", 1, 60, 1),
		Stepper(panel, "Text size", "fontSize", 8, 40, 1),
		Stepper(panel, "Countdown size", "countdownSize", 8, 48, 1),
		Stepper(panel, "Line spacing", "spacing", 0, 30, 1),
		Stepper(panel, "Scale", "scale", 0.5, 2, 0.05, function(v) return string.format("%.2f", v) end),
		Stepper(panel, "Show \"NOW\" for (s)", "nowDuration", 0.5, 5, 0.5, function(v) return string.format("%.1f", v) end),
	}
	local prev = col1
	for i, row in ipairs(rows) do
		row:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -10 or -4)
		prev = row
	end

	local nowLabel = W.Label(panel, "Text at zero:")
	nowLabel:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -12)
	controls.nowText = W.EditBox(panel, 80, function(text)
		d.nowText = text
		Changed()
	end)
	controls.nowText:SetPoint("LEFT", nowLabel, "RIGHT", 12, 0)

	local grow = W.Checkbox(panel, "New lines grow upward", function() return d.growUp end,
		function(v) d.growUp = v Changed() end)
	grow:SetPoint("TOPLEFT", nowLabel, "BOTTOMLEFT", -4, -12)
	table.insert(controls, grow)

	local flash = W.Checkbox(panel, "Flash at zero", function() return d.flashOnNow end,
		function(v) d.flashOnNow = v end)
	flash:SetPoint("TOPLEFT", grow, "BOTTOMLEFT", 0, -4)
	table.insert(controls, flash)

	local showIcon = W.Checkbox(panel, "Icon before the text", function() return d.showIcon end,
		function(v) d.showIcon = v Changed() end)
	showIcon:SetPoint("LEFT", flash, "LEFT", 170, 0)
	table.insert(controls, showIcon)

	-- Voice countdown
	local v = ns.db.voice
	local voiceHeader = W.Label(panel, "Voice countdown", "GameFontNormalLarge")
	voiceHeader:SetPoint("TOPLEFT", flash, "BOTTOMLEFT", 4, -18)

	local MODES = {
		{ key = "bigwigs", name = "BigWigs voice" },
		{ key = "tts", name = "WoW text-to-speech" },
		{ key = "off", name = "Off" },
	}
	local modeLabel = W.Label(panel, "Source:")
	modeLabel:SetPoint("TOPLEFT", voiceHeader, "BOTTOMLEFT", 0, -14)
	local mode = W.MenuButton(panel, 190, function()
		for _, m in ipairs(MODES) do
			if m.key == v.mode then
				if m.key == "bigwigs" and not ns.Voice.HasBigWigs() then
					return m.name .. " (saknas)"
				end
				return m.name
			end
		end
		return v.mode
	end, function(_, root)
		for _, m in ipairs(MODES) do
			local label = m.name
			if m.key == "bigwigs" and not ns.Voice.HasBigWigs() then
				label = label .. " (BigWigs missing, using TTS)"
			end
			root:CreateRadio(label, function(key) return v.mode == key end, function(key)
				v.mode = key
				Settings:Refresh()
			end, m.key)
		end
	end)
	mode:SetPoint("LEFT", modeLabel, "LEFT", 90, 0)
	table.insert(controls, mode)

	local voiceLabel = W.Label(panel, "Voice:")
	voiceLabel:SetPoint("TOPLEFT", modeLabel, "BOTTOMLEFT", 0, -16)
	local voiceButton = W.MenuButton(panel, 190, function()
		if v.mode == "bigwigs" and ns.Voice.HasBigWigs() then
			return ns.Voice.GetBigWigsVoiceName(v.bigwigsVoice)
		end
		return ns.Voice.GetTtsVoiceName()
	end, function(_, root)
		if v.mode == "bigwigs" and ns.Voice.HasBigWigs() then
			for _, bw in ipairs(ns.Voice.GetBigWigsVoices()) do
				root:CreateRadio(bw.name, function(id) return v.bigwigsVoice == id end, function(id)
					v.bigwigsVoice = id
					Settings:Refresh()
				end, bw.id)
			end
		else
			for _, tts in ipairs(ns.Voice.GetTtsVoices()) do
				root:CreateRadio(tts.name, function(id) return v.ttsVoice == id end, function(id)
					v.ttsVoice = id
					Settings:Refresh()
				end, tts.voiceID)
			end
		end
	end)
	voiceButton:SetPoint("LEFT", voiceLabel, "LEFT", 90, 0)
	table.insert(controls, voiceButton)

	local from = W.Stepper(panel, "Count from (s)", 1, 10, 1,
		function() return v.from end, function(n) v.from = n end)
	from:SetPoint("TOPLEFT", voiceLabel, "BOTTOMLEFT", 0, -10)
	table.insert(controls, from)

	local rate = W.Stepper(panel, "Speech rate (TTS)", -10, 10, 1,
		function() return v.ttsRate end, function(n) v.ttsRate = n end)
	rate:SetPoint("TOPLEFT", from, "BOTTOMLEFT", 0, -4)
	table.insert(controls, rate)

	-- 100 is the loudest text-to-speech goes; this can only turn the voice down.
	local volume = W.Stepper(panel, "Speech volume (TTS)", 0, 100, 5,
		function() return v.ttsVolume end, function(n) v.ttsVolume = n end)
	volume:SetPoint("TOPLEFT", rate, "BOTTOMLEFT", 0, -4)
	table.insert(controls, volume)

	-- Text-to-speech takes a moment to start: send it this much early so it is heard on time.
	local lead = W.Stepper(panel, "Speech lead (TTS)", 0, 1, 0.1,
		function() return v.ttsLead end, function(n) v.ttsLead = n end,
		function(n) return string.format("%.1f s", n) end)
	lead:SetPoint("TOPLEFT", volume, "BOTTOMLEFT", 0, -4)
	table.insert(controls, lead)

	local sayName = W.Checkbox(panel, "Read the name aloud at zero (TTS)", function() return v.sayName end,
		function(value) v.sayName = value end)
	sayName:SetPoint("TOPLEFT", lead, "BOTTOMLEFT", -4, -6)
	table.insert(controls, sayName)

	local testVoice = W.Button(panel, "Test voice", 100, 22, function()
		ns.Voice.Test()
	end)
	testVoice:SetPoint("LEFT", sayName.label, "RIGHT", 14, 0)

	local ttsNote = W.Label(panel, "Text-to-speech can be quiet next to the game and other addons: 100 is as loud as it goes. A BigWigs voice is louder.", "GameFontDisableSmall")
	ttsNote:SetPoint("TOPLEFT", sayName, "BOTTOMLEFT", 0, -8)
	ttsNote:SetWidth(330)

	-- Right column: font, colors, sounds, position
	local col2 = W.Label(panel, "Font & color", "GameFontNormalLarge")
	col2:SetPoint("TOPLEFT", 420, -6)

	local fontLabel = W.Label(panel, "Font:")
	fontLabel:SetPoint("TOPLEFT", col2, "BOTTOMLEFT", 0, -14)
	local font = W.MenuButton(panel, 190, function()
		for _, f in ipairs(ns.FONTS) do
			if f.path == d.font then return f.name end
		end
		return d.font
	end, function(_, root)
		for _, f in ipairs(ns.FONTS) do
			root:CreateRadio(f.name, function(path) return d.font == path end, function(path)
				d.font = path
				Changed()
				Settings:Refresh()
			end, f.path)
		end
	end)
	font:SetPoint("LEFT", fontLabel, "LEFT", 90, 0)
	table.insert(controls, font)

	local outlineLabel = W.Label(panel, "Outline:")
	outlineLabel:SetPoint("TOPLEFT", fontLabel, "BOTTOMLEFT", 0, -16)
	local outline = W.MenuButton(panel, 190, function()
		for _, o in ipairs(ns.OUTLINES) do
			if o.value == d.fontOutline then return o.name end
		end
		return d.fontOutline
	end, function(_, root)
		for _, o in ipairs(ns.OUTLINES) do
			root:CreateRadio(o.name, function(value) return d.fontOutline == value end, function(value)
				d.fontOutline = value
				Changed()
				Settings:Refresh()
			end, o.value)
		end
	end)
	outline:SetPoint("LEFT", outlineLabel, "LEFT", 90, 0)
	table.insert(controls, outline)

	local textColor = W.ColorSwatch(panel, "Text color (spells & potions)", function() return d.fontColor end, Changed)
	textColor:SetPoint("TOPLEFT", outlineLabel, "BOTTOMLEFT", 0, -16)
	table.insert(controls, textColor)

	local countColor = W.ColorSwatch(panel, "Countdown color", function() return d.countdownColor end, Changed)
	countColor:SetPoint("TOPLEFT", textColor, "BOTTOMLEFT", 0, -10)
	table.insert(controls, countColor)

	local queueHeader = W.Label(panel, "Queue (upcoming)", "GameFontNormalLarge")
	queueHeader:SetPoint("TOPLEFT", countColor, "BOTTOMLEFT", 0, -22)
	local queueCount = Stepper(panel, "Queue length (0 = off)", "queueCount", 0, 3, 1)
	queueCount:SetPoint("TOPLEFT", queueHeader, "BOTTOMLEFT", 0, -10)
	local queueSize = Stepper(panel, "Queue icon size", "queueIconSize", 16, 64, 2)
	queueSize:SetPoint("TOPLEFT", queueCount, "BOTTOMLEFT", 0, -4)

	local soundHeader = W.Label(panel, "Sound", "GameFontNormalLarge")
	soundHeader:SetPoint("TOPLEFT", queueSize, "BOTTOMLEFT", 0, -18)

	local function SoundMenu(labelText, key)
		local label = W.Label(panel, labelText)
		local button = W.MenuButton(panel, 190, function()
			return ns.GetSoundName(ns.db.sound[key])
		end, function(_, root)
			for _, sound in ipairs(ns.GetSounds()) do
				root:CreateRadio(sound.name, function(k) return ns.db.sound[key] == k end, function(k)
					ns.db.sound[key] = k
					ns.PlaySoundKey(k)
					Settings:Refresh()
				end, sound.key)
			end
		end)
		button:SetPoint("LEFT", label, "LEFT", 130, 0)
		table.insert(controls, button)
		return label
	end
	local zero = SoundMenu("At zero:", "atZero")
	zero:SetPoint("TOPLEFT", soundHeader, "BOTTOMLEFT", 0, -14)
	local warn = SoundMenu("When the text shows:", "atWarn")
	warn:SetPoint("TOPLEFT", zero, "BOTTOMLEFT", 0, -16)

	local posHeader = W.Label(panel, "Position", "GameFontNormalLarge")
	posHeader:SetPoint("TOPLEFT", warn, "BOTTOMLEFT", 0, -22)

	local lock = W.Button(panel, "", 150, 22, function(self)
		ns.Display:SetLocked(not ns.db.display.locked)
	end)
	lock:SetPoint("TOPLEFT", posHeader, "BOTTOMLEFT", 0, -10)
	function lock:Refresh()
		self:SetText(ns.db.display.locked and "Unlock & move" or "Lock position")
	end
	table.insert(controls, lock)
	ns:Listen("DISPLAY_LOCK_CHANGED", function() lock:Refresh() end)

	local test = W.Button(panel, "Show test", 100, 22, function()
		ns.Display:ShowPreview()
	end)
	test:SetPoint("LEFT", lock, "RIGHT", 6, 0)

	local reset = W.Button(panel, "Reset position", 140, 22, function()
		ns.Display:ResetPosition()
	end)
	reset:SetPoint("TOPLEFT", lock, "BOTTOMLEFT", 0, -6)

	local minimap = W.Checkbox(panel, "Minimap button", function() return ns.Minimap.IsShown() end,
		function(shown) ns.Minimap.SetShown(shown) end)
	minimap:SetPoint("LEFT", reset, "RIGHT", 14, 0)
	table.insert(controls, minimap)

	-- Colours of the windows. Frames keep the colours they were built with, so a change
	-- shows after a reload.
	local skinLabel = W.Label(panel, "Skin:")
	skinLabel:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 2, -14)
	local skin
	skin = W.MenuButton(panel, 190, function() return W.SkinName(ns.db.skin) end, function(_, root)
		for _, s in ipairs(W.SKINS) do
			root:CreateRadio(s.name, function(key) return ns.db.skin == key end, function(key)
				if ns.db.skin == key then return end
				ns.db.skin = key
				skin:Refresh()
				StaticPopup_Show("CRITREMINDER_RELOAD_SKIN")
			end, s.key)
		end
	end)
	skin:SetPoint("LEFT", skinLabel, "RIGHT", 10, 0)
	controls.skin = skin

	self:Refresh()
	return panel
end
