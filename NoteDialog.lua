-- NoteDialog: add or edit a raid-note entry.
--   Cooldown   - pick a player's healing/raid cooldown from an icon grid. Cooldowns still
--                recharging at the chosen time are greyed out and cannot be picked.
--   External / Utility - the same grid with the players' externals (cast on someone
--                else: they get a target) and utility spells. Also kind "cd": what a
--                spell is (GameData.cooldowns[id].kind) decides its row on the track.
--   Raid event - Defensive / Big defensive / Use CDs / Don't use 2 min CDs, for a target.
--   Text       - free text for a target.
local _, ns = ...

local Dialog = {}
ns.NoteDialog = Dialog

local MODES = {
	{ key = "cd", label = "Cooldown" },
	{ key = "util", label = "External / Utility" },
	{ key = "event", label = "Raid event" },
	{ key = "text", label = "Text" },
}
local CELL_W, CELL_H, ICON = 50, 54, 34
local COLUMNS = 10

local win, modeButtons, timeBox, slider, errorText, saveButton
local cdFrame, gridContent, noRoster, extHeader, utilHeader, cdHint, noRosterText, extRow, onButton, tellCheck
local section = "cd" -- which part of the grid is shown: "cd" or "util"
local cells = {}
local eventFrame, eventButtons, targetButton, eventTextBox, holdRow
local textFrame, textBox, colorSwatch, textTargetButton
local earlyCheck, earlyBox, warnCheck, warnBox, warnRows
local note, editing, draft, earlyOn, warnOn

local ROLE_ORDER = { HEALER = 1, TANK = 2, DAMAGER = 3 }

--------------------------------------------------------------------------------
-- Cooldown grid
--

local function CellStatus(cell)
	local length = ns.Notes.CooldownLength(cell.player, cell.spellID)
	local ok, reason = ns.Notes.IsAvailable(note, cell.player.name, cell.spellID, draft.phase, draft.time, editing, length)
	return ok, reason, length
end

local function Cell_OnEnter(cell)
	local ok, reason, length = CellStatus(cell)
	GameTooltip:SetOwner(cell, "ANCHOR_TOP")
	GameTooltip:AddLine(ns.ClassColored(cell.player.class, ns.Notes.ShortName(cell.player.name)))
	GameTooltip:AddLine(ns.GameData.cooldowns[cell.spellID].name, 1, 1, 1)
	GameTooltip:AddLine("Cooldown " .. ns.FormatTime(length), 0.8, 0.8, 0.8)
	if ok then
		GameTooltip:AddLine("Available at " .. ns.FormatPhaseTime(note, draft.phase, draft.time), 0.3, 1, 0.3)
	else
		GameTooltip:AddLine(reason, 1, 0.4, 0.4)
	end
	GameTooltip:Show()
end

local function RefreshGrid()
	for _, cell in ipairs(cells) do
		local ok = CellStatus(cell)
		cell.icon:SetDesaturated(not ok)
		cell.icon:SetAlpha(ok and 1 or 0.35)
		local selected = draft.who and ns.Notes.ShortName(draft.who) == ns.Notes.ShortName(cell.player.name)
			and draft.spellID == cell.spellID
		cell.border:SetShown(selected and true or false)
	end
	-- Externals are cast on someone: choose the target under the grid.
	local external = draft.kind == "cd" and ns.Notes.IsExternal(draft.spellID)
	extRow:SetShown(external)
	if external then
		onButton:Refresh()
		tellCheck:Refresh()
	end
end

local function Cell_OnClick(cell)
	if not CellStatus(cell) then return end -- still on cooldown at this time
	draft.who, draft.spellID = cell.player.name, cell.spellID
	if draft.target and ns.Notes.ShortName(draft.target) == ns.Notes.ShortName(draft.who) then
		draft.target = nil -- an external cannot be aimed at its caster
	end
	errorText:SetText("")
	RefreshGrid()
end

local function GetCell(index)
	local cell = cells[index]
	if cell then return cell end
	cell = CreateFrame("Button", nil, gridContent)
	cell:SetSize(CELL_W, CELL_H)
	cell.border = cell:CreateTexture(nil, "BACKGROUND")
	cell.border:SetSize(ICON + 4, ICON + 4)
	cell.border:SetPoint("TOP", 0, 0)
	cell.border:SetColorTexture(0.949, 0.722, 0.294, 1)
	cell.icon = cell:CreateTexture(nil, "ARTWORK")
	cell.icon:SetSize(ICON, ICON)
	cell.icon:SetPoint("TOP", 0, -2)
	cell.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	cell.name = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cell.name:SetPoint("TOP", cell.icon, "BOTTOM", 0, -2)
	cell.name:SetWidth(CELL_W)
	cell.name:SetWordWrap(false)
	cell:SetScript("OnClick", Cell_OnClick)
	cell:SetScript("OnEnter", Cell_OnEnter)
	cell:SetScript("OnLeave", GameTooltip_Hide)
	cells[index] = cell
	return cell
end

local function BuildGrid()
	for _, cell in ipairs(cells) do cell:Hide() end
	local players = {}
	for _, p in ipairs(note.players or {}) do table.insert(players, p) end
	table.sort(players, function(a, b)
		if a.role ~= b.role then return (ROLE_ORDER[a.role] or 9) < (ROLE_ORDER[b.role] or 9) end
		return a.name < b.name
	end)
	-- Healing and raid cooldowns, or externals and utility under a heading each.
	local index, y = 0, 0
	local function Section(kinds)
		local count = 0
		for _, player in ipairs(players) do
			for _, spellID in ipairs(ns.Notes.PlayerCooldowns(player)) do
				if kinds[ns.GameData.cooldowns[spellID].kind] then
					index, count = index + 1, count + 1
					local cell = GetCell(index)
					cell.player, cell.spellID = player, spellID
					cell.icon:SetTexture(C_Spell.GetSpellTexture(spellID) or ns.QUESTION_ICON)
					cell.name:SetText(ns.ClassColored(player.class, ns.Notes.ShortName(player.name)))
					local col, row = (count - 1) % COLUMNS, math.floor((count - 1) / COLUMNS)
					cell:ClearAllPoints()
					cell:SetPoint("TOPLEFT", gridContent, "TOPLEFT", col * CELL_W, y - row * CELL_H)
					cell:Show()
				end
			end
		end
		y = y - math.ceil(count / COLUMNS) * CELL_H
		return count
	end
	local function Headed(header, kinds)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", gridContent, "TOPLEFT", 2, y - 4)
		y = y - 22
		local shown = Section(kinds) > 0
		header:SetShown(shown)
		if not shown then y = y + 22 end
	end
	extHeader:Hide()
	utilHeader:Hide()
	if section == "util" then
		Headed(extHeader, { external = true })
		Headed(utilHeader, { utility = true })
		cdHint:SetText("Externals and utility spells of the players in this note. Grey = still on cooldown at this time.")
		noRosterText:SetText("This note has no players yet, or none of them has an external or a utility spell.")
	else
		Section({ healing = true, raid = true })
		cdHint:SetText("Healing and raid cooldowns of the players in this note. Grey = still on cooldown at this time.")
		noRosterText:SetText("This note has no players yet, or none of them has a planned cooldown.")
	end
	gridContent:SetHeight(math.max(1, -y))
	noRoster:SetShown(index == 0)
	RefreshGrid()
end

--------------------------------------------------------------------------------
-- Targets and events
--

local function TargetMenu(button)
	return function(_, root)
		-- Tick boxes: any roles and players together. Everyone is alone: while it is
		-- ticked the others are closed; untick it to open them. (`draft.none`: nothing
		-- is ticked yet, which is saved as Everyone.)
		local function everyone() return not draft.none and (draft.who or "all") == "all" end
		local function isSel(who)
			if who == "all" then return everyone() end
			return not draft.none and not everyone() and ns.Notes.HasTarget(draft, who)
		end
		local function set(who)
			if who == "all" then
				draft.none = everyone() or nil
				draft.who, draft.also = "all", nil
			elseif not everyone() then
				local list = {}
				if not draft.none then
					for _, other in ipairs(ns.Notes.Targets(draft)) do
						if not ns.Notes.HasTarget({ who = who }, other) then table.insert(list, other) end
					end
				end
				if not isSel(who) then table.insert(list, who) end
				draft.none = #list == 0 or nil
				ns.Notes.SetTargets(draft, list)
			end
			button:Refresh()
			return MenuResponse and MenuResponse.Refresh or nil -- the menu stays open
		end
		local function Add(text, who)
			local item = root:CreateCheckbox(text, isSel, set, who)
			if item and item.SetEnabled and who ~= "all" then item:SetEnabled(function() return not everyone() end) end
		end
		for _, who in ipairs({ "all", "TANK", "HEALER", "DAMAGER" }) do
			Add(ns.Notes.TargetLabel(who), who)
		end
		for _, p in ipairs(note.players or {}) do
			Add(ns.ClassColored(p.class, ns.Notes.ShortName(p.name)), p.name)
		end
	end
end

local function RefreshEvents()
	for _, b in ipairs(eventButtons) do
		b:SetSelected(b.event == draft.event)
	end
	local hold = draft.event == "hold"
	for _, r in ipairs(warnRows) do r:SetShown(not hold) end
	holdRow:SetShown(hold)
	for _, b in ipairs(holdRow.buttons) do b:SetSelected(b.seconds == (draft.cds or 120)) end
end

--------------------------------------------------------------------------------
-- Mode, time, save
--

local function RefreshMode()
	for _, b in ipairs(modeButtons) do
		b:SetSelected(b.mode == ((draft.kind == "cd" and section == "util") and "util" or draft.kind))
	end
	cdFrame:SetShown(draft.kind == "cd")
	eventFrame:SetShown(draft.kind == "event")
	textFrame:SetShown(draft.kind == "text")
	if draft.kind == "cd" then
		BuildGrid()
		for _, r in ipairs(warnRows) do r:Show() end
	elseif draft.kind == "event" then
		draft.event = draft.event or "defensive"
		targetButton:Refresh()
		eventTextBox:SetValue(draft.text or "")
		RefreshEvents()
	else
		draft.color = draft.color or { 1, 1, 1 }
		textTargetButton:Refresh()
		textBox:SetValue(draft.text or "")
		colorSwatch:Refresh()
		for _, r in ipairs(warnRows) do r:Show() end
	end
end

--- A phase on a timer shows the fight's clock: what is added to the time in the box.
local function Offset()
	return ns.PhaseOffset(note, draft.phase)
end

local function SetTime(t, fromSlider)
	draft.time = ns.Clamp(t, 0, ns.PhaseLength(note, draft.phase))
	if not fromSlider then slider:SetValue(draft.time) end
	if draft.kind == "cd" then RefreshGrid() end
end

local function ReadWarnings()
	if draft.kind == "event" and draft.event == "hold" then
		draft.early, draft.warn = nil, nil
		return true
	end
	if earlyOn then
		local n = tonumber(earlyBox:GetText())
		if not n or n < 1 then
			errorText:SetText("Enter how many seconds before the early warning should come.")
			return false
		end
		draft.early = ns.Clamp(math.floor(n + 0.5), 1, ns.MAX_EARLY)
	else
		draft.early = nil
	end
	if warnOn then
		local text = warnBox:GetText()
		local n = tonumber(text)
		if text == "" then
			draft.warn = nil
		elseif not n or n < 1 then
			errorText:SetText("Enter the countdown length in seconds, or leave it empty.")
			return false
		else
			draft.warn = ns.Clamp(math.floor(n + 0.5), 1, ns.MAX_WARN)
		end
	else
		draft.warn = 0
	end
	local countdown = ns.WarnSeconds(draft)
	if draft.early and countdown > 0 and draft.early <= countdown then
		errorText:SetText("The early warning must come before the countdown (more than " .. countdown .. " s).")
		return false
	end
	return true
end

local FIELDS = { "kind", "time", "spellID", "who", "also", "event", "text", "color", "warn", "early", "sound", "target", "tell", "cds" }

local function Save()
	local t = ns.ParseTime(timeBox:GetText())
	if not t then
		errorText:SetText("Invalid time. Use for example 1:25 or 85.")
		return
	end
	t = t - Offset()
	SetTime(t)
	if not ReadWarnings() then return end

	if draft.kind == "cd" then
		if not draft.spellID or not draft.who then
			errorText:SetText("Pick a cooldown in the grid.")
			return
		end
		local ok, reason = ns.Notes.IsAvailable(note, draft.who, draft.spellID, draft.phase, draft.time, editing)
		if not ok then
			errorText:SetText("Not available: " .. reason)
			return
		end
		draft.event, draft.text, draft.color, draft.cds = nil, nil, nil, nil
		if not ns.Notes.IsExternal(draft.spellID) then draft.target = nil end
		if not draft.target then draft.tell = nil end
	elseif draft.kind == "event" then
		local text = eventTextBox:GetText()
		draft.text = (text ~= "") and text or nil
		draft.who = draft.who or "all"
		draft.none = nil
		draft.spellID, draft.color, draft.target, draft.tell = nil, nil, nil, nil
		if draft.event ~= "hold" then draft.cds = nil end
	else
		draft.text = textBox:GetText()
		if draft.text == "" then
			errorText:SetText("Enter a text.")
			return
		end
		draft.who = draft.who or "all"
		draft.none = nil
		draft.spellID, draft.event, draft.target, draft.tell, draft.cds = nil, nil, nil, nil, nil
	end

	local entry
	if editing then
		entry = editing
		for _, key in ipairs(FIELDS) do entry[key] = draft[key] end
		ns.SortEntries(note)
	else
		entry = ns.AddEntry(note, draft)
	end
	win:Hide()
	ns.Editor:SelectEntry(entry)
end

--------------------------------------------------------------------------------
-- Build
--

local function Build()
	local W = ns.W
	win = W.Window("CritReminderNoteDialog", "", 560, 614)
	W.Over(win)
	win:SetFrameStrata("DIALOG")

	modeButtons = {}
	local prev
	for _, m in ipairs(MODES) do
		local b = W.Button(win, m.label, 124, 22, function(self)
			-- Switching kind clears what does not carry over.
			local kind = self.mode == "util" and "cd" or self.mode
			local part = self.mode == "util" and "util" or "cd"
			if draft.kind == "cd" or kind == "cd" then draft.who, draft.also, draft.none = nil, nil, nil end
			if kind == "cd" and (draft.kind ~= "cd" or part ~= section) then draft.spellID, draft.target = nil, nil end
			draft.kind, section = kind, part
			errorText:SetText("")
			RefreshMode()
		end)
		b.mode = m.key
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 16, -32) end
		table.insert(modeButtons, b)
		prev = b
	end

	-- Time: box + slider to scrub and see which cooldowns are free.
	local timeLabel = W.Label(win, "Time in phase:")
	timeLabel:SetPoint("TOPLEFT", 16, -68)
	timeBox = W.EditBox(win, 60, function(text)
		local t = ns.ParseTime(text)
		if t then SetTime(t - Offset()) end
	end)
	timeBox:SetPoint("LEFT", timeLabel, "RIGHT", 10, 0)
	slider = CreateFrame("Slider", nil, win)
	slider:SetOrientation("HORIZONTAL")
	slider:SetSize(330, 16)
	slider:SetPoint("LEFT", timeBox, "RIGHT", 14, 0)
	local sliderBg = slider:CreateTexture(nil, "BACKGROUND")
	sliderBg:SetPoint("LEFT")
	sliderBg:SetPoint("RIGHT")
	sliderBg:SetHeight(6)
	sliderBg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)
	slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
	slider:SetValueStep(1)
	slider:SetObeyStepOnDrag(true)
	slider:EnableMouseWheel(true)
	slider:SetScript("OnValueChanged", function(_, value)
		if not draft then return end
		local t = math.floor(value + 0.5)
		if t ~= draft.time then
			SetTime(t, true)
			timeBox:SetValue(ns.FormatTime(t + Offset()))
		end
	end)
	slider:SetScript("OnMouseWheel", function(self, delta)
		self:SetValue(self:GetValue() + delta * 5)
	end)

	-- Cooldown grid
	cdFrame = CreateFrame("Frame", nil, win)
	cdFrame:SetPoint("TOPLEFT", 16, -98)
	cdFrame:SetSize(528, 300) -- 10 columns (500) plus room for the scroll bar
	cdHint = W.Label(cdFrame, "Healing and raid cooldowns of the players in this note. Grey = still on cooldown at this time.", "GameFontDisableSmall")
	cdHint:SetPoint("TOPLEFT")
	local scroll = CreateFrame("ScrollFrame", nil, cdFrame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 0, -18)
	scroll:SetPoint("BOTTOMRIGHT", -24, 28)
	gridContent = CreateFrame("Frame", nil, scroll)
	gridContent:SetSize(COLUMNS * CELL_W, 10)
	scroll:SetScrollChild(gridContent)
	extHeader = W.Label(gridContent, "Externals (cast on another player)", "GameFontNormal")
	utilHeader = W.Label(gridContent, "Utility", "GameFontNormal")
	-- Target of an external, shown when one is picked.
	extRow = CreateFrame("Frame", nil, cdFrame)
	extRow:SetSize(500, 22)
	extRow:SetPoint("BOTTOMLEFT", 0, 0)
	local onLabel = W.Label(extRow, "On:")
	onLabel:SetPoint("LEFT", 2, 0)
	onButton = W.MenuButton(extRow, 170, function()
		return draft and draft.target and ns.Notes.ShortName(draft.target) or "Nobody (caster decides)"
	end, function(_, root)
		local function isSel(name) return draft.target == name end
		local function set(name)
			draft.target = name
			onButton:Refresh()
		end
		root:CreateRadio("Nobody (caster decides)", function() return draft.target == nil end, function() set(nil) end)
		for _, p in ipairs(note.players or {}) do
			if ns.Notes.ShortName(p.name) ~= ns.Notes.ShortName(draft.who) then
				root:CreateRadio(ns.ClassColored(p.class, ns.Notes.ShortName(p.name)), isSel, set, p.name)
			end
		end
	end)
	onButton:SetPoint("LEFT", onLabel, "RIGHT", 8, 0)
	tellCheck = W.Checkbox(extRow, "Tell the target (\"... from Name\")", function()
		return draft ~= nil and draft.tell ~= false
	end, function(v)
		if v then draft.tell = nil else draft.tell = false end
	end)
	tellCheck:SetPoint("LEFT", onButton, "RIGHT", 14, 0)
	-- Shown instead of the grid when there is nothing to pick from.
	noRoster = CreateFrame("Frame", nil, cdFrame)
	noRoster:SetPoint("TOPLEFT", 4, -30)
	noRoster:SetSize(480, 60)
	noRosterText = W.Label(noRoster, "This note has no players yet, or none of them has a planned cooldown.", "GameFontDisable")
	noRosterText:SetPoint("TOPLEFT")
	local openRoster = W.Button(noRoster, "Players...", 120, 22, function() ns.Roster:Open(note) end)
	openRoster:SetPoint("TOPLEFT", noRosterText, "BOTTOMLEFT", 0, -8)

	-- Raid event
	eventFrame = CreateFrame("Frame", nil, win)
	eventFrame:SetPoint("TOPLEFT", 16, -104)
	eventFrame:SetSize(508, 200)
	eventButtons = {}
	prev = nil
	for _, e in ipairs(ns.Notes.EVENTS) do
		local b = W.Button(eventFrame, e.label, 124, 22, function(self)
			draft.event = self.event
			RefreshEvents()
		end)
		b.event = e.key
		-- Four in a row; the rest (Healthstone, Health potion) on a second row.
		if #eventButtons == 4 then
			b:SetPoint("TOPLEFT", eventButtons[1], "BOTTOMLEFT", 0, -4)
		elseif prev then
			b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
		else
			b:SetPoint("TOPLEFT")
		end
		if e.fixed then
			ns.Editor.Tip(b, e.label, "Healing and nothing else: every player is shown their " .. (e.key == "potion" and "health potion" or "healthstone")
				.. ". The choice is fixed: a player's own order does not apply. If it is used they are shown the "
				.. (e.key == "potion" and "healthstone" or "health potion") .. " instead, and if both are used the first of their defensives that is ready. A player's health potions are the potions in their Defensive list.")
		end
		if e.key == "hold" then
			ns.Editor.Tip(b, "Don't use ... CDs", "Text only: tells the raid not to use cooldowns of this length now. Choose 1.5, 2 or 3 minutes below. It never stops or chooses a spell.")
		end
		table.insert(eventButtons, b)
		prev = b
	end
	local forLabel = W.Label(eventFrame, "For:")
	forLabel:SetPoint("TOPLEFT", eventButtons[5] or eventButtons[1], "BOTTOMLEFT", 0, -16)
	targetButton = W.MenuButton(eventFrame, 300, function()
		if not draft then return "" end
		return draft.none and "Nobody yet: tick who" or ns.Notes.WhoLabel(draft)
	end, function(owner, root) TargetMenu(targetButton)(owner, root) end)
	targetButton:SetPoint("LEFT", forLabel, "RIGHT", 10, 0)
	win.targetButton = targetButton
	ns.Editor.Tip(targetButton, "For", "Who is shown this. Tick as many as you like: roles and players together, such as Healers and one more player. Everyone is alone: untick it to choose others. A player who is covered twice is shown it once.")
	local evTextLabel = W.Label(eventFrame, "Custom text (optional):")
	evTextLabel:SetPoint("TOPLEFT", forLabel, "BOTTOMLEFT", 0, -18)
	eventTextBox = W.EditBox(eventFrame, 300)
	eventTextBox:SetPoint("LEFT", evTextLabel, "RIGHT", 10, 0)
	-- "Don't use": which cooldowns, by length.
	holdRow = CreateFrame("Frame", nil, eventFrame)
	holdRow:SetPoint("TOPLEFT", evTextLabel, "BOTTOMLEFT", 0, -12)
	holdRow:SetSize(500, 22)
	local holdLabel = W.Label(holdRow, "Cooldowns to keep:")
	holdLabel:SetPoint("LEFT")
	holdRow.buttons = {}
	local last = holdLabel
	for _, seconds in ipairs(ns.Notes.HOLD_LENGTHS) do
		local b = W.Button(holdRow, ns.Notes.HoldLabel({ cds = seconds }):match("use (.-) CDs"), 64, 22, function(self)
			draft.cds = self.seconds ~= 120 and self.seconds or nil
			RefreshEvents()
		end)
		b.seconds = seconds
		b:SetPoint("LEFT", last, "RIGHT", last == holdLabel and 10 or 4, 0)
		table.insert(holdRow.buttons, b)
		last = b
	end
	local evHint = W.Label(eventFrame, "Defensive, Big defensive and Use CDs show each player's own spell (their Cooldowns tab). A player's automatically tracked spells that would not be back in time are saved for a Use CDs.\nHealthstone and Health potion are fixed: that item, then the other one, then the player's defensives.\n\"Don't use ... CDs\" is text only, from 5 s before, for about 10 s.", "GameFontDisableSmall")
	evHint:SetPoint("TOPLEFT", evTextLabel, "BOTTOMLEFT", 0, -46)
	evHint:SetWidth(500)

	-- Text
	textFrame = CreateFrame("Frame", nil, win)
	textFrame:SetPoint("TOPLEFT", 16, -104)
	textFrame:SetSize(508, 200)
	local tLabel = W.Label(textFrame, "Text to show:")
	tLabel:SetPoint("TOPLEFT")
	textBox = W.EditBox(textFrame, 380)
	textBox:SetPoint("LEFT", tLabel, "RIGHT", 10, 0)
	local tFor = W.Label(textFrame, "For:")
	tFor:SetPoint("TOPLEFT", tLabel, "BOTTOMLEFT", 0, -18)
	textTargetButton = W.MenuButton(textFrame, 300, function()
		if not draft then return "" end
		return draft.none and "Nobody yet: tick who" or ns.Notes.WhoLabel(draft)
	end, function(owner, root) TargetMenu(textTargetButton)(owner, root) end)
	textTargetButton:SetPoint("LEFT", tFor, "RIGHT", 10, 0)
	win.textTargetButton = textTargetButton
	ns.Editor.Tip(textTargetButton, "For", "Who is shown this text. Tick as many as you like: roles and players together. Everyone is alone: untick it to choose others.")
	colorSwatch = W.ColorSwatch(textFrame, "Text color", function()
		if not draft then return nil end
		draft.color = draft.color or { 1, 1, 1 }
		return draft.color
	end)
	colorSwatch:SetPoint("TOPLEFT", tFor, "BOTTOMLEFT", 0, -16)

	-- Warnings (same meaning as for own timelines)
	local function WarnRow(labelText, hintText, getOn, setOn, anchorTo, yOffset)
		local row = CreateFrame("Frame", nil, win)
		row:SetSize(500, 24)
		row:SetPoint("TOPLEFT", anchorTo, "BOTTOMLEFT", 0, yOffset)
		local check = W.Checkbox(row, labelText, getOn, function(v) setOn(v) errorText:SetText("") end)
		check:SetPoint("LEFT")
		local box = W.EditBox(row, 36)
		box:SetPoint("LEFT", check, "LEFT", 150, 0)
		local hint = W.Label(row, hintText, "GameFontDisableSmall")
		hint:SetPoint("LEFT", box, "RIGHT", 8, 0)
		return check, box, row
	end
	local earlyRow, warnRow
	earlyCheck, earlyBox, earlyRow = WarnRow("Early warning", "s before - says \"Name in 10\"",
		function() return earlyOn end, function(v) earlyOn = v end, cdFrame, -12)
	warnCheck, warnBox, warnRow = WarnRow("Countdown", "s before - counts down (empty = default)",
		function() return warnOn end, function(v) warnOn = v end, earlyRow, -2)
	warnRows = { earlyRow, warnRow }

	errorText = W.Label(win, "", "GameFontRedSmall")
	errorText:SetPoint("BOTTOMLEFT", 18, 58)
	errorText:SetWidth(500)

	W.Footer(win)
	saveButton = W.Button(win, "Add", 110, 24, Save, "primary")
	saveButton:SetPoint("BOTTOMRIGHT", -16, 14)
	local cancel = W.Button(win, "Cancel", 90, 24, function() win:Hide() end)
	cancel:SetPoint("RIGHT", saveButton, "LEFT", -6, 0)

	-- Handles for the UI smoke test.
	win.timeBox, win.textBox, win.eventTextBox, win.cells = timeBox, textBox, eventTextBox, cells
	win.extRow, win.onButton, win.tellCheck = extRow, onButton, tellCheck
	win.modeButtons, win.utilHeader, win.extHeader = modeButtons, utilHeader, extHeader
end

--------------------------------------------------------------------------------
-- Public
--

--- Open for a new entry of `kind` ("cd", "util" = a cooldown entry picked among the
--- externals and utility spells, "event", "text") in `tl`, or to edit `entry`.
function Dialog:Open(tl, kind, entry, defaultTime)
	if not win then Build() end
	note, editing = tl, entry
	if entry then
		draft = {}
		for k, v in pairs(entry) do draft[k] = v end
		if entry.color then draft.color = { entry.color[1], entry.color[2], entry.color[3] } end
		section = (entry.kind == "cd" and ns.Notes.IsSupport(entry.spellID)) and "util" or "cd"
	else
		section = kind == "util" and "util" or "cd"
		draft = { kind = kind == "util" and "cd" or kind, time = defaultTime or 30, phase = ns.Editor:GetPhase(tl) }
	end
	local phaseName = #ns.GetPhases(note) > 1 and (" - phase " .. (draft.phase or 1)) or ""
	win.title:SetText((entry and "Edit raid note entry" or "New raid note entry") .. " - " .. note.name .. phaseName)
	saveButton:SetText(entry and "Save" or "Add")
	errorText:SetText("")
	slider:SetMinMaxValues(0, ns.PhaseLength(note, draft.phase))
	slider:SetValue(draft.time)
	timeBox:SetValue(ns.FormatTime(draft.time + Offset()))
	earlyOn = ns.EarlySeconds(draft) > 0
	earlyBox:SetValue(tostring(draft.early or 10))
	earlyCheck:Refresh()
	warnOn = draft.warn ~= 0
	warnBox:SetValue((draft.warn and draft.warn > 0) and tostring(draft.warn) or "")
	warnCheck:Refresh()
	win:Show()
	RefreshMode()
end

ns:OnInit(function()
	-- Players were added to or removed from the note while the dialog is open.
	ns:Listen("NOTE_PLAYERS_CHANGED", function(changed)
		if win and win:IsShown() and changed == note and draft.kind == "cd" then BuildGrid() end
	end)
	-- The note was deleted or replaced by an update: the entry being edited is gone.
	ns:Listen("TIMELINES_CHANGED", function()
		if not win or not win:IsShown() then return end
		local stillThere = ns.GetTimelineById(note.id) == note
		if stillThere and editing then
			stillThere = false
			for _, e in ipairs(note.entries) do
				if e == editing then stillThere = true end
			end
		end
		if not stillThere then win:Hide() end
	end)
end)
