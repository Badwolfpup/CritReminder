-- The Cooldowns tab (the user's design, 2026-12-15; it took the place of Preferences >
-- Auto tracking and Preferences > CD priority): the player's cooldowns for the spec in
-- three lists under each other, each in the player's own order, and how each spell is
-- shown and read out.
--   Offensive CDs  the spells tracked automatically (Tracker.lua). They are also the
--                  player's spells for a raid note's "Use CDs".
--   Big defensive  for a raid note's "Big defensive"
--   Defensive      for "Defensive", and an own Defensive moment without spells
-- A tank has a fourth part, "Externals on you" (the user, 2027-01-01): whether externals
-- that others cast on them in a raid note are announced, and how, the same for all of them.
-- The row "Default" and a click on a spell open its look on the right (ns.Look in
-- Core.lua): read out by a voice, a sound effect instead, or no sound, and the four parts
-- of a reminder (a word before, the name, the countdown, a word at its time). A look
-- holds wherever the spell is shown: tracked, in an own timeline or from a raid note.
local _, ns = ...

local Cooldowns = {}
ns.Cooldowns = Cooldowns

local ICON = 30
local MAX_ICONS = 14
local ICON_Y = 36 -- from the top of a list: the heading, and the numbers over the icons
local LISTS = {
	{ key = "offensive", title = "Offensive CDs", add = "+ Add spell" },
	{ key = "big", title = "Big defensive", add = "+ Add" },
	{ key = "defensive", title = "Defensive", add = "+ Add" },
}
local TITLES = {}
for _, def in ipairs(LISTS) do TITLES[def.key] = def.title end
local SUFFIX_WORDS = {
	{ key = "auto", name = "Cast for spells, Use for items" },
	{ key = "cast", name = "Cast" },
	{ key = "use", name = "Use" },
	{ key = "zero", name = "0 (zero)" },
}
local SOUNDS = {
	{ key = "voice", name = "Voice" },
	{ key = "effect", name = "Sound" },
	{ key = "none", name = "No sound" },
}
local QUIET_MODES = {
	{ value = nil, text = "Show it (not read out)" },
	{ value = true, text = "Show it only when it is ready first" },
	{ value = "never", text = "Never show it" },
}

local panel
-- { list = "default" }, { list = <key>, id = <spell or -item> } or both = ns.EXTERNALS
local selected = { list = "default" }
local EXAMPLE_EXTERNAL = 102342 -- Ironbark

--- The ids of a list, in the player's order.
function Cooldowns.Ids(list)
	local ids = {}
	if list == "offensive" then
		for _, entry in ipairs(ns.Tracker.List()) do table.insert(ids, entry.spellID) end
	elseif list == ns.EXTERNALS then
		if ns.IsTankSpec() then ids[1] = ns.EXTERNALS end
	else
		for _, id in ipairs(ns.DefPriority(list)) do table.insert(ids, id) end
	end
	return ids
end

local function IndexOf(list, id)
	local ids = Cooldowns.Ids(list)
	for index, other in ipairs(ids) do
		if other == id then return index, #ids end
	end
	return nil, #ids
end

local function NameOf(id)
	return select(2, ns.DefDisplay(id)) or ("Spell " .. id)
end

--- The offensive spells with a lower number than place `index`, by their names (the user,
--- 2026-12-31: then nobody has to think): "Arcane Surge", "Arcane Surge or Evocation". When
--- the names take too much room, by their numbers: "spells 1 to 5". nil for the first.
--- Second value: how many they are.
local MAX_NAMES = 60 -- characters
function Cooldowns.Others(index, word)
	if index <= 1 then return nil, 0 end
	local names = {}
	for i, id in ipairs(Cooldowns.Ids("offensive")) do
		if i < index then table.insert(names, NameOf(id)) end
	end
	local last = table.remove(names)
	local text = #names > 0 and (table.concat(names, ", ") .. " " .. word .. " " .. last) or last
	if #names > 0 and #text > MAX_NAMES then
		text = ("spells 1 %s %d"):format(index == 3 and word or "to", index - 1)
	end
	return text, index - 1
end

--- What the choices for a tracked spell with others before it come to, in words.
function Cooldowns.TogetherText(entry, index)
	local others, count = Cooldowns.Others(index, "and")
	if not others then return "" end
	local either, me = Cooldowns.Others(index, "or"), NameOf(entry.spellID)
	local closest = count > 1 and " The one closest in time decides." or ""
	if entry.noBefore and entry.noAfter then
		return ("%s is not tracked before or after %s: you see and hear nothing of it.%s"):format(me, either, closest)
	end
	local rules = {}
	if not entry.noBefore then table.insert(rules, ("has at least %d s left"):format(ns.Tracker.Before(entry))) end
	if not entry.noAfter then table.insert(rules, ("was ready at least %d s ago"):format(ns.Tracker.After(entry))) end
	local off = ""
	if entry.noBefore or entry.noAfter then
		off = (" When it is ready %s %s it is not tracked."):format(entry.noBefore and "before" or "after", either)
	end
	return ("%s is read out if %s %s.%s%s Otherwise %s."):format(
		me, count == 1 and others or ("each of " .. others), table.concat(rules, ", or "), closest, off,
		entry.quiet == "never" and "you see nothing of it"
			or (entry.quiet and "it is a text if it is ready first, and you see nothing if it is ready after"
			or "it is shown as text and icon, without the voice"))
end

--- The names the "?" of "Track on its own" speaks of: the selected spell and number 1.
--- nil when no spell comes before the selected one.
function Cooldowns.PartWords()
	local ids = Cooldowns.Ids("offensive")
	if selected.list ~= "offensive" or not selected.id or ids[1] == selected.id then return nil end
	return { me = NameOf(selected.id), other = NameOf(ids[1]) }
end

function Cooldowns.Move(list, id, by)
	if list == "offensive" then
		ns.Tracker.Move(id, by)
	else
		local index = IndexOf(list, id)
		if index then ns.DefAdd(list, id, index + by) end
	end
end

function Cooldowns.Remove(list, id)
	if list == "offensive" then
		ns.Tracker.Remove(id)
	else
		ns.DefRemove(id, list)
	end
	if selected.id == id then selected = { list = "default" } end
end

function Cooldowns.Select(list, id)
	selected = { list = list or "default", id = id }
	Cooldowns:Refresh()
end

--- The look on screen: the default, or that of the selected spell (its own, else the default).
local function Shown()
	if selected.id then return ns.LookOf(selected.id) end
	return ns.DefaultLook()
end

--- The look to change: the selected spell gets one of its own at the first change.
local function Mine()
	if selected.id then return ns.EditLook(selected.id) end
	return ns.DefaultLook()
end

local function Tracked()
	return selected.list == "offensive" and selected.id and ns.Tracker.Find(selected.id) or nil
end

--- Offensive spells of the current spec that are not tracked yet, by name.
local function Candidates()
	local list, seen = {}, {}
	for _, group in ipairs(ns.Pickers.SpellGroups({ role = "o" })) do
		for _, id in ipairs(group.ids) do
			if not seen[id] and not ns.Tracker.IsTracked(id) then
				seen[id] = true
				table.insert(list, { id = id, name = C_Spell.GetSpellName(id) or ("Spell " .. id) })
			end
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

--- One line on a look, for the "about" text.
function Cooldowns.Summary(look)
	local parts = {}
	table.insert(parts, "name")
	if look.count.on then table.insert(parts, look.count.seconds .. " s countdown") end
	if look.suffix.on then table.insert(parts, "word at its time") end
	local sound = look.sound == "voice" and "read out" or (look.sound == "effect" and "sound effect" or "no sound")
	return table.concat(parts, ", ") .. "; " .. sound
end

local function BuildList(def, anchor, gap)
	local W = ns.W
	local Tip = ns.Editor.Tip
	local block = CreateFrame("Frame", nil, panel)
	block:SetSize(600, ICON_Y + ICON + 24)
	block:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap)
	block.key = def.key
	-- A heading of its own and a "?" that says in a few lines what the list is for (the user,
	-- 2026-12-31, after somebody new to the addon did not understand the page).
	block.caption = W.Label(block, def.title, "GameFontNormal")
	block.caption:SetPoint("TOPLEFT")
	block.help = W.Button(block, "?", 20, 18, function() ns.Help:TogglePart(def.key, block) end)
	block.help:SetPoint("LEFT", block.caption, "RIGHT", 8, 0)
	Tip(block.help, def.title, "Click for a short explanation of this list.")
	block.icons = {}
	for i = 1, MAX_ICONS do
		local icon = W.IconButton(block, ICON)
		icon:SetPoint("TOPLEFT", 0 + (i - 1) * (ICON + 4), -ICON_Y)
		-- Its number in the order: the texts on the right speak of "spell 1" (the user, 2026-12-31).
		icon.number = W.Label(icon, tostring(i), "GameFontHighlightSmall")
		icon.number:SetPoint("BOTTOM", icon, "TOP", 0, 3)
		icon.border = icon:CreateTexture(nil, "BACKGROUND")
		icon.border:SetPoint("TOPLEFT", -2, 2)
		icon.border:SetPoint("BOTTOMRIGHT", 2, -2)
		icon:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		icon:SetScript("OnClick", function(self, button)
			if button == "RightButton" then
				Cooldowns.Remove(def.key, self.id)
				Cooldowns:Refresh()
			else
				Cooldowns.Select(def.key, self.id)
			end
		end)
		icon:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(select(2, ns.DefDisplay(self.id)) or "Spell", 1, 1, 1)
			GameTooltip:AddLine("Number " .. self.index .. " in your order. Click it to move it and to choose how it is shown and read out. Right-click takes it off the list.",
				W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", GameTooltip_Hide)
		block.icons[i] = icon
	end
	-- Under the selected icon: one step to the left or the right.
	block.up = W.Button(block, "<", 22, 18, function()
		if selected.id then Cooldowns.Move(def.key, selected.id, -1) end
		Cooldowns:Refresh()
	end)
	block.down = W.Button(block, ">", 22, 18, function()
		if selected.id then Cooldowns.Move(def.key, selected.id, 1) end
		Cooldowns:Refresh()
	end)
	Tip(block.up, "One step to the left", "Gives the spell a lower number. The first spell that is ready is the one you are shown for a call, and of two that are ready together the one with the lower number is read out.")
	Tip(block.down, "One step to the right", "Gives the spell a higher number.")
	if def.key == "offensive" then
		block.usual = W.Button(block, "Reset to default spells", 170, 18, function()
			ns.Tracker.Seed(nil, true)
			selected = { list = "default" }
			Cooldowns:Refresh()
		end, "ghost")
		block.usual:SetPoint("TOPRIGHT", 0, 2)
		Tip(block.usual, "Reset to default spells", "Empties this list and fills it again with your spec's usual offensive cooldowns, those you have talented, the long ones first. A new list starts this way by itself. Use it after changing talents, or to start over. The settings of each spell are kept.")
	end
	block.add = W.MenuButton(block, 100, function() return def.add end, function(_, root)
		if def.key == "offensive" then
			local list = Candidates()
			if #list == 0 then root:CreateTitle("No more offensive spells for this spec") end
			for _, spell in ipairs(list) do
				root:CreateButton(spell.name, function()
					if ns.Tracker.Add(spell.id) then selected = { list = "offensive", id = spell.id } end
					Cooldowns:Refresh()
				end)
			end
			return
		end
		-- Any defensive may go in either list; items (healthstone, potions) in Defensive only.
		ns.Choices.Menu(root, def.key, def.key == "defensive", function(id)
			return ns.DefListOf(id) == def.key
		end, function(id)
			ns.DefAdd(def.key, id)
			selected = { list = def.key, id = id }
			Cooldowns:Refresh()
		end)
	end)
	block.none = W.Label(block, "", "GameFontDisableSmall")
	block.none:SetPoint("LEFT", block.add, "RIGHT", 10, 0)
	if def.key == "offensive" then
		Tip(block.add, "Add an offensive cooldown", "The offensive spells of your spec. A spell here is tracked: in combat you are reminded when it comes back after you used it (the first time its cooldown is measured, after that it can also count down). These are also your spells for the raid leader's \"Use CDs\": the first one that is ready is shown, and before the call they are saved for it.")
	elseif def.key == "big" then
		Tip(block.add, "Add a big defensive", "Your defensives, the ones sorted as big first. Any of them can be put here: you decide what counts as big for you. A spell is in one of the two defensive lists only.")
	else
		Tip(block.add, "Add a defensive", "Your defensives, the smaller ones first, and the healthstone and the potions in your bags. A spell is in one of the two defensive lists only.")
	end
	return block
end

--- For a tank: externals others cast on them in a raid note.
local function BuildExternals(anchor)
	local W = ns.W
	local Tip = ns.Editor.Tip
	local block = CreateFrame("Frame", nil, panel)
	block:SetSize(600, 48)
	block:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
	block.caption = W.Label(block, "Externals on you", "GameFontNormal")
	block.caption:SetPoint("TOPLEFT")
	block.help = W.Button(block, "?", 20, 18, function() ns.Help:TogglePart(ns.EXTERNALS, block) end)
	block.help:SetPoint("LEFT", block.caption, "RIGHT", 8, 0)
	Tip(block.help, "Externals on you", "Click for a short explanation.")
	block.check = W.Checkbox(block, "Announce externals cast on me", function() return ns.AnnouncesExternals() end, function(on)
		if on then ns.db.tankExternals = nil else ns.db.tankExternals = false end
		Cooldowns:Refresh()
	end)
	block.check:SetPoint("TOPLEFT", 0, -24)
	block.how = W.Button(block, "How they are announced", 180, 22, function()
		Cooldowns.Select(ns.EXTERNALS, ns.EXTERNALS)
	end)
	block.how:SetPoint("TOPLEFT", 260, -24)
	Tip(block.how, "How they are announced", "Opens the settings on the right: read out, a sound effect or text only, and the countdown. The same for every external.")
	return block
end

--- A "?" after the plus of a stepper, for what takes more words than a tooltip has room for.
local function HelpAfter(stepper, key)
	local help = ns.W.Button(stepper, "?", 20, 18, function() ns.Help:TogglePart(key, stepper) end)
	help:SetPoint("LEFT", stepper.plus, "RIGHT", 8, 0)
	ns.Editor.Tip(help, ns.Help.PARTS[key].title, "Click for an explanation.")
	stepper.help = help
end

--- One part of a reminder: [tick] name | what | "Text + sound" / "Text only".
local function PartRow(box, key, label, y, canSwitchOff)
	local W = ns.W
	local row = CreateFrame("Frame", nil, box)
	row:SetSize(560, 24)
	row:SetPoint("TOPLEFT", 0, y)
	row.key = key
	if canSwitchOff then
		row.check = W.Checkbox(row, label, function() return Shown()[key].on end, function(on)
			Mine()[key].on = on
			Cooldowns:Refresh()
		end)
		row.check:SetPoint("LEFT", 0, 0)
	else
		row.label = W.Label(row, label)
		row.label:SetPoint("LEFT", 24, 0)
	end
	row.say = W.Button(row, "Text + sound", 110, 22, function()
		local part = Mine()[key]
		part.say = not part.say
		Cooldowns:Refresh()
	end)
	row.say:SetPoint("LEFT", 420, 0)
	return row
end

local function WordMenu(row, key, words)
	local menu = ns.W.MenuButton(row, 220, function()
		local word = Shown()[key].word
		for _, w in ipairs(words) do
			if w.key == word then return w.name end
		end
		return words[1].name
	end, function(_, root)
		for _, w in ipairs(words) do
			root:CreateRadio(w.name, function(k) return Shown()[key].word == k end, function(k)
				Mine()[key].word = k
				Cooldowns:Refresh()
			end, w.key)
		end
	end)
	menu:SetPoint("LEFT", 190, 0)
	return menu
end

local function BuildBox(anchorX)
	local W = ns.W
	local Tip = ns.Editor.Tip
	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", anchorX, -6)
	box:SetSize(570, 500)
	panel.box = box
	box.name = W.Label(box, "", "GameFontNormalLarge")
	box.name:SetPoint("TOPLEFT")
	box.about = W.Label(box, "", "GameFontDisableSmall")
	box.about:SetPoint("TOPLEFT", box.name, "BOTTOMLEFT", 0, -6)
	box.about:SetWidth(560)
	box.about:SetJustifyH("LEFT")

	-- Read out, a sound effect instead, or silent: one of the three.
	local soundLabel = W.Label(box, "Sound:")
	soundLabel:SetPoint("TOPLEFT", 0, -66)
	box.sounds = {}
	for i, sound in ipairs(SOUNDS) do
		local button = W.Button(box, sound.name, 80, 22, function()
			Mine().sound = sound.key
			Cooldowns:Refresh()
		end)
		button:SetPoint("LEFT", soundLabel, "LEFT", 60 + (i - 1) * 84, 0)
		box.sounds[sound.key] = button
	end
	Tip(box.sounds.voice, "Voice", "The reminder is read out: the parts below that are set to \"Text + sound\". Which voice is chosen in the menu beside these buttons.")
	Tip(box.sounds.effect, "Sound", "A sound effect instead of the voice: once when the text first shows and once at its time (where the name and the word at its time are set to \"Text + sound\"). The countdown is then text only. A spell with a sound effect is never in the way of one that is read out.")
	Tip(box.sounds.none, "No sound", "Text only: nothing is read out and no sound is played.")
	box.voice = W.MenuButton(box, 200, function()
		local look = Shown()
		if look.voice == "tts" then return "Text-to-speech" end
		if look.voice and ns.Voice.IsRecordedVoice(look.voice) then return ns.Voice.GetRecordedVoiceName(look.voice) end
		return "The usual voice (Audio)"
	end, function(_, root)
		local function Set(voice)
			Mine().voice = voice
			Cooldowns:Refresh()
			Cooldowns.Hear()
		end
		root:CreateRadio("The usual voice (Preferences, Audio)", function() return Shown().voice == nil end, function() Set(nil) end)
		for _, voice in ipairs(ns.Voice.GetRecordedVoices()) do
			root:CreateRadio(voice.name .. " (" .. voice.gender .. ")", function(id) return Shown().voice == id end, Set, voice.id)
		end
		root:CreateRadio("Text-to-speech", function() return Shown().voice == "tts" end, function() Set("tts") end)
	end)
	box.voice:SetPoint("LEFT", soundLabel, "LEFT", 60 + 3 * 84 + 8, 0)
	Tip(box.voice, "Voice", "Which voice reads this out. A voice of its own for a spell makes it stand out from the rest.")
	box.effect = W.MenuButton(box, 200, function()
		return ns.GetSoundName(Shown().effect or ns.LOOK_EFFECT)
	end, function(_, root)
		for _, sound in ipairs(ns.GetSounds()) do
			if sound.key ~= "NONE" then
				root:CreateRadio(sound.name, function(k) return (Shown().effect or ns.LOOK_EFFECT) == k end, function(k)
					Mine().effect = k
					ns.PlaySoundKey(k)
					Cooldowns:Refresh()
				end, sound.key)
			end
		end
	end)
	box.effect:SetPoint("LEFT", soundLabel, "LEFT", 60 + 3 * 84 + 8, 0)
	Tip(box.effect, "Sound effect", "The sound that is played in place of the voice. Choosing one plays it.")

	-- The four parts of a reminder.
	local partsCaption = W.Caption(box, "WHAT A REMINDER IS MADE OF")
	partsCaption:SetPoint("TOPLEFT", 0, -100)
	box.parts = {}
	box.parts.name = PartRow(box, "name", "Name", -122, false)
	box.parts.count = PartRow(box, "count", "Countdown", -150, true)
	box.parts.count.seconds = W.Stepper(box.parts.count, "", 1, 30, 1, function() return Shown().count.seconds end,
		function(value) Mine().count.seconds = value end, function(value) return value .. " s" end)
	box.parts.count.seconds:SetPoint("LEFT", 190 - 154, 0)
	HelpAfter(box.parts.count.seconds, "countdown")
	box.parts.suffix = PartRow(box, "suffix", "Word at its time", -178, true)
	box.parts.suffix.menu = WordMenu(box.parts.suffix, "suffix", SUFFIX_WORDS)
	Tip(box.parts.name.say, "Name", "The name is always shown. \"Text + sound\": it is also read out, just before the countdown so that you know what the numbers are for (\"Arcane Surge, in 5, 4, 3...\"), and the text comes on screen as it is said (with a sound effect instead of the voice: the effect is played when the text first shows). \"Text only\": not read out.")
	Tip(box.parts.count.say, "Countdown", "\"Text + sound\": the numbers are shown and read out (from the number set as \"Count from\" under Preferences, Audio, 5 from the start, or from the countdown's own length when that is shorter). \"Text only\": shown, not read out. Without the tick there is no countdown: the reminder comes at its time.")
	Tip(box.parts.suffix.say, "Word at its time", "What is shown, and with \"Text + sound\" said, when the countdown reaches its end: Cast, Use or 0. With a sound effect instead of the voice the effect is played here.")

	-- Only for a spell that is tracked.
	local t = CreateFrame("Frame", nil, box)
	t:SetPoint("TOPLEFT", 0, -216)
	t:SetSize(560, 190)
	box.tracked = t
	local trackedCaption = W.Caption(t, "WHEN IT IS TRACKED")
	trackedCaption:SetPoint("TOPLEFT")
	t.early = W.Stepper(t, "Early warning", 0, 30, 5, function()
		local entry = Tracked()
		return entry and ns.EarlySeconds(entry) or 0
	end, function(value)
		local entry = Tracked()
		if entry then entry.early = value > 0 and value or nil end
	end, function(value) return value == 0 and "Off" or (value .. " s") end)
	t.early:SetPoint("TOPLEFT", 0, -20)
	Tip(t.early, "Early warning", "A first heads-up this long before the spell is ready (\"Combustion in 10\"), ahead of the countdown.")
	-- The spells with a lower number (set in Refresh).
	t.together = W.Caption(t, "")
	t.together:SetPoint("TOPLEFT", 0, -56)
	t.showLabel = W.Label(t, "When both are ready")
	t.showLabel:SetPoint("TOPLEFT", 0, -78)
	t.show = W.MenuButton(t, 260, function()
		local entry = Tracked()
		for _, mode in ipairs(QUIET_MODES) do
			if entry and entry.quiet == mode.value then return mode.text end
		end
		return QUIET_MODES[1].text
	end, function(_, root)
		for _, mode in ipairs(QUIET_MODES) do
			root:CreateButton(mode.text, function()
				local entry = Tracked()
				if entry then entry.quiet = mode.value end
				Cooldowns:Refresh()
			end)
		end
	end)
	t.show:SetPoint("LEFT", t.showLabel, "LEFT", 174, 0)
	Tip(t.show, "When both are ready", "Two spells are never read out on top of each other: the one with the lower number is. This chooses what you see of this one then.\n\nShow it: a text and icon.\n\nOnly when it is ready first: ready before the other one, it is a text until that one is read out; ready after it, nothing is shown.\n\nNever show it: nothing. For a spell you always cast together with the other one.\n\nHow close to each other counts as both is chosen under this.")

	-- How far before and after a spell with a lower number it is read out all the same, or
	-- that it is not tracked then at all.
	local function Apart(key, off, label, get, y)
		local stepper = W.Stepper(t, label, 5, 60, 1, function()
			local entry = Tracked()
			return entry and get(entry) or 0
		end, function(value)
			local entry = Tracked()
			if entry then entry[key] = value end
			Cooldowns:Refresh()
		end, function(value) return value .. " s" end)
		stepper.label:SetWidth(170)
		stepper:SetPoint("TOPLEFT", 0, y)
		HelpAfter(stepper, "apart")
		stepper.off = W.Checkbox(stepper, "Don't track", function()
			local entry = Tracked()
			return entry and entry[off]
		end, function(on)
			local entry = Tracked()
			if entry then entry[off] = on or nil end
			Cooldowns:Refresh()
		end)
		stepper.off:SetPoint("LEFT", stepper.help, "RIGHT", 14, 0)
		Tip(stepper.off, "Don't track", key == "before" and "Ticked: you see and hear nothing of this spell when it is ready before the other one."
			or "Ticked: you see and hear nothing of this spell when it is ready after the other one.")
		return stepper
	end
	t.before = Apart("before", "noBefore", "Track on its own before", ns.Tracker.Before, -100)
	t.after = Apart("after", "noAfter", "Track on its own after", ns.Tracker.After, -126)
	t.sum = W.Label(t, "", "GameFontDisableSmall")
	t.sum:SetPoint("TOPLEFT", 0, -158)
	t.sum:SetWidth(560)

	-- Off the list, and back to the default. (The order is changed under the icon itself.)
	box.remove = W.Button(box, "Take off the list", 120, 22, function()
		if selected.id then Cooldowns.Remove(selected.list, selected.id) end
		Cooldowns:Refresh()
	end, "danger")
	box.reset = W.Button(box, "Same as Default", 120, 22, function()
		if selected.id then ns.ClearLook(selected.id) end
		Cooldowns:Refresh()
	end)
	box.hear = W.Button(box, "Hear it", 70, 22, function() Cooldowns.Hear() end)
	box.test = W.Button(box, "Test it", 80, 22, function() Cooldowns.Test() end)
	Tip(box.test, "Test it", "Hides this window and shows this reminder on screen from start to end as in a fight: the text, the countdown and the sound. A small box with \"Stop test\" takes it away at once and brings the window back; so does the end of the reminder. Not while a timeline is running.")
	Tip(box.remove, "Take off the list", "Takes the spell off this list. An offensive spell is then no longer tracked. Its settings here are kept, should you add it again.")
	Tip(box.reset, "Same as Default", "Drops the spell's own settings: it is shown and read out as the Default row says, and follows it when you change that.")
	Tip(box.hear, "Hear it", "Plays this reminder as it will sound in a fight.")
	return box
end

--- An entry with the selected look (the default with an example spell).
local function Example()
	local id = selected.id
	if id == ns.EXTERNALS then return ns.Notes.Incoming(EXAMPLE_EXTERNAL, "a healer") end
	if id and id < 0 then return { kind = "item", itemID = -id } end
	return { kind = "spell", spellID = id or 365350 }
end

--- Play the selected look.
function Cooldowns.Hear()
	local entry = Example()
	local look = ns.Look(entry)
	if look.sound == "effect" then
		ns.PlaySoundKey(look.effect or ns.LOOK_EFFECT)
	elseif look.sound == "voice" then
		ns.Voice.Test(entry)
	end
end

--- Show the selected look on screen from start to end, as in a fight: a timeline of one
--- entry run by the engine itself, so it is exactly what a fight gives. A second press
--- ("Stop test") takes everything away at once.
--- While it runs the addon's window makes room, as for "Unlock & move": it hides and a
--- small box with "Stop test" is left, which brings the window back.
local testing, testBox, reopen
local function TestBox()
	if testBox then return testBox end
	local W = ns.W
	testBox = W.Panel(UIParent)
	testBox:SetFrameStrata("DIALOG")
	testBox:SetSize(300, 78)
	testBox:SetPoint("TOP", UIParent, "TOP", 0, -90)
	testBox:EnableMouse(true)
	testBox.text = W.Label(testBox, "", "GameFontHighlightSmall")
	testBox.text:SetPoint("TOPLEFT", 12, -10)
	testBox.text:SetWidth(276)
	testBox.stop = W.Button(testBox, "Stop test", 130, 24, function() ns.Engine:Stop("test") end, "primary")
	testBox.stop:SetPoint("BOTTOM", 0, 10)
	Cooldowns.testBox = testBox
	return testBox
end

function Cooldowns.Testing()
	return testing ~= nil
end

function Cooldowns.Test()
	if testing then
		ns.Engine:Stop("test")
		return
	end
	if ns.Engine:IsRunning() then
		ns.Print("A timeline is running: stop it before you test a reminder.")
		return
	end
	local entry = Example()
	entry.id = 1
	-- A moment for the name before the countdown begins, and no more: nothing to wait for.
	entry.time = ns.WarnSeconds(entry) + 1
	testing = { id = "cooldowns-test", kind = "custom", name = "Test", length = entry.time + 5, entries = { entry } }
	local window = _G["CritReminderEditor"]
	reopen = window ~= nil and window:IsShown()
	if reopen then window:Hide() end
	local _, name = ns.GetEntryDisplay(entry)
	TestBox().text:SetText("This is how " .. (selected.id and name or "a reminder") .. " is shown and sounds in a fight.")
	testBox:Show()
	ns.Engine:Start(testing, "custom")
end

ns:OnInit(function()
	ns:Listen("RUN_STOPPED", function(timeline)
		if timeline ~= testing then return end
		testing = nil
		if testBox then testBox:Hide() end
		if reopen and _G["CritReminderEditor"] then
			reopen = false
			_G["CritReminderEditor"]:Show()
			ns.Editor:Refresh()
		end
		if panel and panel:IsShown() then Cooldowns:Refresh() end
	end)
end)

function Cooldowns:Build(parent)
	local W = ns.W
	local Tip = ns.Editor.Tip
	panel = CreateFrame("Frame", nil, parent)
	Cooldowns.panel = panel

	-- The short explanation of a list goes away with the page.
	panel:HookScript("OnHide", function() ns.Help:ClosePart() end)

	local header = W.Label(panel, "Cooldowns", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	panel.header = header
	local help = W.Label(panel, "Your cooldowns for this spec. Number 1 is the one that matters most. Click a spell to move it and to choose how it is shown and read out. The \"?\" beside a heading tells what that list does.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(600)
	help:SetJustifyH("LEFT")

	panel.default = W.Button(panel, "Default: every spell without settings of its own", 330, 24, function()
		Cooldowns.Select("default")
	end)
	panel.default:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -14)
	Tip(panel.default, "Default", "How a reminder is shown and read out when the spell has no settings of its own: every spell you have not changed, in your timelines and from raid notes too. Click a spell in a list below to give it settings of its own.")

	panel.lists = {}
	local anchor, gap = panel.default, -16
	for _, def in ipairs(LISTS) do
		local block = BuildList(def, anchor, gap)
		panel.lists[def.key] = block
		anchor, gap = block, -10
	end

	panel.externals = BuildExternals(anchor)
	panel.lastList = anchor

	-- Where the offensive spells are reminded of. (Under the tank's part where that is shown: Refresh.)
	local where = W.Caption(panel, "REMIND ME OF MY OFFENSIVE CDS WHEN THEY ARE READY, IN")
	where:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
	panel.where = where
	panel.checks = {}
	-- (The first row, without a group, starts under the caption.)
	local y, group, x = 4, false, 0
	for _, context in ipairs(ns.Tracker.CONTEXTS) do
		if context.group ~= group then
			group = context.group
			y = y - 26
			x = 0
			if group then
				local label = W.Label(panel, group .. ":", "GameFontHighlightSmall")
				label:SetPoint("TOPLEFT", where, "TOPLEFT", 0, y - 2)
				x = 80
			end
		end
		local check = W.Checkbox(panel, context.label, function() return ns.Tracker.IsOn(context.key) end, function(on)
			ns.Tracker.SetOn(context.key, on)
		end)
		check:SetPoint("TOPLEFT", where, "TOPLEFT", x, y)
		check.key = context.key
		table.insert(panel.checks, check)
		x = x + 110
	end
	local whereNote = W.Label(panel, "Where a box is unticked your offensive spells are not announced when they come back. They are still saved for a \"Use CDs\" of the raid note, and timelines and raid notes always run.", "GameFontDisableSmall")
	whereNote:SetPoint("TOPLEFT", where, "TOPLEFT", 0, y - 28)
	whereNote:SetWidth(600)
	whereNote:SetJustifyH("LEFT")

	BuildBox(650)
	return panel
end

function Cooldowns:Refresh()
	if not panel then return end
	local W = ns.W
	-- A spell that is no longer on its list (removed, another spec).
	if selected.id and not IndexOf(selected.list, selected.id) then selected = { list = "default" } end
	panel.default:SetSelected(selected.id == nil)
	for _, check in ipairs(panel.checks) do check:Refresh() end
	local specID = ns.GetSpecID()
	local specName = specID and ns.GetSpecName(specID) or nil
	panel.header:SetText("Cooldowns" .. (specName and (" (" .. specName .. ")") or ""))
	for _, def in ipairs(LISTS) do
		local block = panel.lists[def.key]
		local ids = Cooldowns.Ids(def.key)
		local shown = math.min(#ids, MAX_ICONS)
		for i, icon in ipairs(block.icons) do
			local id = i <= shown and ids[i] or nil
			icon:SetShown(id ~= nil)
			if id then
				icon.id, icon.index = id, i
				icon.icon:SetTexture(ns.DefDisplay(id) or ns.QUESTION_ICON)
				local on = selected.list == def.key and selected.id == id
				local n = on and W.C.gold or W.C.muted
				icon.number:SetTextColor(n[1], n[2], n[3])
				local c = on and W.C.gold or (ns.OwnLook(id) and W.C.accent or W.C.bar)
				icon.border:SetColorTexture(c[1], c[2], c[3], 1)
			end
		end
		local place = selected.list == def.key and selected.id and IndexOf(def.key, selected.id) or nil
		if place and place > shown then place = nil end
		block.up:SetShown(place ~= nil)
		block.down:SetShown(place ~= nil)
		if place then
			block.up:ClearAllPoints()
			block.up:SetPoint("TOPRIGHT", block.icons[place], "BOTTOM", -1, -4)
			block.down:ClearAllPoints()
			block.down:SetPoint("TOPLEFT", block.icons[place], "BOTTOM", 1, -4)
			block.up:SetEnabled(place > 1)
			block.down:SetEnabled(place < #ids)
		end
		if block.usual then block.usual:SetShown(ns.Tracker.HasUsual()) end
		block.add:ClearAllPoints()
		block.add:SetPoint("TOPLEFT", shown * (ICON + 4) + (shown > 0 and 10 or 0), -ICON_Y - 4)
		block.none:SetText(#ids == 0 and (def.key == "offensive" and "Nothing yet: \"Use CDs\" is then a plain text." or "Nothing here yet.") or "")
	end

	local tank = ns.IsTankSpec()
	panel.externals:SetShown(tank)
	panel.externals.check:Refresh()
	panel.externals.how:SetSelected(selected.list == ns.EXTERNALS)
	panel.where:ClearAllPoints()
	panel.where:SetPoint("TOPLEFT", tank and panel.externals or panel.lastList, "BOTTOMLEFT", 0, -16)

	local box = panel.box
	local look = Shown()
	local id = selected.id
	local externals = id == ns.EXTERNALS
	if externals then
		box.name:SetText("Externals on you")
		box.about:SetText("Every external somebody casts on you in a raid note. "
			.. (ns.OwnLook(id) and "Has settings of its own." or "Follows Default until you change something here.")
			.. (ns.AnnouncesExternals() and "" or "\nNot announced now: tick \"Announce externals cast on me\"."))
	elseif id then
		local index, count = IndexOf(selected.list, id)
		box.name:SetText(select(2, ns.DefDisplay(id)) or ("Spell " .. id))
		local lines = { "Number " .. index .. " of " .. count .. " in " .. TITLES[selected.list] .. ". "
			.. (ns.OwnLook(id) and "Has settings of its own." or "Follows Default until you change something here.") }
		if selected.list == "offensive" then table.insert(lines, ns.Tracker.Describe(id)) end
		box.about:SetText(table.concat(lines, "\n"))
	else
		box.name:SetText("Default")
		box.about:SetText("For every spell without settings of its own, also in your timelines and from raid notes: " .. Cooldowns.Summary(look) .. ".")
	end
	for key, button in pairs(box.sounds) do button:SetSelected(look.sound == key) end
	box.voice:SetShown(look.sound == "voice")
	box.voice:Refresh()
	box.effect:SetShown(look.sound == "effect")
	box.effect:Refresh()
	for key, row in pairs(box.parts) do
		local part = look[key]
		if row.check then row.check:Refresh() end
		if row.menu then
			row.menu:Refresh()
			row.menu:SetShown(part.on)
		end
		if row.seconds then
			row.seconds.Refresh()
			row.seconds:SetShown(part.on)
		end
		-- "Text + sound" means something for a part that is on, with the voice; with a
		-- sound effect only for the name and the word at its time.
		local canSay = (key == "name" or part.on) and (look.sound == "voice"
			or (look.sound == "effect" and (key == "name" or key == "suffix")))
		row.say:SetShown(key == "name" or part.on)
		row.say:SetEnabled(canSay)
		row.say:SetText((part.say and canSay) and "Text + sound" or "Text only")
	end
	-- (No word at its time for what somebody else casts.)
	box.parts.suffix:SetShown(not externals)
	local entry = Tracked()
	box.tracked:SetShown(entry ~= nil)
	local y = -216
	if entry then
		local t = box.tracked
		local index = IndexOf("offensive", entry.spellID)
		local others = Cooldowns.Others(index, "or")
		local below = others ~= nil
		t.early.Refresh()
		t.together:SetShown(below)
		t.together:SetText(others and "TOGETHER WITH " .. others:upper() or "")
		t.sum:SetShown(below)
		t.sum:SetText(Cooldowns.TogetherText(entry, index))
		t.show:SetShown(below)
		t.showLabel:SetShown(below)
		t.show:Refresh()
		for off, stepper in pairs({ noBefore = t.before, noAfter = t.after }) do
			stepper:SetShown(below)
			stepper.Refresh()
			stepper:SetEnabled(not entry[off])
			stepper.off:Refresh()
		end
		y = y - (below and 192 or 56)
	end
	ns.Help:UpdatePart("apart") -- (it speaks of the selected spell)
	box.hear:ClearAllPoints()
	box.hear:SetPoint("TOPLEFT", 0, y - 6)
	box.reset:ClearAllPoints()
	box.test:ClearAllPoints()
	box.test:SetPoint("LEFT", box.hear, "RIGHT", 6, 0)
	box.reset:SetPoint("LEFT", box.test, "RIGHT", 6, 0)
	box.remove:ClearAllPoints()
	box.remove:SetPoint("LEFT", box.reset, "RIGHT", 16, 0)
	box.hear:SetEnabled(look.sound ~= "none")
	box.reset:SetShown(id ~= nil)
	box.reset:SetEnabled(id ~= nil and ns.OwnLook(id) ~= nil)
	box.remove:SetShown(id ~= nil and not externals)
end
