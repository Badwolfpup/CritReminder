-- Two small windows opened from a raid note's buttons:
--   Authors...       who may change and send the note (ns.Notes.IsAuthor): any author
--                    ticks co-authors for this note; the owner also for every note
--                    they make.
--   Defensives...    every window of the boss's big damage (ns.Notes.DamageCalls), ticked
--                    when the note has a Defensive / Big defensive in it: tick to add,
--                    untick to remove.
local _, ns = ...

local Authors = {}
ns.Authors = Authors
local AddDefensives = {}
ns.AddDefensives = AddDefensives

--------------------------------------------------------------------------------
-- Authors

local ROW_H = 24
local win, content, note
local rows = {}

--- Everyone who can be ticked: the note's co-authors and the ones on all notes first,
--- then the players of the note, of the active raid roster and of the group. { name, class }.
function Authors.Candidates(forNote)
	local list, seen = {}, {}
	local function Add(name, class)
		local short = ns.Notes.ShortName(name)
		if not short or short == "" or seen[short] then return end
		if forNote.author and short == ns.Notes.ShortName(forNote.author) then return end -- the owner
		seen[short] = true
		table.insert(list, { name = short, class = class })
	end
	local known = {}
	for _, source in ipairs({ forNote.players or {}, ns.Roster.Players(), ns.Roster.GroupPlayers() }) do
		for _, p in ipairs(source) do known[ns.Notes.ShortName(p.name) or ""] = p.class end
	end
	for _, name in ipairs(forNote.authors or {}) do Add(name, known[ns.Notes.ShortName(name)]) end
	for _, name in ipairs(ns.Notes.AlwaysAuthors()) do Add(name, known[ns.Notes.ShortName(name)]) end
	for _, source in ipairs({ forNote.players or {}, ns.Roster.Players(), ns.Roster.GroupPlayers() }) do
		for _, p in ipairs(source) do Add(p.name, p.class) end
	end
	return list
end

local function Changed()
	ns:Send("TIMELINES_CHANGED")
	Authors:Refresh()
end

local function Row(index)
	local W = ns.W
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, content)
	row:SetSize(400, ROW_H)
	row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_H)
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", 4, 0)
	row.name:SetWidth(150)
	row.name:SetWordWrap(false)
	row.one = W.Checkbox(row, "This note", function()
		return row.player ~= nil and ns.Notes.IsAuthor(note, row.player)
	end, function(value)
		ns.Notes.SetCoAuthor(note, row.player, value)
		Changed()
	end)
	row.one:SetPoint("LEFT", 160, 0)
	row.all = W.Checkbox(row, "All my notes", function()
		return row.player ~= nil and ns.Notes.IsAlwaysAuthor(row.player)
	end, function(value)
		ns.Notes.SetAlwaysAuthor(row.player, value)
		Changed()
	end)
	row.all:SetPoint("LEFT", 270, 0)
	rows[index] = row
	return row
end

function Authors:Refresh()
	if not win or not win:IsShown() or not note then return end
	local owner = ns.Notes.IsOwner(note)
	local author = ns.Notes.IsAuthor(note)
	win.title:SetText("Authors - " .. note.name)
	win.info:SetText("Only its authors can change and send a raid note. Owner: "
		.. (note.author and ns.Notes.ShortName(note.author) or "nobody yet (it is anyone's)") .. "."
		.. (owner and " Tick who else may: for this note, or for every note you make (those cannot be unticked per note)."
			or (author and " As an author you can tick who else may, for this note."
			or " Only its authors can change this list.")))
	local list = Authors.Candidates(note)
	for index = 1, math.max(#list, #rows) do
		local row = Row(index)
		local player = list[index]
		row.player = player and player.name or nil
		row:SetShown(player ~= nil)
		if player then
			row.name:SetText(player.class and ns.ClassColored(player.class, player.name) or player.name)
			local always = ns.Notes.IsAlwaysAuthor(player.name)
			row.one:Refresh()
			row.all:Refresh()
			-- On all notes: the box for this note is ticked and cannot be unticked.
			always = always and owner
			row.one:SetEnabled(author and not always)
			row.one:SetAlpha((author and not always) and 1 or 0.5)
			row.all:SetShown(owner or ns.Notes.IsAlwaysAuthor(player.name))
			row.all:SetEnabled(owner)
			row.all:SetAlpha(owner and 1 or 0.5)
		end
	end
	content:SetHeight(math.max(10, #list * ROW_H))
	win.add:SetShown(author)
	win.addBox:SetShown(author)
	win.addLabel:SetShown(author)
	win.empty:SetShown(#list == 0)
end

function Authors:Open(forNote)
	local W = ns.W
	note = forNote
	if not win then
		win = W.Window("CritReminderAuthors", "Authors", 460, 500)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		win.info = W.Label(win, "", "GameFontDisableSmall")
		win.info:SetPoint("TOPLEFT", 16, -36)
		win.info:SetWidth(428)
		win.info:SetJustifyH("LEFT")
		local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 16, -92)
		scroll:SetPoint("BOTTOMRIGHT", -32, 52)
		content = CreateFrame("Frame", nil, scroll)
		content:SetSize(400, 10)
		scroll:SetScrollChild(content)
		win.empty = W.Label(win, "Nobody to choose from yet: add players to a raid roster, or type a name below.", "GameFontDisable")
		win.empty:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)
		win.empty:SetWidth(400)
		win.empty:SetJustifyH("LEFT")
		W.Footer(win)
		win.addLabel = W.Label(win, "Someone else:", "GameFontNormalSmall")
		win.addLabel:SetPoint("BOTTOMLEFT", 16, 20)
		win.addBox = W.EditBox(win, 140)
		win.addBox:SetPoint("LEFT", win.addLabel, "RIGHT", 8, 0)
		win.add = W.Button(win, "Add to this note", 120, 22, function()
			local name = win.addBox:GetText()
			if name and name:match("%S") then
				ns.Notes.SetCoAuthor(note, (name:gsub("%s", "")), true)
				win.addBox:SetValue("")
				Changed()
			end
		end)
		win.add:SetPoint("LEFT", win.addBox, "RIGHT", 6, 0)
		local close = W.Button(win, "Close", 80, 22, function() win:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
		Authors.win = win
	end
	win:Show()
	Authors:Refresh()
end

--------------------------------------------------------------------------------
-- Add defensives

local MAX_CALLS = 16
local box

--- Every window of big damage of the note's boss, ticked when the note has a Defensive or
--- Big defensive for everyone in it. A tick adds the call, taking one away removes it.
function AddDefensives:Refresh()
	local calls = ns.Notes.DamageCalls(box.note, true)
	while #calls > MAX_CALLS do table.remove(calls) end
	box.calls = calls
	for index, check in ipairs(box.checks) do
		local call = calls[index]
		check:SetShown(call ~= nil)
		if call then
			call.add = #call.covered > 0
			check.label:SetText(ns.Notes.DamageCallLabel(box.note, call, true))
			check:SetHitRectInsets(0, -(check.label:GetStringWidth() + 8), 0, 0)
			check:Refresh()
		end
	end
	box.info:SetText(#calls > 0 and "The boss's big damage. A ticked one has a Defensive or Big defensive for everyone in this note, at the start of the damage. Tick to add one, untick to take it away:"
		or "There is no damage data for this boss and difficulty yet.")
	box.action:SetEnabled(#calls > 0)
	box:SetHeight(150 + #calls * 22)
end

function AddDefensives:Open(forNote)
	local W = ns.W
	if not box then
		box = W.Window("CritReminderAddDefensives", "Defensives for the boss's damage", 640, 150)
		W.Over(box)
		box:SetFrameStrata("DIALOG")
		box.info = W.Label(box, "", "GameFontNormalSmall")
		box.info:SetPoint("TOPLEFT", 16, -38)
		box.info:SetWidth(608)
		box.info:SetJustifyH("LEFT")
		box.checks, box.calls = {}, {}
		for index = 1, MAX_CALLS do
			local check
			check = W.Checkbox(box, "", function()
				return box.calls[index] ~= nil and box.calls[index].add
			end, function(value)
				if box.calls[index] then box.calls[index].add = value end
			end)
			check:SetPoint("TOPLEFT", 16, -72 - (index - 1) * 22)
			box.checks[index] = check
		end
		W.Footer(box)
		box.action = W.Button(box, "Apply", 100, 22, function()
			if ns.Notes.Locked(box.note) then return end
			local added, removed = 0, 0
			for _, call in ipairs(box.calls) do
				if call.add and #call.covered == 0 then
					local entry = ns.Notes.AddDamageCall(box.note, call)
					entry.id = ns.NewId()
					added = added + 1
				elseif not call.add then
					for _, entry in ipairs(call.covered) do
						ns.RemoveEntry(box.note, entry)
						removed = removed + 1
					end
				end
			end
			ns.SortEntries(box.note)
			box:Hide()
			if added + removed > 0 then
				ns.Print(string.format("\"%s\": %d defensive %s added, %d removed. Send the note again to update it for the raid.",
					box.note.name, added, added == 1 and "call" or "calls", removed))
				ns:Send("TIMELINES_CHANGED")
			end
		end, "primary")
		box.action:SetPoint("BOTTOMRIGHT", -16, 14)
		local close = W.Button(box, "Close", 80, 22, function() box:Hide() end)
		close:SetPoint("RIGHT", box.action, "LEFT", -6, 0)
		AddDefensives.box = box
	end
	box.note = forNote
	box:Show()
	AddDefensives:Refresh()
end

-- Setup talents: every planned cooldown of a note that a talent shortens, per player, in
-- one window. Opened from the import's second step and from "Players...".
local TalentSetup = {}
ns.TalentSetup = TalentSetup
local setup, setupContent
local setupHeads, setupChecks = {}, {}
TalentSetup.checks = setupChecks

function TalentSetup:Refresh()
	local W = ns.W
	local note = setup.note
	local rows = ns.Notes.TalentRows(note)
	setup.rows = rows
	for _, head in ipairs(setupHeads) do head:Hide() end
	for _, check in ipairs(setupChecks) do check:Hide() end
	local y, used = 0, 0
	for index, row in ipairs(rows) do
		local head = setupHeads[index]
		if not head then
			head = W.Label(setupContent, "", "GameFontNormal")
			head:SetTextColor(W.C.gold[1], W.C.gold[2], W.C.gold[3])
			setupHeads[index] = head
		end
		head:SetText(string.format("%s - %s  %s", ns.Notes.ShortName(row.player.name), row.data.name,
			ns.FormatTime(ns.Notes.CooldownLength(row.player, row.spellID))))
		head:ClearAllPoints()
		head:SetPoint("TOPLEFT", 0, -y)
		head:Show()
		y = y + 20
		for _, talent in ipairs(row.talents) do
			used = used + 1
			local check = setupChecks[used]
			if not check then
				check = W.Checkbox(setupContent, "", function()
					return check ~= nil and check.row ~= nil and ns.Notes.TalentTaken(check.row.player, check.row.spellID, check.talent)
				end, function(value)
					ns.Notes.SetTalentTaken(check.row.player, check.row.spellID, check.talent.spellID, value)
					setup.saved:SetText("")
					TalentSetup:Refresh()
					if setup.onChange then setup.onChange() end
				end)
				setupChecks[used] = check
			end
			check.row, check.talent = row, talent
			check.label:SetText(string.format("%s (%s shorter)%s", talent.name, ns.FormatTime(talent.reduce),
				talent.choice and ", a choice talent" or ""))
			check:SetHitRectInsets(0, -(check.label:GetStringWidth() + 8), 0, 0)
			check:ClearAllPoints()
			check:SetPoint("TOPLEFT", 10, -y)
			check:Refresh()
			check:Show()
			y = y + 22
		end
		y = y + 8
	end
	setupContent:SetHeight(math.max(10, y))
	setup.empty:SetShown(#rows == 0)
	setup.save:SetEnabled(#rows > 0)
end

function TalentSetup:Open(note, onChange)
	local W = ns.W
	if not note then return end
	if not setup then
		setup = W.Window("CritReminderTalentSetup", "Setup talents", 520, 520)
		W.Over(setup)
		setup:SetFrameStrata("DIALOG")
		local hint = W.Label(setup, "Tick the talents each player has. A cooldown's length in the plan follows them.", "GameFontDisableSmall")
		hint:SetPoint("TOPLEFT", 16, -36)
		local scroll = CreateFrame("ScrollFrame", nil, setup, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 16, -58)
		scroll:SetPoint("BOTTOMRIGHT", -32, 48)
		setupContent = CreateFrame("Frame", nil, scroll)
		setupContent:SetSize(460, 10)
		scroll:SetScrollChild(setupContent)
		setup.scroll = scroll
		setup.empty = W.Label(setup, "No cooldown in this plan has a talent that makes it shorter.", "GameFontDisableSmall")
		setup.empty:SetPoint("TOPLEFT", 16, -62)
		W.Footer(setup)
		setup.save = W.Button(setup, "Save for future imports", 170, 22, function()
			local count = ns.Notes.SaveTalentDefaults(setup.note)
			setup.saved:SetText("Saved for " .. count .. (count == 1 and " player." or " players."))
		end)
		setup.save:SetPoint("BOTTOMLEFT", 16, 14)
		ns.Editor.Tip(setup.save, "Save for future imports", "Keeps what is ticked here, per player name. The next plan you import with the same player (same class) starts from it, instead of from the usual guess: talents that are not a choice count as taken, choice talents do not. Saved on your account only, never sent. Save again to change it.")
		setup.saved = W.Label(setup, "", "GameFontDisableSmall")
		setup.saved:SetPoint("LEFT", setup.save, "RIGHT", 10, 0)
		local close = W.Button(setup, "Close", 80, 22, function() setup:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
		TalentSetup.win = setup
	end
	setup.note, setup.onChange = note, onChange
	setup.saved:SetText("")
	setup.scroll:SetVerticalScroll(0)
	setup:Show()
	TalentSetup:Refresh()
end

-- Talent warning: what a raid note plans for this player and the player does not have,
-- shown to the player in a box that stays until it is closed (Comms.ReportProblems).
local TalentWarning = {}
ns.TalentWarning = TalentWarning
local warning
local warnRows = {}
TalentWarning.rows = warnRows

--- One line for the player about a problem of Comms.CheckMyCooldowns.
function TalentWarning.Text(problem)
	local W = ns.W
	local gold = string.format("|cff%02x%02x%02x", W.C.gold[1] * 255, W.C.gold[2] * 255, W.C.gold[3] * 255)
	local function Name(id) return C_Spell.GetSpellName(id) or ("Spell " .. id) end
	if problem.talentID == 0 then
		return string.format("You don't have %s%s|r, which the raid note plans for you.", gold, Name(problem.spellID))
	end
	return string.format("Take %s%s|r to match the raid note (%s is planned every %s).",
		gold, Name(problem.talentID), Name(problem.spellID), ns.FormatTime(problem.cd))
end

function TalentWarning:Show(problems)
	local W = ns.W
	if #problems == 0 then
		if warning then warning:Hide() end
		return
	end
	if not warning then
		warning = W.Window("CritReminderTalentWarning", "Raid note: check your talents", 520, 140)
		warning:SetFrameStrata("DIALOG")
		warning.hint = W.Label(warning, "The raid leader's plan counts on these. Change them before the pull, or tell the raid leader.", "GameFontDisableSmall")
		warning.hint:SetPoint("TOPLEFT", 16, -36)
		W.Footer(warning)
		local ok = W.Button(warning, "OK", 80, 22, function() warning:Hide() end, "primary")
		ok:SetPoint("BOTTOMRIGHT", -16, 14)
		TalentWarning.win = warning
	end
	for _, row in ipairs(warnRows) do row:Hide() end
	for index, problem in ipairs(problems) do
		local row = warnRows[index]
		if not row then
			row = CreateFrame("Frame", nil, warning)
			row:SetSize(488, 28)
			row.icon = row:CreateTexture(nil, "ARTWORK")
			row.icon:SetSize(24, 24)
			row.icon:SetPoint("LEFT")
			row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			row.text = W.Label(row, "", "GameFontHighlight")
			row.text:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
			row.text:SetPoint("RIGHT")
			row.text:SetJustifyH("LEFT")
			warnRows[index] = row
		end
		row:SetPoint("TOPLEFT", 16, -58 - (index - 1) * 32)
		row.icon:SetTexture(C_Spell.GetSpellTexture(problem.talentID ~= 0 and problem.talentID or problem.spellID))
		row.text:SetText(TalentWarning.Text(problem))
		row:Show()
	end
	warning.problems = problems
	warning:SetHeight(58 + #problems * 32 + 50)
	warning:Show()
end
