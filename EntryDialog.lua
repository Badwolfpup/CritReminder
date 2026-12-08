-- EntryDialog: one window to add or edit an entry with all its options:
-- type (offensive or defensive spell / utility item / text), what to show, a fixed time or
-- "track automatically" (spells), two warnings (early heads-up and countdown), sound,
-- display text.
local _, ns = ...

local Dialog = {}
ns.EntryDialog = Dialog

-- Tabs. Offensive, defensive and utility spells are all spell entries; they differ in
-- entry.role ("def", "util") and in the lane of the track they sit on. The utility tab
-- also holds the items (on-use trinkets and potions). `spells` = the role letter of the
-- spells listed on the tab (GameData.spellRoles).
local KINDS = {
	{ key = "off", label = "Offensive", kind = "spell", spells = "o",
		help = "Spells that raise your damage. For healers: healing cooldowns and externals, cast to save others." },
	{ key = "def", label = "Defensive", kind = "spell", spells = "d",
		help = "Spells you cast to save yourself." },
	{ key = "item", label = "Utility", kind = "item", spells = "u",
		help = "Spells that help the group without raising damage or healing, on-use trinkets and potions." },
	{ key = "text", label = "Text", kind = "text",
		help = "A message of your own, shown at the time you set. For example \"Move to green\"." },
}
local TAB = {}
for _, k in ipairs(KINDS) do TAB[k.key] = k end

--- What each tab is for: { label, help } by tab key ("off", "def", "item", "text").
Dialog.TABS = TAB

local function TabOf(entry)
	if entry.kind == "spell" then
		return (entry.role == "def" and "def") or (entry.role == "util" and "item") or "off"
	end
	return entry.kind
end

local win, grid, kindButtons, preview, idRow, idBox, textRow, textBox, colorSwatch
local timeBox, earlyCheck, earlyBox, warnCheck, warnBox, warnHint
local soundButton, labelLabel, labelBox, saveButton, errorText
local earlyOn, warnOn
local draft, editing, timeline
local spellOptions, showAllCheck, showHiddenCheck
local showAll, showHidden = false, false -- spell list filters; kept while the game runs
local fixedButton, autoButton, autoHint, timeLabel, holdLabel, holdBox

--------------------------------------------------------------------------------
-- Refresh
--

local function RefreshPreview()
	local icon, name = ns.GetEntryDisplay(draft)
	local hasChoice = (draft.kind == "spell" and draft.spellID) or (draft.kind == "item" and draft.itemID)
		or (draft.kind == "text" and draft.text and draft.text ~= "")
	if draft.kind == "text" then
		preview.icon:SetTexture("Interface\\Icons\\INV_Misc_Note_01")
		if draft.color then preview.name:SetTextColor(unpack(draft.color)) end
	else
		preview.icon:SetTexture(icon or ns.QUESTION_ICON)
		preview.name:SetTextColor(1, 1, 1)
	end
	if hasChoice then
		preview.name:SetText(name)
	else
		preview.name:SetText(draft.kind == "text" and "Type a text below" or "Choose from the list below")
		preview.name:SetTextColor(0.6, 0.6, 0.6)
	end
end

--- Fill the grid for the current tab: the spells sorted under it, and on the utility tab
--- the items first.
local function PopulateGrid(keepScroll)
	local groups = {}
	if draft.tab == "item" then
		for _, group in ipairs(ns.Pickers.ItemGroups({ hidden = showHidden })) do
			group.kind = "item"
			table.insert(groups, group)
		end
	end
	for _, group in ipairs(ns.Pickers.SpellGroups({ all = showAll, hidden = showHidden, role = TAB[draft.tab].spells })) do
		group.kind = "spell"
		table.insert(groups, group)
	end
	grid:Populate(draft.kind, groups, keepScroll)
	if draft.kind == "spell" then
		grid:SetSelected(draft.spellID, "spell")
	else
		grid:SetSelected(draft.itemID, "item")
	end
end

--- Is the same spell also planned at a fixed time in this timeline? Then the automatic
--- entry warns "Don't use ..." instead of calling it while that use is close.
local function HasFixedUse(spellID)
	for _, e in ipairs(timeline.entries) do
		if e.kind == "spell" and e.spellID == spellID then return true end
	end
	return false
end

--- Fixed time or automatic (spells only): which fields show.
local function RefreshMode()
	local isSpell = draft.kind == "spell"
	if not isSpell then draft.auto = nil end
	local auto = draft.auto == true
	fixedButton:SetShown(isSpell)
	autoButton:SetShown(isSpell)
	fixedButton:SetSelected(not auto)
	autoButton:SetSelected(auto)
	timeLabel:SetShown(not auto)
	timeBox:SetShown(not auto)
	autoHint:SetShown(auto)
	local hold = auto and draft.spellID ~= nil and HasFixedUse(draft.spellID)
	holdLabel:SetShown(hold)
	holdBox:SetShown(hold)
	if hold then
		holdBox:SetValue((draft.holdText and draft.holdText ~= "") and draft.holdText
			or ns.Tracker.DefaultHoldText(draft.spellID))
	end
end

local function RefreshKind()
	for _, b in ipairs(kindButtons) do
		b:SetSelected(b.tab == draft.tab)
	end
	RefreshMode()
	local isText = draft.kind == "text"
	grid.frame:SetShown(not isText)
	idRow:SetShown(not isText)
	spellOptions:SetShown(not isText)
	showAllCheck:SetShown(not isText)
	textRow:SetShown(isText)
	labelLabel:SetShown(not isText)
	labelBox:SetShown(not isText)
	if isText then
		draft.color = draft.color or { 1, 1, 1 }
		textBox:SetValue(draft.text or "")
		colorSwatch:Refresh()
	else
		PopulateGrid()
		idBox:SetText("")
	end
	RefreshPreview()
end

--- `kind` ("spell" or "item") comes from the icon clicked; nil = what the tab holds.
local function SetChoice(id, kind)
	draft.kind = kind or TAB[draft.tab].kind
	if draft.kind == "spell" then draft.spellID = id else draft.itemID = id end
	grid:SetSelected(id, draft.kind)
	errorText:SetText("")
	RefreshPreview()
	RefreshMode() -- the "Don't use" box depends on the spell
end

--------------------------------------------------------------------------------
-- Save
--

local function Save()
	local auto = draft.kind == "spell" and draft.auto == true
	if auto then
		draft.time = 0
	else
		local t = ns.ParseTime(timeBox:GetText())
		if not t then
			errorText:SetText("Invalid time. For example, type 1:25 or 85.")
			return
		end
		draft.time = ns.Clamp(t, 0, ns.PhaseLength(timeline, draft.phase))
	end

	if earlyOn then
		local n = tonumber(earlyBox:GetText())
		if not n or n < 1 then
			errorText:SetText("Enter how many seconds before the early warning should come.")
			return
		end
		draft.early = ns.Clamp(math.floor(n + 0.5), 1, ns.MAX_EARLY)
	else
		draft.early = nil
	end
	if warnOn then
		local text = warnBox:GetText()
		local n = tonumber(text)
		if text == "" then
			draft.warn = nil -- global default
		elseif not n or n < 1 then
			errorText:SetText("Enter how many seconds the countdown should last, or leave empty.")
			return
		else
			draft.warn = ns.Clamp(math.floor(n + 0.5), 1, ns.MAX_WARN)
		end
	else
		draft.warn = 0
	end
	local countdown = ns.WarnSeconds(draft)
	if draft.early and countdown > 0 and draft.early <= countdown then
		errorText:SetText("The early warning must come before the countdown (more seconds than " .. countdown .. ").")
		return
	end

	if draft.kind == "text" then
		draft.text = textBox:GetText()
		if draft.text == "" then
			errorText:SetText("Enter a text.")
			return
		end
		draft.spellID, draft.itemID, draft.label = nil, nil, nil
	else
		local label = labelBox:GetText()
		draft.label = (label ~= "") and label or nil
		draft.text, draft.color = nil, nil
		if draft.kind == "spell" then
			draft.itemID = nil
			if not draft.spellID then errorText:SetText("Choose a spell.") return end
			local other = auto and ns.Tracker.FindAuto(timeline, draft.spellID)
			if other and other ~= editing then
				errorText:SetText("This spell is already tracked automatically in this timeline.")
				return
			end
		else
			draft.spellID = nil
			if not draft.itemID then errorText:SetText("Choose a spell, trinket or potion.") return end
		end
	end

	draft.role = draft.kind == "spell" and ((draft.tab == "def" and "def") or (draft.tab == "item" and "util")) or nil
	draft.auto = auto or nil
	if auto and holdBox:IsShown() then
		local text = holdBox:GetText()
		draft.holdText = (text ~= "" and text ~= ns.Tracker.DefaultHoldText(draft.spellID)) and text or nil
	elseif not auto then
		draft.holdText = nil
	end
	draft.tab = nil

	-- An edit may move the entry between the timed ones and the automatic ones.
	local wasAuto = editing and editing.auto == true
	if editing and wasAuto ~= auto then
		if wasAuto then
			ns.Tracker.Remove(timeline, editing.spellID)
		else
			ns.RemoveEntry(timeline, editing)
		end
		editing = nil
	end
	local entry
	if editing then
		entry = editing
		for _, key in ipairs({ "kind", "time", "spellID", "itemID", "text", "color", "label", "early", "warn", "sound",
			"role", "auto", "holdText" }) do
			entry[key] = draft[key]
		end
		if not auto then ns.SortEntries(timeline) end
	elseif auto then
		draft.phase = nil
		entry = ns.Tracker.AddAuto(timeline, draft)
	else
		entry = ns.AddEntry(timeline, draft)
	end
	win:Hide()
	if auto then
		-- Not on the track: shown in the "Tracked automatically" row.
		ns.Editor:SelectEntry(nil)
		ns:Send("TIMELINES_CHANGED")
	else
		ns.Editor:SelectEntry(entry)
	end
end

--------------------------------------------------------------------------------
-- Build
--

local function Build()
	local W = ns.W
	win = W.Window("CritReminderEntryDialog", "", 450, 692)
	win:SetFrameStrata("DIALOG")

	-- Type buttons
	kindButtons = {}
	local prev
	for _, k in ipairs(KINDS) do
		local b = W.Button(win, k.label, 90, 22, function(self)
			if draft.tab == self.tab then return end
			draft.tab, draft.kind = self.tab, self.kind
			-- A spell already chosen moves along between the spell tabs.
			if self.tab == "item" and draft.spellID and ns.Pickers.HasRole(draft.spellID, "u") then draft.kind = "spell" end
			errorText:SetText("")
			RefreshKind()
		end)
		b.tab, b.kind = k.key, k.kind
		b:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(k.label, 1, 1, 1)
			GameTooltip:AddLine(k.help, 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		b:HookScript("OnLeave", GameTooltip_Hide)
		if prev then
			b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
		else
			b:SetPoint("TOPLEFT", 16, -32)
		end
		table.insert(kindButtons, b)
		prev = b
	end

	-- Preview of the current choice
	preview = CreateFrame("Frame", nil, win)
	preview:SetSize(400, 36)
	preview:SetPoint("TOPLEFT", 16, -62)
	preview.icon = preview:CreateTexture(nil, "ARTWORK")
	preview.icon:SetSize(32, 32)
	preview.icon:SetPoint("LEFT")
	preview.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	preview.name = W.Label(preview, "", "GameFontHighlightLarge")
	preview.name:SetPoint("LEFT", preview.icon, "RIGHT", 10, 0)
	preview.name:SetWidth(350)
	preview.name:SetWordWrap(false)

	-- Spell/potion grid + manual ID
	grid = ns.Pickers.CreateGrid(win, 250, SetChoice)
	grid.frame:SetPoint("TOPLEFT", 18, -106)

	idRow = CreateFrame("Frame", nil, win)
	idRow:SetSize(400, 24)
	idRow:SetPoint("TOPLEFT", grid.frame, "BOTTOMLEFT", -2, -8)
	local idLabel = W.Label(idRow, "Or ID:")
	idLabel:SetPoint("LEFT")
	idBox = W.EditBox(idRow, 90)
	idBox:SetNumeric(true)
	idBox:SetPoint("LEFT", idLabel, "RIGHT", 10, 0)
	local useId = W.Button(idRow, "Use ID", 90, 22, function()
		local id = tonumber(idBox:GetText())
		if id then SetChoice(id) end
		idBox:ClearFocus()
	end)
	useId:SetPoint("LEFT", idBox, "RIGHT", 6, 0)
	idBox:SetScript("OnEnterPressed", function() useId:Click() end)

	-- List filters. Right-click a spell (saved per class) or an item to hide it from the list.
	spellOptions = CreateFrame("Frame", nil, win)
	spellOptions:SetSize(400, 20)
	spellOptions:SetPoint("TOPLEFT", idRow, "BOTTOMLEFT", 0, -8)
	showAllCheck = W.Checkbox(spellOptions, "Show all spells", function() return showAll end, function(v)
		showAll = v
		PopulateGrid()
	end)
	showAllCheck:SetPoint("LEFT")
	showHiddenCheck = W.Checkbox(spellOptions, "Show hidden", function() return showHidden end, function(v)
		showHidden = v
		PopulateGrid()
	end)
	showHiddenCheck:SetPoint("LEFT", showAllCheck, "LEFT", 150, 0)
	local hideHint = W.Label(spellOptions, "Right-click to hide from the list", "GameFontDisableSmall")
	hideHint:SetPoint("LEFT", showHiddenCheck, "LEFT", 120, 0)
	grid.onRightClick = function(id, kind)
		if kind == "spell" then
			ns.Pickers.SetHidden(id, not ns.Pickers.IsHidden(id))
			PopulateGrid(true)
		elseif not ns.ItemSlot(id) then -- the trinket slots themselves always stay
			ns.Pickers.SetItemHidden(id, not ns.Pickers.IsItemHidden(id))
			PopulateGrid(true)
		end
	end
	grid.rightClickHint = function(id, kind)
		local hidden
		if kind == "spell" then
			hidden = ns.Pickers.IsHidden(id)
		elseif ns.ItemSlot(id) then
			return nil
		else
			hidden = ns.Pickers.IsItemHidden(id)
		end
		return hidden and "Right-click to show again" or "Right-click to hide from this list"
	end

	-- Text + color (text entries)
	textRow = CreateFrame("Frame", nil, win)
	textRow:SetSize(410, 120)
	textRow:SetPoint("TOPLEFT", 16, -110)
	local textLabel = W.Label(textRow, "Text to show (for example \"Move to green\"):")
	textLabel:SetPoint("TOPLEFT")
	textBox = W.EditBox(textRow, 400, function(text)
		draft.text = text
		RefreshPreview()
	end)
	textBox:SetPoint("TOPLEFT", textLabel, "BOTTOMLEFT", 4, -6)
	textBox:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			draft.text = self:GetText()
			RefreshPreview()
		end
	end)
	colorSwatch = W.ColorSwatch(textRow, "Text color", function()
		if not draft then return nil end
		draft.color = draft.color or { 1, 1, 1 }
		return draft.color
	end, RefreshPreview)
	colorSwatch:SetPoint("TOPLEFT", textBox, "BOTTOMLEFT", -4, -12)

	-- Common options
	local form = CreateFrame("Frame", nil, win)
	form:SetSize(410, 170)
	form:SetPoint("TOPLEFT", 16, -428)

	-- Spells: at a fixed time, or automatically each time the cooldown is ready.
	fixedButton = W.Button(form, "At a fixed time", 110, 22, function()
		draft.auto = nil
		errorText:SetText("")
		RefreshMode()
	end)
	fixedButton:SetPoint("TOPLEFT", 0, 2)
	autoButton = W.Button(form, "Track automatically", 130, 22, function()
		draft.auto = true
		errorText:SetText("")
		RefreshMode()
	end)
	autoButton:SetPoint("LEFT", fixedButton, "RIGHT", 4, 0)
	autoButton:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Track automatically", 1, 1, 1)
		GameTooltip:AddLine("No fixed time: you are reminded each time the cooldown is ready, counted from when you use it. The warnings below work as usual once the cooldown has been measured.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	autoButton:SetScript("OnLeave", GameTooltip_Hide)

	timeLabel = W.Label(form, "Time (m:ss):")
	timeLabel:SetPoint("TOPLEFT", 262, -2)
	timeBox = W.EditBox(form, 60)
	timeBox:SetPoint("LEFT", timeLabel, "RIGHT", 10, 0)
	autoHint = W.Label(form, "each time it is ready", "GameFontDisableSmall")
	autoHint:SetPoint("TOPLEFT", 262, -4)

	-- Two warnings, each with its own checkbox and seconds before the time.
	local function WarnRow(labelText, hintText, getOn, setOn)
		local check = W.Checkbox(form, labelText, getOn, function(v)
			setOn(v)
			errorText:SetText("")
		end)
		local box = W.EditBox(form, 36)
		box:SetPoint("LEFT", check, "LEFT", 150, 0)
		local hint = W.Label(form, hintText, "GameFontDisableSmall")
		hint:SetPoint("LEFT", box, "RIGHT", 8, 0)
		return check, box, hint
	end
	local earlyHint
	earlyCheck, earlyBox, earlyHint = WarnRow("Early warning", "s before - says \"Name in 10\"",
		function() return earlyOn end, function(v) earlyOn = v end)
	earlyCheck:SetPoint("TOPLEFT", form, "TOPLEFT", -4, -30)
	warnCheck, warnBox, warnHint = WarnRow("Countdown", "",
		function() return warnOn end, function(v) warnOn = v end)
	warnCheck:SetPoint("TOPLEFT", earlyCheck, "BOTTOMLEFT", 0, -4)
	earlyHint:SetWidth(200)

	local soundLabel = W.Label(form, "Sound at 0:")
	soundLabel:SetPoint("TOPLEFT", warnCheck, "BOTTOMLEFT", 4, -12)
	soundButton = W.MenuButton(form, 180, function()
		return draft and ns.GetSoundName(draft.sound) or ""
	end, function(_, root)
		root:CreateRadio("Default (" .. ns.GetSoundName(ns.db.sound.atZero) .. ")",
			function() return draft.sound == nil end,
			function() draft.sound = nil soundButton:Refresh() end)
		for _, sound in ipairs(ns.GetSounds()) do
			root:CreateRadio(sound.name, function(key) return draft.sound == key end, function(key)
				draft.sound = key
				ns.PlaySoundKey(key)
				soundButton:Refresh()
			end, sound.key)
		end
	end)
	soundButton:SetPoint("LEFT", soundLabel, "LEFT", 100, 0)

	labelLabel = W.Label(form, "Custom display text:")
	labelLabel:SetPoint("TOPLEFT", soundLabel, "BOTTOMLEFT", 0, -18)
	labelBox = W.EditBox(form, 230)
	labelBox:SetPoint("LEFT", labelLabel, "RIGHT", 12, 0)

	-- Automatic entry whose spell is also planned at a fixed time: what to show instead
	-- of "use it" while that planned use is close.
	holdLabel = W.Label(form, "Warning near a planned use:")
	holdLabel:SetPoint("TOPLEFT", labelLabel, "BOTTOMLEFT", 0, -16)
	holdBox = W.EditBox(form, 200)
	holdBox:SetPoint("LEFT", holdLabel, "RIGHT", 12, 0)

	errorText = W.Label(win, "", "GameFontRedSmall")
	errorText:SetPoint("BOTTOMLEFT", 18, 58)
	errorText:SetWidth(410)

	-- Handles for /dump debugging and the UI smoke test.
	win.textBox, win.timeBox, win.grid = textBox, timeBox, grid
	win.showAllCheck, win.showHiddenCheck = showAllCheck, showHiddenCheck
	win.earlyCheck, win.earlyBox, win.warnCheck, win.warnBox = earlyCheck, earlyBox, warnCheck, warnBox
	win.holdBox = holdBox

	W.Footer(win)
	saveButton = W.Button(win, "Add", 110, 24, Save, "primary")
	saveButton:SetPoint("BOTTOMRIGHT", -16, 14)
	local cancel = W.Button(win, "Cancel", 90, 24, function() win:Hide() end)
	cancel:SetPoint("RIGHT", saveButton, "LEFT", -6, 0)
end

--------------------------------------------------------------------------------
-- Public
--

--- Open for a new entry of `kind` in `tl`, or to edit `entry` (kind ignored).
function Dialog:Open(tl, kind, entry, defaultTime)
	if not win then Build() end
	timeline = tl
	editing = entry
	if entry then
		draft = {}
		for k, v in pairs(entry) do draft[k] = v end
		if entry.color then draft.color = { entry.color[1], entry.color[2], entry.color[3] } end
		draft.tab = TabOf(entry)
	else
		-- `kind` is a tab ("off", "def", "item", "text"); "spell" means offensive.
		local tab = kind == "spell" and "off" or kind
		draft = { tab = tab, kind = TAB[tab].kind, time = defaultTime or 30, phase = ns.Editor:GetPhase(tl) }
	end

	win.title:SetText(entry and "Edit event" or "New event")
	saveButton:SetText(entry and "Save" or "Add")
	errorText:SetText("")
	timeBox:SetValue(ns.FormatTime(draft.time))
	earlyOn = ns.EarlySeconds(draft) > 0
	earlyBox:SetValue(tostring(draft.early or 10))
	earlyCheck:Refresh()
	warnOn = draft.warn ~= 0
	warnBox:SetValue((draft.warn and draft.warn > 0) and tostring(draft.warn) or "")
	warnCheck:Refresh()
	warnHint:SetText("s before - counts down (empty = " .. ns.db.display.warnTime .. " s)")
	labelBox:SetValue(draft.label or "")
	soundButton:Refresh()
	win:Show()
	RefreshKind()
end
