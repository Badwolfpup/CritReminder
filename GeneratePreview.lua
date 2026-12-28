-- The preview of a generated note (GenerateTab.lua): a wide window with the plan on a
-- timeline that can only be looked at (a row per player, the boss's casts and the windows
-- of damage above), and Close, Export and Save under it. The note is changed after it is
-- saved, under Raid Note.
local _, ns = ...

local Preview = {}
ns.GeneratePreview = Preview

local WIDTH = 1200
local LABEL_W = 140
local TRACK_W = WIDTH - LABEL_W - 40
local ZOOMS = { 1, 2, 4, 8 } -- minutes in view, a button each (saved in db.generate.zoom)
local PAGE = 240 -- seconds in view
local PX = TRACK_W / PAGE -- pixels per second
local RULER = { [60] = 10, [120] = 15, [240] = 30, [480] = 60 } -- seconds between the clock's labels
local STEP = 60 -- the buttons move this many seconds
local ROW_H = 24
local ICON = 20
local TOP = 44

local win
local pools = {}
local state -- { note, uses, data, rows = { player names }, offset, length }

--- A frame of `kind` from the pool, made by `make` the first time.
local function Take(kind, make)
	local pool = pools[kind]
	if not pool then
		pool = { used = 0 }
		pools[kind] = pool
	end
	pool.used = pool.used + 1
	local item = pool[pool.used]
	if not item then
		item = make()
		pool[pool.used] = item
	end
	item:Show()
	return item
end

local function Release()
	for _, pool in pairs(pools) do
		for i = 1, #pool do pool[i]:Hide() end
		pool.used = 0
	end
end

local function TipScripts(frame)
	frame:SetScript("OnEnter", function(self)
		if not self.tipTitle then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(self.tipTitle, 1, 1, 1)
		if self.tipBody then
			GameTooltip:AddLine(self.tipBody, ns.W.C.muted[1], ns.W.C.muted[2], ns.W.C.muted[3], true)
		end
		GameTooltip:Show()
	end)
	frame:SetScript("OnLeave", GameTooltip_Hide)
end

local function Icon()
	return Take("icon", function()
		local button = ns.W.IconButton(win.track, ICON)
		TipScripts(button)
		return button
	end)
end

local function Bar()
	return Take("bar", function()
		local bar = CreateFrame("Frame", nil, win.track)
		bar.fill = bar:CreateTexture(nil, "BACKGROUND")
		bar.fill:SetAllPoints()
		bar:EnableMouse(true)
		TipScripts(bar)
		return bar
	end)
end

--- A see-through band behind the rows (cannot be pointed at).
local function Band()
	return Take("band", function()
		local band = CreateFrame("Frame", nil, win.track)
		band:SetFrameLevel(win.track:GetFrameLevel())
		band.fill = band:CreateTexture(nil, "BACKGROUND")
		band.fill:SetAllPoints()
		return band
	end)
end

local function Text(template)
	return Take("text" .. (template or ""), function()
		local holder = CreateFrame("Frame", nil, win.track)
		holder:SetSize(10, 10)
		holder.text = ns.W.Label(holder, "", template or "GameFontDisableSmall")
		holder.text:SetPoint("LEFT")
		return holder
	end)
end

--- Where a second of the fight is on the track, or nil when it is out of view.
local function X(at)
	local x = (at - state.offset) * PX
	if x < 0 or x > TRACK_W - ICON then return nil end
	return x
end

local function Draw()
	Release()
	local W = ns.W
	local note, data = state.note, state.data
	local phases = ns.GetPhases(note)
	local y = 0

	-- The clock, and where each phase begins.
	local every = RULER[PAGE] or 30
	for at = math.ceil(state.offset / every) * every, state.offset + PAGE, every do
		local x = X(at)
		if x then
			local label = Text()
			label:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, 0)
			label.text:SetText(ns.FormatTime(at))
		end
	end
	for i = 2, #phases do
		local x = X(ns.PhaseStart(note, i))
		if x then
			local line = Bar()
			line:SetSize(1, state.height - 14)
			line:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -14)
			line.fill:SetColorTexture(W.C.accent[1], W.C.accent[2], W.C.accent[3], 0.6)
			line.tipTitle, line.tipBody = phases[i].name, "Begins about " .. ns.FormatTime(ns.PhaseStart(note, i))
		end
	end
	y = y + 16

	-- The boss's casts.
	for i = 1, #phases do
		for _, ability in ipairs(ns.BossAbilities(note, i)) do
			local at = (#phases > 1 and ns.PhaseStart(note, i) or 0) + ability.time
			local x = X(at)
			if x then
				local icon = Icon()
				icon:SetSize(ICON - 4, ICON - 4)
				icon:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -y - 2)
				icon.icon:SetTexture(C_Spell.GetSpellTexture(ability.spellID) or ns.QUESTION_ICON)
				icon.tipTitle = ability.name
				icon.tipBody = ns.FormatTime(at) .. (ability.source and ("  " .. ability.source) or "")
			end
		end
	end
	y = y + ROW_H

	-- The windows of damage, and with them the raid events.
	local starts, total = {}, 0
	for i, curve in ipairs(data.curve) do
		starts[i] = #phases == #data.curve and ns.PhaseStart(note, i) or total
		total = total + curve.length
	end
	for _, w in ipairs(data.windows) do
		local from, to = starts[w.phase] + w.start, starts[w.phase] + w.stop
		local x = X(from)
		if x then
			local bar = Bar()
			bar:SetSize(math.max(4, math.min((to - from) * PX, TRACK_W - x)), ROW_H - 6)
			bar:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -y - 3)
			local extreme = w.level == "extreme"
			local colour = extreme and W.C.danger or W.C.gold
			bar.fill:SetColorTexture(colour[1], colour[2], colour[3], 0.8)
			-- The same window as a faint band down over every row, so it is plain which
			-- cooldowns and calls fall inside it.
			local band = Band()
			band:SetSize(bar:GetWidth(), state.height - y - ROW_H)
			band:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -y - ROW_H)
			band.fill:SetColorTexture(colour[1], colour[2], colour[3], 0.13)
			bar.tipTitle = (extreme and "Extreme damage begins " or "Large damage begins ") .. ns.FormatTime(from)
			bar.tipBody = string.format("Damage the whole raid takes and cannot avoid: about %.1f health bars per player in four seconds. Raid event for everyone: %s. Healers in the logged kills use about %d healing cooldowns here.",
				w.bars, extreme and "Big defensive" or "Defensive", w.count)
		end
	end
	y = y + ROW_H

	-- A row per player with a cooldown in the plan.
	local rowOf = {}
	for i, name in ipairs(state.rows) do rowOf[name] = i end
	for _, use in ipairs(state.uses) do
		local x = X(use.shown)
		if x and rowOf[use.name] then
			local icon = Icon()
			icon:SetSize(ICON, ICON)
			icon:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -y - (rowOf[use.name] - 1) * ROW_H - 2)
			icon.icon:SetTexture(C_Spell.GetSpellTexture(use.spellID) or ns.QUESTION_ICON)
			local cooldown = ns.GameData.cooldowns[use.spellID]
			icon.tipTitle = (cooldown and cooldown.name or ("Spell " .. use.spellID)) .. "  " .. ns.FormatTime(use.shown)
			icon.tipBody = ns.Notes.ShortName(use.name)
				.. (use.group and (", for group " .. use.group) or "")
				.. (use.between and ". Between the windows of damage: it is back in time for its next planned use." or ".")
		end
	end

	-- Last row: the raid events of the note, where everyone is told to use a defensive.
	local eventY = y + #state.rows * ROW_H
	for _, entry in ipairs(note.entries) do
		if entry.kind == "event" then
			local at = ns.AbsoluteTime(note, entry)
			local x = X(at)
			if x then
				local big = entry.event == "big"
				local colour = big and W.C.callBig or W.C.callDefensive
				local bar = Bar()
				bar:SetSize(8, ROW_H - 6)
				bar:SetPoint("TOPLEFT", win.track, "TOPLEFT", x, -eventY - 3)
				bar.fill:SetColorTexture(colour[1], colour[2], colour[3], 1)
				local event = ns.Notes.GetEvent(entry.event)
				bar.tipTitle = (event and event.label or entry.event) .. "  " .. ns.FormatTime(at)
				bar.tipBody = "Raid event for " .. ns.Notes.TargetLabel(entry.who or "all"):lower()
					.. ((entry.who or "all") == "all" and (big or entry.event == "defensive") and " (not shown to tanks)" or "")
					.. ": each player is shown their own defensive."
				local label = Text("GameFontHighlightSmall")
				label:SetPoint("TOPLEFT", win.track, "TOPLEFT", x + 11, -eventY - 6)
				label.text:SetText(big and "Big" or (entry.event == "defensive" and "Def" or (event and event.label or "")))
			end
		end
	end

	local last = math.min(state.offset + PAGE, state.length)
	win.position:SetText(ns.FormatTime(state.offset) .. " to " .. ns.FormatTime(last) .. " of " .. ns.FormatTime(state.length))
	win.back:SetEnabled(state.offset > 0)
	win.forward:SetEnabled(state.offset + PAGE < state.length)
end

local function Move(seconds)
	local most = math.max(0, math.ceil((state.length - PAGE) / STEP) * STEP)
	state.offset = ns.Clamp(state.offset + seconds, 0, most)
	Draw()
end

--- How much of the fight is in view: 1, 2, 4 or 8 minutes.
local function Zoom(minutes)
	PAGE = minutes * 60
	PX = TRACK_W / PAGE
	ns.db.generate = ns.db.generate or {}
	ns.db.generate.zoom = minutes
	for _, button in ipairs(win.zooms) do button:SetSelected(button.minutes == minutes) end
	if state then Move(0) end
end

local function Build()
	local W = ns.W
	win = W.Window("CritReminderGeneratePreview", "Generated note", WIDTH, 300)
	W.Over(win)
	win:SetFrameStrata("DIALOG")
	win.info = W.Label(win, "", "GameFontDisableSmall")
	win.info:SetPoint("TOPLEFT", 14, -TOP + 8)
	win.info:SetJustifyH("LEFT")
	-- On the line over the plan: under it the buttons take the whole width.
	win.legend = W.Label(win, "Red: extreme damage, Big defensive. Gold: large damage, Defensive.", "GameFontDisableSmall")
	win.legend:SetPoint("TOPRIGHT", -14, -TOP + 8)
	win.info:SetPoint("RIGHT", win.legend, "LEFT", -16, 0)

	win.labels = CreateFrame("Frame", nil, win)
	win.labels:SetPoint("TOPLEFT", 14, -TOP - 14)
	win.labels:SetSize(LABEL_W, 10)
	win.track = CreateFrame("Frame", nil, win)
	win.track:SetPoint("TOPLEFT", 14 + LABEL_W, -TOP - 14)
	win.track:SetSize(TRACK_W, 10)
	W.Fill(win.track, W.C.field)
	win.names = {}

	W.Footer(win, 46)
	win.back = W.Button(win, "< 1 min", 80, 22, function() Move(-STEP) end)
	win.back:SetPoint("BOTTOMLEFT", 14, 12)
	win.forward = W.Button(win, "1 min >", 80, 22, function() Move(STEP) end)
	win.forward:SetPoint("LEFT", win.back, "RIGHT", 6, 0)
	win.position = W.Label(win, "", "GameFontHighlightSmall")
	win.position:SetPoint("LEFT", win.forward, "RIGHT", 12, 0)
	win.position:SetWidth(150)
	local show = W.Label(win, "Show:", "GameFontDisableSmall")
	show:SetPoint("LEFT", win.position, "RIGHT", 10, 0)
	win.zooms = {}
	for i, minutes in ipairs(ZOOMS) do
		local button = W.Button(win, minutes .. " min", 52, 22, function() Zoom(minutes) end)
		button.minutes = minutes
		button:SetPoint("LEFT", i == 1 and show or win.zooms[i - 1], "RIGHT", i == 1 and 6 or 4, 0)
		ns.Editor.Tip(button, "Show " .. minutes .. " min", "How much of the fight is in view at once. Fewer minutes spread the icons out.")
		win.zooms[i] = button
	end

	win.save = W.Button(win, "Save as raid note...", 150, 22, function()
		ns.ImportExport.ShowGenerated(state.note, function() win:Hide() end)
	end, "primary")
	win.save:SetPoint("BOTTOMRIGHT", -14, 12)
	ns.Editor.Tip(win.save, "Save as raid note", "Asks for a name and whether it becomes a new raid note or replaces one of your saved notes for this boss. It opens under Raid Note, where you change it and send it.")
	win.export = W.Button(win, "Export...", 90, 22, function()
		ns.ImportExport.ShowExport(state.note, ns.ImportExport.ExportPlanner(state.note),
			"The plan as raid planners read it. Press Copy or Ctrl+C. Close brings you back to the preview.")
	end)
	win.export:SetPoint("RIGHT", win.save, "LEFT", -6, 0)
	ns.Editor.Tip(win.export, "Export", "The whole plan as text, row by row, in the format raid planners and raid note addons read. The preview stays open behind it.")
	local close = W.Button(win, "Close", 80, 22, function() win:Hide() end)
	close:SetPoint("RIGHT", win.export, "LEFT", -6, 0)
	win:EnableMouseWheel(true)
	win:SetScript("OnMouseWheel", function(_, delta) Move(delta > 0 and -STEP or STEP) end)
end

--- Shows the plan. note: the unsaved raid note; uses: what Generate.Note returned with it.
function Preview.Show(note, uses, groupCount)
	if not win then Build() end
	local W = ns.W
	local data = ns.Generate.Data(note.encounterID, note.difficultyID)
	-- The rows: healers first, then the others, each by name.
	local names, seen, role = {}, {}, {}
	for _, player in ipairs(note.players or {}) do role[player.name] = player end
	for _, use in ipairs(uses) do
		if not seen[use.name] then
			seen[use.name] = true
			table.insert(names, use.name)
		end
	end
	table.sort(names, function(a, b)
		local ha, hb = role[a] and role[a].role == "HEALER", role[b] and role[b].role == "HEALER"
		if ha ~= hb then return ha end
		return a < b
	end)
	-- Times as the saved note will have them.
	local shown = {}
	for _, use in ipairs(uses) do
		local copy = { name = use.name, spellID = use.spellID, group = use.group, between = use.between }
		copy.shown = ns.AbsoluteTime(note, { phase = #ns.GetPhases(note) > 1 and use.phase or 1,
			time = #ns.GetPhases(note) > 1 and use.time or use.at })
		table.insert(shown, copy)
	end
	local length = 0
	for i = 1, #ns.GetPhases(note) do length = ns.PhaseStart(note, i) + ns.GetPhases(note)[i].length end
	state = { note = note, uses = shown, data = data, rows = names, offset = 0, length = length }
	state.height = 16 + ROW_H * (3 + #names)

	local fixed = { "Time", "Boss", "Damage" }
	for i = 1, math.max(#win.names, #names + 4) do
		local label = win.names[i]
		if not label then
			label = W.Label(win.labels, "")
			label:SetWidth(LABEL_W - 6)
			label:SetWordWrap(false)
			win.names[i] = label
		end
		local name = names[i - 3]
		label:SetShown(i <= #names + 4)
		label:ClearAllPoints()
		label:SetPoint("TOPLEFT", 0, i == 1 and 0 or -(16 + (i - 2) * ROW_H + 5))
		if i <= 3 then
			label:SetText(fixed[i])
			label:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
		elseif i == #names + 4 then
			label:SetText("Defensives")
			label:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
		elseif name then
			label:SetTextColor(W.C.text[1], W.C.text[2], W.C.text[3])
			label:SetText(role[name] and ns.ClassColored(role[name].class, ns.Notes.ShortName(name)) or ns.Notes.ShortName(name))
		end
	end
	win.track:SetHeight(state.height)
	win:SetHeight(TOP + 14 + state.height + 60)
	win.title:SetText("Generated note: " .. note.name)
	local events = 0
	for _, entry in ipairs(note.entries) do
		if entry.kind == "event" then events = events + 1 end
	end
	win.info:SetText(string.format("%d cooldowns of %d players and %d raid events.%s Nothing is saved yet.", #uses, #names, events,
		(groupCount or 1) > 1 and (" Planned for " .. groupCount .. " groups while the raid is split.") or ""))
	win:Show()
	local zoom = ns.db.generate and ns.db.generate.zoom
	Zoom((zoom == 1 or zoom == 2 or zoom == 8) and zoom or 4)
end

function Preview.IsShown() return win ~= nil and win:IsShown() end
