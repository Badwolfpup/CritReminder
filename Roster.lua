-- Roster: lists of players (name, class, role, spec where it matters, cooldown talents).
--
-- Raid rosters are the note builder's own library: several named rosters (one per guild,
-- say), saved on this account and never sent. A raid note has its own player list, which
-- is sent with the note; players are added to it from a raid roster or the current group.
--
-- The same window edits both: the active raid roster, or the players of one note.
local _, ns = ...

local Roster = {}
ns.Roster = Roster

local ROW_H = 26
local ROW_W = 550
local DEFAULT_NAME = "My roster"

local win, content, addName, addClass, addRole, emptyText
local libraryBar, noteBar, rosterMenu, nameBox, deleteButton, importHint
local rows = {}
-- Class and role of the player to add: nothing is chosen when the window opens (the
-- menus say "Class" and "Role"), and once chosen they stay for the next player.
local newClass, newRole
local addButton
local editNote -- the note whose players the window shows; nil = the active raid roster

--------------------------------------------------------------------------------
-- Raid rosters (the library)
--

--- The active raid roster ({ name, players }) and its index. There is always one.
function Roster.Active()
	local list = ns.db.rosters
	if #list == 0 then table.insert(list, { name = DEFAULT_NAME, players = {} }) end
	local index = ns.Clamp(ns.db.activeRoster or 1, 1, #list)
	ns.db.activeRoster = index
	return list[index], index
end

--- Players of the active raid roster.
function Roster.Players()
	return Roster.Active().players
end

function Roster.SetActive(index)
	ns.db.activeRoster = ns.Clamp(index, 1, math.max(1, #ns.db.rosters))
end

local function UniqueName(base)
	local function Taken(name)
		for _, r in ipairs(ns.db.rosters) do
			if r.name == name then return true end
		end
		return false
	end
	if not Taken(base) then return base end
	local n = 2
	while Taken(base .. " " .. n) do n = n + 1 end
	return base .. " " .. n
end

--- Add a raid roster (empty, or with copies of `players`) and make it the active one.
function Roster.Create(name, players)
	local roster = { name = UniqueName(name or "New roster"), players = ns.Notes.CopyPlayers(players) }
	table.insert(ns.db.rosters, roster)
	ns.db.activeRoster = #ns.db.rosters
	return roster
end

function Roster.Rename(roster, name)
	name = name and name:gsub("^%s+", ""):gsub("%s+$", "") or ""
	if name == "" or name == roster.name then return false end
	roster.name = UniqueName(name)
	return true
end

--- Delete a raid roster. The last one cannot be deleted.
function Roster.Delete(roster)
	if #ns.db.rosters <= 1 then return false end
	for i, r in ipairs(ns.db.rosters) do
		if r == roster then
			table.remove(ns.db.rosters, i)
			Roster.SetActive(math.min(ns.db.activeRoster, #ns.db.rosters))
			return true
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Players
--

local function SpecsForRole(token, role)
	local class = ns.GetClassByToken(token)
	local list = {}
	if class then
		for _, spec in ipairs(ns.GetClassSpecs(class.id)) do
			if spec.role == role then table.insert(list, spec) end
		end
	end
	return list
end

--- Set the spec automatically when the role leaves only one choice (e.g. a Paladin healer).
local function AutoSpec(player)
	local specs = SpecsForRole(player.class, player.role)
	if #specs == 1 then
		player.specID = specs[1].id
		return
	end
	for _, spec in ipairs(specs) do
		if spec.id == player.specID then return end
	end
	player.specID = nil
end

--- Add or update a player by name in `list` (default: the active raid roster).
function Roster.Upsert(name, classToken, role, list)
	if not name or name == "" or not classToken then return nil end
	list = list or Roster.Players()
	local player = ns.Notes.FindIn(list, name)
	if role ~= "TANK" and role ~= "HEALER" and role ~= "DAMAGER" then
		role = player and player.role or "DAMAGER" -- no assigned role: keep what the leader set
	end
	if player then
		if player.class ~= classToken then
			player.class, player.cds = classToken, nil
		end
		player.role = role
	else
		player = { name = name, class = classToken, role = role }
		table.insert(list, player)
	end
	AutoSpec(player)
	return player
end

--- Everyone in the current group: { { name, class = token, role } }. Empty when solo.
function Roster.GroupMembers()
	local members = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			local name, _, _, _, _, token, _, _, _, _, _, combatRole = GetRaidRosterInfo(i)
			if name then table.insert(members, { name = name, class = token, role = combatRole }) end
		end
	elseif IsInGroup() then
		local units = { "player" }
		for i = 1, 4 do table.insert(units, "party" .. i) end
		for _, unit in ipairs(units) do
			if UnitExists(unit) then
				local name, realm = UnitName(unit)
				if realm and realm ~= "" then name = name .. "-" .. realm end
				local _, token = UnitClass(unit)
				table.insert(members, { name = name, class = token, role = UnitGroupRolesAssigned(unit) })
			end
		end
	end
	return members
end

--- The current group as player records: the active raid roster's record where the
--- player is in it (it has their talents), else class and assigned role only.
function Roster.GroupPlayers()
	local list = {}
	for _, m in ipairs(Roster.GroupMembers()) do
		local known = ns.Notes.FindIn(Roster.Players(), m.name)
		local real = m.role == "TANK" or m.role == "HEALER" or m.role == "DAMAGER"
		if known and known.class == m.class and real and known.role ~= m.role then
			-- The role the player has in the group now wins over the saved one (a DPS who
			-- went healer): a copy, the roster is not changed. `was` = the saved role.
			local now = ns.Notes.CopyPlayer(known)
			now.role, now.was = m.role, known.role
			AutoSpec(now)
			table.insert(list, now)
		elseif known and known.class == m.class then
			table.insert(list, known)
		elseif m.class then
			local role = m.role
			if role ~= "TANK" and role ~= "HEALER" and role ~= "DAMAGER" then role = "DAMAGER" end
			local player = { name = m.name, class = m.class, role = role, fromGroup = real or nil }
			AutoSpec(player)
			table.insert(list, player)
		end
	end
	return list
end

--- Add everyone in the current group to `list` (default: the active raid roster).
function Roster.ImportGroup(list)
	local added, noRole = 0, 0
	for _, m in ipairs(Roster.GroupMembers()) do
		if m.role ~= "TANK" and m.role ~= "HEALER" and m.role ~= "DAMAGER" then noRole = noRole + 1 end
		if Roster.Upsert(m.name, m.class, m.role, list) then added = added + 1 end
	end
	ns.Print(string.format("Roster: %d players from your group.", added))
	if noRole > 0 then
		ns.Print(string.format("%d had no assigned role. Check their role in the list (new players default to DPS).", noRole))
	end
	return added
end

--------------------------------------------------------------------------------
-- UI
--

local ROLE_ORDER = { TANK = 1, HEALER = 2, DAMAGER = 3 }

--- The list the window is editing.
local function List()
	if editNote then
		editNote.players = editNote.players or {}
		return editNote.players
	end
	return Roster.Players()
end

local function Sorted()
	local list = {}
	for _, p in ipairs(List()) do table.insert(list, p) end
	table.sort(list, function(a, b)
		if a.role ~= b.role then return (ROLE_ORDER[a.role] or 9) < (ROLE_ORDER[b.role] or 9) end
		return a.name < b.name
	end)
	return list
end

local function RoleLabel(role)
	for _, r in ipairs(ns.Notes.ROLES) do
		if r.key == role then return r.label end
	end
	return role or "?"
end

--- Context menu: per planned cooldown, its length and the talents that shorten it.
local function CooldownMenu(player, root)
	local cooldowns = ns.Notes.PlayerCooldowns(player)
	if #cooldowns == 0 then
		root:CreateTitle("No planned cooldowns for this class/spec")
		return
	end
	local listed = 0
	for _, spellID in ipairs(cooldowns) do
		local data = ns.GameData.cooldowns[spellID]
		-- Utility spells are many: only those with a talent to tick are listed.
		if data.kind ~= "utility" or #data.talents > 0 then
		listed = listed + 1
		root:CreateTitle(string.format("%s - %s", data.name, ns.FormatTime(ns.Notes.CooldownLength(player, spellID))))
		for _, talent in ipairs(data.talents) do
			local text = string.format("%s (-%d s)%s", talent.name, talent.reduce, talent.choice and " - choice node" or "")
			root:CreateCheckbox(text, function()
				return ns.Notes.TalentTaken(player, spellID, talent)
			end, function()
				ns.Notes.SetTalentTaken(player, spellID, talent.spellID, not ns.Notes.TalentTaken(player, spellID, talent))
			end)
		end
		end
	end
	if listed == 0 then root:CreateTitle("No planned cooldowns for this class/spec") end
end

Roster.CooldownMenu = CooldownMenu

--- Players who could take over `player`'s place in the note being edited: from the note
--- itself (benched players), the active raid roster and the current group.
local function SwapPool()
	local pool = {}
	-- The group first: the role a player has there now is the one that counts.
	for _, p in ipairs(Roster.GroupPlayers()) do table.insert(pool, p) end
	for _, p in ipairs(editNote.players or {}) do table.insert(pool, p) end
	for _, p in ipairs(Roster.Players()) do table.insert(pool, p) end
	return pool
end

local function SwapMenu(player, root)
	local candidates = ns.Notes.SwapCandidates(editNote, player, SwapPool())
	-- A healer of another class or spec: its own window with proposals (HealerSwap.lua).
	local healers = ns.HealerSwap.Candidates(editNote, player, SwapPool())
	local function Healers()
		if #healers == 0 then return end
		root:CreateTitle("A healer of another class or spec")
		for _, candidate in ipairs(healers) do
			root:CreateButton(ns.ClassColored(candidate.class, ns.Notes.ShortName(candidate.name)) .. "...", function()
				ns.HealerSwap:Open(editNote, player.name, candidate)
			end)
		end
	end
	if #candidates == 0 then
		root:CreateTitle("Nobody of the same class who can take them over")
		Healers()
		return
	end
	root:CreateTitle("Give " .. ns.Notes.ShortName(player.name) .. "'s entries to")
	for _, candidate in ipairs(candidates) do
		local label = ns.ClassColored(candidate.class, ns.Notes.ShortName(candidate.name))
		if candidate.was then label = label .. " (now " .. RoleLabel(candidate.role) .. ", was " .. RoleLabel(candidate.was) .. ")" end
		root:CreateButton(label, function()
			ns.Notes.SwapPlayer(editNote, player.name, candidate)
			ns:Send("TIMELINES_CHANGED")
			Roster:Refresh()
		end)
	end
	Healers()
end

local function GetRow(index)
	local row = rows[index]
	if row then return row end
	local W = ns.W
	row = CreateFrame("Frame", nil, content)
	row:SetSize(ROW_W, ROW_H)
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", 4, 0)
	row.name:SetWidth(140)
	row.name:SetWordWrap(false)
	row.role = W.MenuButton(row, 80, function()
		return row.player and RoleLabel(row.player.role) or ""
	end, function(_, root)
		for _, r in ipairs(ns.Notes.ROLES) do
			root:CreateRadio(r.label, function(key) return row.player.role == key end, function(key)
				row.player.role = key
				AutoSpec(row.player)
				Roster:Refresh()
			end, r.key)
		end
	end)
	row.role:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
	row.spec = W.MenuButton(row, 100, function()
		if not row.player then return "" end
		return row.player.specID and ns.GetSpecName(row.player.specID) or "Spec?"
	end, function(_, root)
		for _, spec in ipairs(SpecsForRole(row.player.class, row.player.role)) do
			root:CreateRadio(spec.name, function(id) return row.player.specID == id end, function(id)
				row.player.specID = id
				Roster:Refresh()
			end, spec.id)
		end
	end)
	row.spec:SetPoint("LEFT", row.role, "RIGHT", 4, 0)
	row.cds = W.Button(row, "Cooldowns...", 100, 22, function(self)
		MenuUtil.CreateContextMenu(self, function(_, root) CooldownMenu(row.player, root) end)
	end)
	row.cds:SetPoint("LEFT", row.spec, "RIGHT", 4, 0)
	ns.Editor.Tip(row.cds, "Cooldowns", "Tick the talents this player has taken that shorten a cooldown: the plan then counts that cooldown as that much shorter.")
	-- Notes only: hand this player's entries to someone else (a healer's also to a healer
	-- of another class or spec, in a window of its own).
	row.swap = W.Button(row, "Swap...", 70, 22, function(self)
		MenuUtil.CreateContextMenu(self, function(_, root) SwapMenu(row.player, root) end)
	end)
	ns.Editor.Tip(row.swap, "Swap", "Gives this player's rows to someone else of the same class. For a healer it also lists healers of another class or spec: choosing one opens a window with Straight swap, Re-arrange, Generate new plan and By hand, and nothing is saved until you choose.")
	row.swap:SetPoint("LEFT", row.cds, "RIGHT", 4, 0)
	row.remove = W.Button(row, "x", 24, 22, nil, "danger")
	row.remove:SetScript("OnClick", function()
		local player = row.player
		if editNote then
			local left = #ns.Notes.EntriesFor(editNote, player.name)
			ns.Notes.RemovePlayer(editNote, player)
			if left > 0 then
				ns.Print(string.format("%s still has %d %s in \"%s\". Use Swap or edit them.",
					ns.Notes.ShortName(player.name), left, left == 1 and "entry" or "entries", editNote.name))
			end
		else
			for i, p in ipairs(Roster.Players()) do
				if p == player then
					table.remove(Roster.Players(), i)
					break
				end
			end
		end
		Roster:Refresh()
	end)
	row.remove:SetPoint("LEFT", row.swap, "RIGHT", 4, 0)
	rows[index] = row
	return row
end

function Roster:Refresh()
	if not win or not win:IsShown() then return end
	local roster = Roster.Active()
	win.title:SetText(editNote and ("Players - " .. editNote.name) or "Raid roster")
	libraryBar:SetShown(not editNote)
	noteBar:SetShown(editNote ~= nil)
	local before = editNote and editNote.before
	noteBar.undo:SetShown(before ~= nil)
	noteBar.hint:SetShown(before == nil)
	if before then noteBar.undo:SetText("Back to before " .. before.player .. " took " .. before.missing .. "'s place") end
	rosterMenu:Refresh()
	nameBox:SetValue(roster.name)
	deleteButton:SetEnabled(#ns.db.rosters > 1)
	importHint:SetText(editNote and "Adds everyone in your group to this note."
		or "Adds everyone in your group. Rosters are saved automatically.")

	for _, row in ipairs(rows) do row:Hide() end
	local list = Sorted()
	for i, player in ipairs(list) do
		local row = GetRow(i)
		row.player = player
		row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_H)
		row.name:SetText(ns.ClassColored(player.class, ns.Notes.ShortName(player.name)))
		row.role:Refresh()
		row.spec:Refresh()
		-- Only worth choosing a spec where the role leaves more than one (e.g. Disc or Holy).
		row.spec:SetShown(#SpecsForRole(player.class, player.role) > 1)
		row.cds:SetEnabled(#ns.Notes.PlayerCooldowns(player) > 0)
		row.swap:SetShown(editNote ~= nil)
		row:Show()
	end
	content:SetHeight(math.max(1, #list * ROW_H))
	emptyText:SetText(editNote and "No players in this note yet. Add them from a raid roster or your group."
		or "No players yet. Import your group or add players by hand.")
	emptyText:SetShown(#list == 0)
	addClass:Refresh()
	addRole:Refresh()
	if editNote then ns:Send("NOTE_PLAYERS_CHANGED", editNote) end
end

StaticPopupDialogs["CRITREMINDER_DELETE_ROSTER"] = {
	text = "Delete the raid roster \"%s\"? Notes keep their own players.",
	button1 = "Delete",
	button2 = "Cancel",
	OnAccept = function(_, roster)
		Roster.Delete(roster)
		Roster:Refresh()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
}

--- Menu for a note: add players from any raid roster.
local function AddFromRosterMenu(_, root)
	for _, roster in ipairs(ns.db.rosters) do
		local sub = root:CreateButton(roster.name .. " (" .. #roster.players .. ")")
		local missing = {}
		for _, p in ipairs(roster.players) do
			if not ns.Notes.FindPlayer(editNote, p.name) then table.insert(missing, p) end
		end
		if #missing == 0 then
			sub:CreateTitle("Everyone is already in the note")
		else
			sub:CreateButton("Add all " .. #missing .. " from " .. roster.name, function()
				for _, p in ipairs(missing) do ns.Notes.AddPlayer(editNote, p) end
				Roster:Refresh()
			end)
			for _, p in ipairs(missing) do
				sub:CreateButton(ns.ClassColored(p.class, ns.Notes.ShortName(p.name)), function()
					ns.Notes.AddPlayer(editNote, p)
					Roster:Refresh()
				end)
			end
		end
	end
end

local function Build()
	local W = ns.W
	win = W.Window("CritReminderRoster", "Raid roster", 600, 560)
	W.Over(win)
	win:SetFrameStrata("DIALOG") -- also opened from the note dialog

	-- Raid roster library: choose, create, copy, delete, rename.
	libraryBar = CreateFrame("Frame", nil, win)
	libraryBar:SetSize(568, 22)
	libraryBar:SetPoint("TOPLEFT", 16, -32)
	rosterMenu = W.MenuButton(libraryBar, 150, function()
		return Roster.Active().name
	end, function(_, root)
		for i, roster in ipairs(ns.db.rosters) do
			root:CreateRadio(roster.name .. " (" .. #roster.players .. ")",
				function(index) return ns.db.activeRoster == index end, function(index)
					Roster.SetActive(index)
					Roster:Refresh()
				end, i)
		end
	end)
	rosterMenu:SetPoint("LEFT")
	local new = W.Button(libraryBar, "New", 50, 22, function()
		Roster.Create("New roster")
		Roster:Refresh()
	end)
	new:SetPoint("LEFT", rosterMenu, "RIGHT", 4, 0)
	local duplicate = W.Button(libraryBar, "Duplicate", 76, 22, function()
		local active = Roster.Active()
		Roster.Create(active.name .. " copy", active.players)
		Roster:Refresh()
	end)
	duplicate:SetPoint("LEFT", new, "RIGHT", 4, 0)
	deleteButton = W.Button(libraryBar, "Delete", 60, 22, function()
		local active = Roster.Active()
		StaticPopup_Show("CRITREMINDER_DELETE_ROSTER", active.name, nil, active)
	end, "danger")
	deleteButton:SetPoint("LEFT", duplicate, "RIGHT", 4, 0)
	local nameLabel = W.Label(libraryBar, "Name:")
	nameLabel:SetPoint("LEFT", deleteButton, "RIGHT", 14, 0)
	nameBox = W.EditBox(libraryBar, 150, function(text)
		Roster.Rename(Roster.Active(), text)
		Roster:Refresh()
	end)
	nameBox:SetPoint("LEFT", nameLabel, "RIGHT", 6, 0)

	-- A note's own players: add from the raid rosters.
	noteBar = CreateFrame("Frame", nil, win)
	noteBar:SetSize(568, 22)
	noteBar:SetPoint("TOPLEFT", 16, -32)
	local addFrom = W.MenuButton(noteBar, 170, function() return "Add from raid roster" end, AddFromRosterMenu)
	addFrom:SetPoint("LEFT")
	local noteHint = W.Label(noteBar, "These players are sent with the note. More than a full raid is fine.", "GameFontDisableSmall")
	noteHint:SetPoint("LEFT", addFrom, "RIGHT", 10, 0)
	-- After a player who changed role took someone's place: back to the note before it.
	local undo = W.Button(noteBar, "", 300, 22, function()
		if ns.Notes.Restore(editNote) then
			ns:Send("TIMELINES_CHANGED")
			Roster:Refresh()
		end
	end)
	undo:SetPoint("LEFT", addFrom, "RIGHT", 10, 0)
	ns.Editor.Tip(undo, "Go back", "The note was kept as it was before this player changed role and took another's place. This goes back to it: everyone has their own entries and role again. What was changed in the note since then is lost.")
	noteBar.undo, noteBar.hint = undo, noteHint
	-- Every planned cooldown of the note that a talent shortens, in one window.
	local talents = W.Button(noteBar, "Setup talents...", 130, 22, function()
		ns.TalentSetup:Open(editNote, function()
			ns:Send("TIMELINES_CHANGED")
			Roster:Refresh()
		end)
	end)
	talents:SetPoint("TOPRIGHT", win, "TOPRIGHT", -16, -62)
	ns.Editor.Tip(talents, "Setup talents", "Lists every cooldown planned in this note that a talent makes shorter, per player, with a tick box for each talent: the same boxes as under \"Cooldowns...\" on each player, all in one place. \"Save for future imports\" there keeps your choices per player for the next plan you import.")
	noteBar.talents = talents

	local import = W.Button(win, "Import from group", 150, 22, function()
		Roster.ImportGroup(List())
		Roster:Refresh()
	end)
	import:SetPoint("TOPLEFT", 16, -62)
	importHint = W.Label(win, "", "GameFontDisableSmall")
	importHint:SetPoint("LEFT", import, "RIGHT", 10, 0)

	-- Add a player by hand
	addName = W.EditBox(win, 120)
	addName:SetPoint("TOPLEFT", import, "BOTTOMLEFT", 0, -10)
	addClass = W.MenuButton(win, 110, function()
		local class = newClass and ns.GetClassByToken(newClass)
		return class and class.name or newClass or "Class"
	end, function(_, root)
		for _, class in ipairs(ns.GetClasses()) do
			root:CreateRadio(class.name, function(token) return newClass == token end, function(token)
				newClass = token
				addClass:Refresh()
				addButton:SetEnabled(newClass ~= nil and newRole ~= nil)
			end, class.token)
		end
	end)
	addClass:SetPoint("LEFT", addName, "RIGHT", 8, 0)
	addRole = W.MenuButton(win, 80, function() return newRole and RoleLabel(newRole) or "Role" end, function(_, root)
		for _, r in ipairs(ns.Notes.ROLES) do
			root:CreateRadio(r.label, function(key) return newRole == key end, function(key)
				newRole = key
				addRole:Refresh()
				addButton:SetEnabled(newClass ~= nil and newRole ~= nil)
			end, r.key)
		end
	end)
	addRole:SetPoint("LEFT", addClass, "RIGHT", 4, 0)
	local add = W.Button(win, "+ Add player", 100, 22, function()
		local name = addName:GetText()
		if name and name ~= "" and newClass and newRole then
			Roster.Upsert(name, newClass, newRole, List())
			addName:SetValue("")
			Roster:Refresh()
		end
	end)
	add:SetPoint("LEFT", addRole, "RIGHT", 4, 0)
	addButton = add
	ns.Editor.Tip(add, "Add player", "Type a name, choose the class and the role, then click here. The class and role you chose stay for the next player you add.")
	Roster.add, Roster.addClass, Roster.addRole, Roster.addName = add, addClass, addRole, addName

	local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", addName, "BOTTOMLEFT", 0, -14)
	scroll:SetPoint("BOTTOMRIGHT", -32, 16)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(ROW_W, 10)
	scroll:SetScrollChild(content)
	emptyText = W.Label(win, "", "GameFontDisable")
	emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)

	win.addName, win.nameBox = addName, nameBox -- for the UI smoke test
end

local function Show(note)
	if not win then Build() end
	editNote = note
	newClass, newRole = nil, nil
	addClass:Refresh()
	addRole:Refresh()
	addButton:SetEnabled(false)
	win:Show()
	win:Raise()
	Roster:Refresh()
end

--- Open or close the raid roster library.
function Roster:Toggle()
	if win and win:IsShown() and not editNote then
		win:Hide()
	else
		Show(nil)
	end
end

--- Open the player list of a raid note.
function Roster:Open(note)
	if note and note.kind == "note" then Show(note) end
end

--------------------------------------------------------------------------------
-- "Replace player?" question (asked by Comms when an assigned player is not in the group)
--

local ask, askPending

local function AnswerAsk(choice)
	local callback = askPending
	askPending = nil
	if ask then ask:Hide() end
	if callback then callback(choice) end
end

local function AskWindow()
	local W = ns.W
	if not ask then
		ask = W.Window("CritReminderSwap", "Replace player", 420, 230)
		ask:SetFrameStrata("DIALOG")
		ask.text = W.Label(ask, "")
		ask.text:SetPoint("TOPLEFT", 16, -40)
		ask.text:SetWidth(388)
		ask.text:SetJustifyH("LEFT")
		ask.buttons = {}
		W.Footer(ask)
		ask.skip = W.Button(ask, "Skip", 80, 24, function() AnswerAsk(nil) end)
		ask.skip:SetPoint("BOTTOMRIGHT", -16, 14)
		ask:HookScript("OnHide", function() AnswerAsk(nil) end) -- closed with x or Escape
	end
	AnswerAsk(nil) -- a question still open is skipped
	for _, b in ipairs(ask.buttons) do b:Hide() end
end

local function AskButton(i, text, value)
	local b = ask.buttons[i]
	if not b then
		b = ns.W.Button(ask, "", 100, 24, function(self) AnswerAsk(self.player) end, "primary")
		if i == 1 then
			b:SetPoint("BOTTOMLEFT", 16, 14)
		else
			b:SetPoint("LEFT", ask.buttons[i - 1], "RIGHT", 6, 0)
		end
		ask.buttons[i] = b
	end
	b.player = value
	b:SetText(text)
	b:Show()
end

--- Ask whether `note` should go back to how it was before a player who changed role took
--- someone's place (note.before). onChoice(true) on yes, nil when skipped or closed.
function Roster.AskRestore(note, onChoice)
	local before = note.before
	AskWindow()
	ask.title:SetText("Go back")
	ask.text:SetText(string.format("%s is no longer %s here.\n\nGo back to \"%s\" as it was before %s took %s's place? %s's entries are %s's again and %s is %s in the note. What was changed in the note since then is lost.",
		before.player, RoleLabel(before.now), note.name, before.player, before.missing,
		before.missing, before.missing, before.player, RoleLabel(before.was)))
	AskButton(1, "Go back", true)
	askPending = onChoice
	ask:Show()
end

-- A player moved several cooldowns: one window for that player, a choice per cooldown,
-- and OK when every one has a choice (the user, 2026-12-15: answered one at a time it is
-- unclear which is which, and the author may want one and not the other).
local moves, movesPending
local MOVE_CHOICES = { { "accept", "Use theirs", 90 }, { "keep", "Keep the note's", 120 }, { "skip", "Skip", 60 } }

local function AnswerMoves(choices)
	local callback = movesPending
	movesPending = nil
	if moves then moves:Hide() end
	if callback then callback(choices) end
end

local function MoveRow(index)
	local W = ns.W
	local row = moves.rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, moves)
	row:SetSize(528, 48)
	row:SetPoint("TOPLEFT", 16, -84 - (index - 1) * 52)
	row.text = W.Label(row, "")
	row.text:SetPoint("TOPLEFT", 0, 0)
	row.text:SetWidth(528)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	row.buttons = {}
	local x = 0
	for _, choice in ipairs(MOVE_CHOICES) do
		local b = W.Button(row, choice[2], choice[3], 22, function()
			row.choice = choice[1]
			moves.Refresh()
		end)
		b:SetPoint("TOPLEFT", x, -20)
		b.choice = choice[1]
		x = x + choice[3] + 6
		table.insert(row.buttons, b)
	end
	moves.rows[index] = row
	return row
end

--- `lines`: one text per moved cooldown of `player`. onDone(choices) with a list of
--- "accept" / "keep" / "skip", one per line; nil when the window was closed (all skipped).
function Roster.AskMoves(note, player, lines, onDone)
	local W = ns.W
	if not moves then
		moves = W.Window("CritReminderMoves", "A player moved cooldowns", 560, 300)
		moves:SetFrameStrata("DIALOG")
		moves.info = W.Label(moves, "", "GameFontDisableSmall")
		moves.info:SetPoint("TOPLEFT", 16, -36)
		moves.info:SetWidth(528)
		moves.info:SetJustifyH("LEFT")
		moves.rows = {}
		W.Footer(moves)
		moves.ok = W.Button(moves, "OK", 90, 24, function()
			local choices = {}
			for i = 1, moves.count do choices[i] = moves.rows[i].choice end
			AnswerMoves(choices)
		end, "primary")
		moves.ok:SetPoint("BOTTOMRIGHT", -16, 14)
		moves.left = W.Label(moves, "", "GameFontDisableSmall")
		moves.left:SetPoint("RIGHT", moves.ok, "LEFT", -10, 0)
		function moves.Refresh()
			local chosen = 0
			for i = 1, moves.count do
				local row = moves.rows[i]
				for _, b in ipairs(row.buttons) do b:SetSelected(row.choice == b.choice) end
				if row.choice then chosen = chosen + 1 end
			end
			moves.ok:SetEnabled(chosen == moves.count)
			moves.left:SetText(chosen == moves.count and "" or ("Choose for every cooldown (" .. (moves.count - chosen) .. " left)"))
		end
		ns.Editor.Tip(moves.ok, "OK", "Carries out what you chose for each cooldown. Every cooldown needs a choice first.")
		moves:HookScript("OnHide", function() AnswerMoves(nil) end) -- closed with x or Escape: all skipped
	end
	AnswerMoves(nil)
	moves.title:SetText(player .. " moved " .. #lines .. " cooldowns")
	moves.info:SetText("In \"" .. note.name .. "\". Choose for each: \"Use theirs\" changes the note (it is sent to everyone once, after OK), \"Keep the note's\" takes the player's own time away, Skip leaves both and is not asked again until the player changes it once more.")
	moves.count = #lines
	for i = 1, math.max(#lines, #moves.rows) do
		local row = MoveRow(i)
		row:SetShown(lines[i] ~= nil)
		row.choice = nil
		if lines[i] then row.text:SetText(lines[i]) end
	end
	moves:SetHeight(84 + #lines * 52 + 56)
	moves.Refresh()
	movesPending = onDone
	moves:Show()
end

--- Is a question open (so that another one waits)?
function Roster.Asking()
	return (ask ~= nil and ask:IsShown() and askPending ~= nil) or (moves ~= nil and moves:IsShown() and movesPending ~= nil)
end

--- A player moved a cooldown the note plans for them: ask the author what to do.
--- onChoice("accept" / "keep"), or nil when ignored or closed.
function Roster.AskMove(note, text, onChoice)
	AskWindow()
	ask.title:SetText("A player moved a cooldown")
	ask.text:SetText(text .. "\n\n\"Use theirs\" changes the note and sends it to everyone. \"Keep the note's\" takes the player's own time away. Skip leaves both as they are; you are asked again only if the player changes it once more.")
	AskButton(1, "Use theirs", "accept")
	AskButton(2, "Keep the note's", "keep")
	askPending = onChoice
	ask:Show()
end

--- Ask whether one of `candidates` should take over `name`'s entries in `note`.
--- onChoice(player) runs with the chosen candidate, or nil when skipped or closed.
function Roster.AskSwap(note, name, detail, candidates, onChoice)
	AskWindow()
	ask.title:SetText("Replace player")
	local short = ns.Notes.ShortName(name)
	local text = string.format("%s is not in the group (%s).\n\nGive %s's entries in \"%s\" to someone here and send the note again?",
		short, detail, short, note.name)
	-- A player whose role in the group is not the one the note has for them.
	for i = 1, math.min(#candidates, 3) do
		local c = candidates[i]
		if c.was then
			text = text .. string.format("\n\n%s is %s now (%s in the note).", ns.Notes.ShortName(c.name), RoleLabel(c.role), RoleLabel(c.was))
			if #ns.Notes.EntriesFor(note, c.name) > 0 then
				text = text .. " The entries they already have stay theirs: what they cannot cast as "
					.. RoleLabel(c.role) .. " is listed under Errors."
			end
		end
	end
	ask.text:SetText(text)
	for i = 1, math.min(#candidates, 3) do
		AskButton(i, ns.Notes.ShortName(candidates[i].name), candidates[i])
	end
	askPending = onChoice
	ask:Show()
end

ns:OnInit(function()
	-- The note being edited was deleted: close its player list.
	ns:Listen("TIMELINES_CHANGED", function()
		if win and win:IsShown() and editNote and ns.GetTimelineById(editNote.id) ~= editNote then
			win:Hide()
		end
	end)
end)
