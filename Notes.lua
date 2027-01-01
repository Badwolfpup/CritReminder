-- Notes: raid notes built by the raid leader.
--
-- A note (timeline kind "note") holds entries for the whole raid:
--   cd    - an assigned healing/raid cooldown: spellID + who (a player name). Externals
--           (cast on someone else, e.g. Pain Suppression) also have target (a player
--           name, optional); the target is told unless tell == false.
--   event - a raid-wide call: event = defensive | big | offensive | hold, who = target
--   text  - free text for a target
-- Targets (entry.who): "all", a role ("TANK", "HEALER", "DAMAGER") or a player name.
--
-- A note carries its own players (note.players: name, class, role, spec, talent choices).
-- They travel with the note, so anyone who receives it can keep editing it. The raid
-- roster (Roster.lua) is only the builder's library to add players from.
--
-- When a note runs, only the entries that apply to this player are shown. BuildView
-- turns them into ordinary spell/text entries the engine and display already know,
-- using the player's personal choices (which spell for "Defensive" and so on).
local _, ns = ...

local Notes = {}
ns.Notes = Notes

Notes.EVENTS = {
	{ key = "defensive", label = "Defensive", category = "defensive", icon = "Interface\\Icons\\Spell_Holy_PowerWordShield" },
	{ key = "big", label = "Big defensive", category = "big", icon = "Interface\\Icons\\Spell_Holy_DivineShield" },
	{ key = "offensive", label = "Use CDs", category = "offensive", icon = "Interface\\Icons\\Spell_Nature_Bloodlust" },
	{ key = "hold", label = "Don't use 2 min CDs", icon = "Interface\\Icons\\Spell_Holy_Silence" },
	-- Healing and nothing else (the user, 2026-12-15): the choice is fixed, the player's
	-- own order for the event does not apply (Notes.EventOrder).
	{ key = "healthstone", label = "Healthstone", category = "heal", fixed = true, icon = "Interface\\Icons\\warlock_healthstone" },
	{ key = "potion", label = "Health potion", category = "heal", fixed = true, icon = "Interface\\Icons\\INV_Potion_54" },
}

--- "Don't use ... CDs": which cooldowns the raid is told to keep, by length (`entry.cds`
--- in seconds; none = 2 minutes). Text only: nothing is chosen or stopped by it.
Notes.HOLD_LENGTHS = { 90, 120, 180 }
local HOLD_WORDS = { [90] = "1.5 min", [120] = "2 min", [180] = "3 min" }
function Notes.HoldLabel(entry)
	return "Don't use " .. (HOLD_WORDS[entry and entry.cds or 120] or "2 min") .. " CDs"
end

--- The name of an event as it is shown: its own text, else what the event is called.
function Notes.EventLabel(entry)
	if entry.text and entry.text ~= "" then return entry.text end
	if entry.event == "hold" then return Notes.HoldLabel(entry) end
	local event = Notes.GetEvent(entry.event)
	return event and event.label or "?"
end

Notes.ROLES = {
	{ key = "TANK", label = "Tank" },
	{ key = "HEALER", label = "Healer" },
	{ key = "DAMAGER", label = "DPS" },
}

function Notes.RoleLabel(role)
	for _, r in ipairs(Notes.ROLES) do
		if r.key == role then return r.label end
	end
	return role or "?"
end

Notes.TARGET_LABELS = { all = "Everyone", TANK = "Tanks", HEALER = "Healers", DAMAGER = "DPS" }

-- Hold warnings are text only: shown from HOLD_LEAD seconds before their time, for HOLD_SHOW seconds.
Notes.HOLD_LEAD = 5
Notes.HOLD_SHOW = 10
local HOLD_COLOR = { 1, 0.45, 0.3 }
local INCOMING_COLOR = { 0.45, 1, 0.6 } -- "Pain Suppression from Mia" for the target of an external

--------------------------------------------------------------------------------
-- Who may change and send a raid note (the user's rule, 2026-12-11): its authors, and
-- nobody else, in a raid or not. The owner is the one who made it (`note.author`).
-- Co-authors are chosen by the owner: for the one note (`note.authors`), or for every
-- note the owner makes (`ns.db.coAuthors`, the owner's own list; folded into the note
-- when it is sent, so that every client knows them). Being raid leader or assist gives
-- no right to a note that is someone else's: they make a copy of their own instead
-- (Notes.CopyAsOwn). Names are compared without realm. This guards against mistakes, not
-- against someone who edits their own files.

local function HasName(list, name)
	local short = Notes.ShortName(name)
	for index, other in ipairs(list or {}) do
		if Notes.ShortName(other) == short then return index end
	end
end

function Notes.IsOwner(note, name)
	return note.author == nil or Notes.ShortName(note.author) == Notes.ShortName(name or ns.PlayerName())
end

--- The owner's own list: co-authors of every note they make.
function Notes.AlwaysAuthors()
	ns.db.coAuthors = ns.db.coAuthors or {}
	return ns.db.coAuthors
end

function Notes.IsAlwaysAuthor(name)
	return HasName(Notes.AlwaysAuthors(), name) ~= nil
end

function Notes.SetAlwaysAuthor(name, on)
	local list = Notes.AlwaysAuthors()
	local index = HasName(list, name)
	if on and not index then table.insert(list, Notes.ShortName(name)) end
	if not on and index then table.remove(list, index) end
end

--- A co-author of this one note.
function Notes.SetCoAuthor(note, name, on)
	note.authors = note.authors or {}
	local index = HasName(note.authors, name)
	if on and not index then table.insert(note.authors, Notes.ShortName(name)) end
	if not on and index then table.remove(note.authors, index) end
end

--- The co-authors of a note, without the owner: those of the note, and for a note of
--- the player's own also the ones who are on all of them.
function Notes.CoAuthors(note)
	local list = {}
	local function Add(names)
		for _, name in ipairs(names or {}) do
			if not HasName(list, name) and not (note.author and Notes.ShortName(name) == Notes.ShortName(note.author)) then
				table.insert(list, Notes.ShortName(name))
			end
		end
	end
	Add(note.authors)
	if note.author and Notes.IsOwner(note) then Add(Notes.AlwaysAuthors()) end
	return list
end

--- May `name` (default: the player) change and send the note? A note without an owner
--- (made by an older version, or not saved yet) is anyone's.
function Notes.IsAuthor(note, name)
	if Notes.IsOwner(note, name) then return true end
	return HasName(Notes.CoAuthors(note), name or ns.PlayerName()) ~= nil
end

--- "Kalle, Lisa and Per": the owner first.
function Notes.AuthorNames(note)
	local names = { note.author and Notes.ShortName(note.author) or "?" }
	for _, name in ipairs(Notes.CoAuthors(note)) do table.insert(names, name) end
	return table.concat(names, ", ")
end

--- Is the note locked for this player? Only its authors change it; a player's own
--- choice of spells is not part of the note and stays open.
function Notes.Locked(timeline)
	if not timeline or timeline.kind ~= "note" then return false end
	return not Notes.IsAuthor(timeline)
end

function Notes.GetEvent(key)
	for _, e in ipairs(Notes.EVENTS) do
		if e.key == key then return e end
	end
end

--- "Name-Realm" -> "Name". Names are compared without realm.
function Notes.ShortName(name)
	if not name then return nil end
	return (name:match("^[^-]+"))
end

function Notes.TargetLabel(who)
	return Notes.TARGET_LABELS[who or "all"] or Notes.ShortName(who)
end

--- Icon and label for note entries in the editor (cd and event kinds).
function Notes.EntryDisplay(entry)
	if entry.kind == "cd" then
		local info = entry.spellID and C_Spell.GetSpellInfo(entry.spellID)
		local spellName = info and info.name or ("Spell " .. tostring(entry.spellID))
		local on = entry.target and (" on " .. Notes.ShortName(entry.target)) or ""
		return info and info.iconID or ns.QUESTION_ICON, (Notes.ShortName(entry.who) or "?") .. ": " .. spellName .. on
	end
	local event = Notes.GetEvent(entry.event)
	return event and event.icon or ns.QUESTION_ICON, Notes.EventLabel(entry) .. " (" .. Notes.WhoLabel(entry) .. ")"
end

--------------------------------------------------------------------------------
-- Who am I
--

--- This player's raid role: assigned group role, else the current spec's role.
function Notes.MyRole()
	local role = UnitGroupRolesAssigned("player")
	if role and role ~= "NONE" then return role end
	local index = C_SpecializationInfo.GetSpecialization()
	if index then
		local _, _, _, _, specRole = C_SpecializationInfo.GetSpecializationInfo(index)
		if specRole then return specRole end
	end
	return "DAMAGER"
end

--- Is this cooldown an external (cast on another player)?
function Notes.IsExternal(spellID)
	local data = spellID and ns.GameData.cooldowns[spellID]
	return data ~= nil and data.kind == "external"
end

--- Is this an external or a utility spell? Those have a row of their own in a raid note
--- ("External / Utility"), apart from the healing and raid cooldowns.
function Notes.IsSupport(spellID)
	local data = spellID and ns.GameData.cooldowns[spellID]
	return data ~= nil and (data.kind == "external" or data.kind == "utility")
end

--------------------------------------------------------------------------------
-- A raid event or a note text can go to several targets at once (the user, 2026-12-12):
-- all healers and Kalle; or Kalle, Eva and Lisa. `entry.who` is the first target and
-- `entry.also` the others. Everyone ("all") is always alone. A cooldown has one player.

--- Every target of a row, the first one first.
function Notes.Targets(entry)
	local list = { entry.who or "all" }
	if list[1] ~= "all" and entry.kind ~= "cd" then
		for _, who in ipairs(entry.also or {}) do table.insert(list, who) end
	end
	return list
end

--- Set a row's targets: roles first, then players, each once; none or Everyone = Everyone.
function Notes.SetTargets(entry, list)
	local roles, players, seen = {}, {}, {}
	for _, who in ipairs(list or {}) do
		local key = Notes.IsPlayerTarget(who) and Notes.ShortName(who) or who
		if who == "all" then
			roles, players = {}, {}
			break
		end
		if not seen[key] then
			seen[key] = true
			table.insert(Notes.IsPlayerTarget(who) and players or roles, who)
		end
	end
	local order = {}
	for _, role in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
		for _, who in ipairs(roles) do
			if who == role then table.insert(order, who) end
		end
	end
	for _, who in ipairs(players) do table.insert(order, who) end
	entry.who = order[1] or "all"
	table.remove(order, 1)
	entry.also = #order > 0 and order or nil
end

function Notes.HasTarget(entry, who)
	local key = Notes.IsPlayerTarget(who) and Notes.ShortName(who) or who
	for _, other in ipairs(Notes.Targets(entry)) do
		if (Notes.IsPlayerTarget(other) and Notes.ShortName(other) or other) == key then return true end
	end
	return false
end

--- "Healers, Kalle, Eva"
function Notes.WhoLabel(entry)
	local names = {}
	for _, who in ipairs(Notes.Targets(entry)) do table.insert(names, Notes.TargetLabel(who)) end
	return table.concat(names, ", ")
end

--- A player's name in a row's targets becomes another (a swap).
function Notes.RenameTarget(entry, oldName, newName)
	local short, list = Notes.ShortName(oldName), {}
	for _, who in ipairs(Notes.Targets(entry)) do
		table.insert(list, (Notes.IsPlayerTarget(who) and Notes.ShortName(who) == short) and newName or who)
	end
	if entry.kind == "cd" then entry.who = list[1] else Notes.SetTargets(entry, list) end
end

--- Is this a call for everyone that tanks are left out of? Defensive, Big defensive (the
--- user, 2026-12-11) and Use CDs (2027-01-01): tanks look after their own cooldowns. One
--- aimed at tanks or at a named tank is still shown to them: then there is a reason.
function Notes.SkipsTanks(entry)
	return (entry.who or "all") == "all" and entry.kind == "event"
		and (entry.event == "defensive" or entry.event == "big" or entry.event == "offensive")
end

function Notes.AppliesTo(entry, myName, myRole)
	local who = entry.who or "all"
	if entry.also and who ~= "all" and entry.kind ~= "cd" then
		-- Several targets: one of them is enough. (A player covered twice counts once.)
		for _, target in ipairs(Notes.Targets(entry)) do
			if target == myRole or Notes.ShortName(target) == Notes.ShortName(myName) then return true end
		end
		return false
	end
	if who == "all" then return not (myRole == "TANK" and Notes.SkipsTanks(entry)) end
	if who == myRole then return true end
	return Notes.ShortName(who) == Notes.ShortName(myName)
end

--------------------------------------------------------------------------------
-- Personal choices
--

local function ClassToken()
	local _, token = UnitClass("player")
	return token or "?"
end

--- The player's chosen spell for a note entry (event kinds), or nil.
function Notes.GetChoice(note, entry)
	local byNote = ns.db.choices[note.key or ""]
	return byNote and byNote[entry.id]
end

function Notes.SetChoice(note, entry, spellID)
	local key = note.key or ""
	ns.db.choices[key] = ns.db.choices[key] or {}
	ns.db.choices[key][entry.id] = spellID
end

--- Default spell for an event category ("defensive", "big", "offensive") for this class.
function Notes.GetDefault(category)
	local byClass = ns.db.choiceDefaults[ClassToken()]
	return byClass and byClass[category]
end

function Notes.SetDefault(category, spellID)
	local token = ClassToken()
	ns.db.choiceDefaults[token] = ns.db.choiceDefaults[token] or {}
	ns.db.choiceDefaults[token][category] = spellID
end

--- The player's own order for one Defensive / Big defensive / Use CDs event of one note (a list of
--- spells and items, set in the editor's panel), or nil: then the order under Preferences
--- > Defensive priority is used. (A single number is a choice saved by an older version.)
function Notes.OwnOrder(note, entry)
	local choice = Notes.GetChoice(note, entry)
	if type(choice) == "table" then return #choice > 0 and choice or nil end
	if type(choice) == "number" and choice ~= -1 then return { choice } end
	return nil
end

--- What this player is shown for a Defensive / Big defensive event, most preferred first:
--- their own order for the event, then their usual order for that kind of call.
function Notes.EventOrder(note, entry)
	local order, seen = {}, {}
	local function Add(list)
		for _, id in ipairs(list or {}) do
			if not seen[id] then
				seen[id] = true
				table.insert(order, id)
			end
		end
	end
	local event = Notes.GetEvent(entry.event)
	if event and event.fixed then
		-- "Healthstone" / "Health potion": the named one, then the other of the two, then
		-- the player's defensives in their order (not the big ones first). Which potions
		-- are healing potions the game does not say: they are the potions the player has
		-- put in their Defensive list.
		local stone, potions = { -5512 }, {}
		for _, id in ipairs(ns.DefPriority("defensive")) do
			local item = ns.DefItem(id)
			if item and not ns.HEALTHSTONES[item] then table.insert(potions, id) end
		end
		Add(entry.event == "potion" and potions or stone)
		Add(entry.event == "potion" and stone or potions)
		Add(ns.DefOrder("defensive"))
		return order
	end
	Add(Notes.OwnOrder(note, entry))
	Add(ns.DefOrder(event and event.category or "defensive"))
	return order
end

--------------------------------------------------------------------------------
-- View: the entries of a note that apply to this player, as spell/text entries
--

--------------------------------------------------------------------------------
-- A player's own time for a row of a note (the user, 2026-12-10 and 2026-12-15: the
-- author placed it a few seconds off for how this player plays). It is the player's own:
-- saved apart from the note (`ns.db.moves[note key][entry id] = { time, from }`), never
-- sent with it and kept when the note is updated, as long as the author has not moved
-- that row since (`from` is the note's time when the player set theirs). A call
-- (Defensive, Use CDs, a text) is nobody else's business. A cooldown planned for the
-- player matters to the plan, so its move is told to the note's authors at the next
-- ready check (Comms.lua), who take it into the note, keep the note's time, or let it be.

--- Does the row apply to this player, so that they may have a time of their own for it?
function Notes.IsMine(entry)
	if entry.kind == "event" and entry.event == "hold" then return false end
	return Notes.AppliesTo(entry, ns.PlayerName(), Notes.MyRole())
end

function Notes.OwnTime(note, entry)
	local byNote = ns.db.moves and ns.db.moves[note.key or ""]
	local move = byNote and byNote[entry.id]
	if not move then return nil end
	if move.from ~= entry.time or move.time == entry.time then
		byNote[entry.id] = nil -- the author moved the row since, or to where the player had it
		return nil
	end
	return move.time
end

--- `time`: seconds from the start of the row's phase; nil takes the own time away.
function Notes.SetOwnTime(note, entry, time)
	ns.db.moves = ns.db.moves or {}
	local key = note.key or ""
	ns.db.moves[key] = ns.db.moves[key] or {}
	if time == nil or math.abs(time - entry.time) < 0.5 then
		ns.db.moves[key][entry.id] = nil
	else
		ns.db.moves[key][entry.id] = { time = time, from = entry.time }
	end
	ns:Send("TIMELINES_CHANGED")
end

--- The player's moved cooldowns in a note: { { entry, time } }, to tell its authors.
function Notes.MovedCooldowns(note)
	local list = {}
	for _, e in ipairs(note.entries) do
		if e.kind == "cd" then
			local own = Notes.IsMine(e) and Notes.OwnTime(note, e)
			if own then table.insert(list, { entry = e, time = own }) end
		end
	end
	return list
end

local function CopyWarnings(from, to)
	to.warn, to.early, to.sound = from.warn, from.early, from.sound
end

--- The reminder a tank gets of an external somebody casts on them: "Ironbark from Kalle",
--- read out and counted down as chosen on the Cooldowns tab (the user, 2027-01-01).
function Notes.Incoming(spellID, from)
	local info = C_Spell.GetSpellInfo(spellID)
	return {
		kind = "text", external = true, color = INCOMING_COLOR, icon = info and info.iconID,
		text = (info and info.name or "External") .. " from " .. from,
		word = ns.VoiceData and ns.VoiceData.spells[spellID], -- the recorded voice says the spell
	}
end

--- Is the row an external for this player to receive?
function Notes.IsOnMe(entry, myName)
	return entry.kind == "cd" and entry.target ~= nil
		and Notes.ShortName(entry.target) == Notes.ShortName(myName or ns.PlayerName())
end

function Notes.BuildView(note, myName, myRole)
	myName = myName or ns.PlayerName()
	myRole = myRole or Notes.MyRole()
	local entries = {}
	local me = Notes.ShortName(myName) == Notes.ShortName(ns.PlayerName())
	for _, e in ipairs(note.entries) do
		if Notes.AppliesTo(e, myName, myRole) then
			local v = { id = e.id, time = e.time, phase = e.phase, fromNote = true }
			-- The player's own time for the row, if they set one.
			local own = me and not (e.kind == "event" and e.event == "hold") and Notes.OwnTime(note, e)
			if own then v.time = own end
			if e.kind == "cd" then
				v.kind, v.spellID = "spell", e.spellID
				-- How long it is away after a use, as the plan assumes: a spell that is also
				-- one of the player's defensives is kept for this use (Engine.Saved).
				v.cdLength = Notes.CooldownLength((Notes.FindPlayer(note, myName)), e.spellID)
				-- Read out before anything else: a raid cooldown or an external (ns.Speech).
				local data = ns.GameData.cooldowns and ns.GameData.cooldowns[e.spellID]
				if data and (data.kind == "raid" or data.kind == "external") then v.rank = 1 end
				if e.target then
					v.label = (C_Spell.GetSpellName(e.spellID) or "Spell") .. " on " .. Notes.ShortName(e.target)
					v.target = e.target -- their raid frame lights up (TargetGlow.lua)
				end
				CopyWarnings(e, v)
			elseif e.kind == "event" and e.event == "hold" then
				-- Text only, no countdown: appears HOLD_LEAD s early and stays HOLD_SHOW s.
				v.kind, v.text, v.color = "text", Notes.EventLabel(e), HOLD_COLOR
				-- The recorded voice has the two minute one only.
				if (not e.text or e.text == "") and (e.cds or 120) == 120 then v.word = "ev_hold" end
				v.time = math.max(0, e.time - Notes.HOLD_LEAD)
				v.warn, v.early, v.sound = 0, nil, e.sound or "NONE" -- text only: silent unless chosen
				v.noNumber, v.showFor = true, Notes.HOLD_SHOW
			elseif e.kind == "event" and Notes.GetEvent(e.event) and Notes.GetEvent(e.event).category
				and #Notes.EventOrder(note, e) > 0 then
				-- Big defensive, Defensive or Use CDs: the first spell of the player's order
				-- that is ready is shown, and the choice follows the cooldowns (as for an
				-- own Defensive moment). Use CDs with none ready is the plain "Use CDs".
				local order = Notes.EventOrder(note, e)
				v.kind, v.role, v.defList, v.spellID = "spell", "def", order, order[1]
				v.rank = e.event == "big" and 2 or ((e.event == "defensive" or Notes.GetEvent(e.event).fixed) and 4 or 3)
				if e.event == "offensive" then
					v.noneText, v.noneWord = Notes.GetEvent(e.event).label, "ev_offensive"
					v.useCDs = true -- the player's tracked spells are saved for it (Tracker)
				end
				CopyWarnings(e, v)
			elseif e.kind == "event" then
				do
					local event = Notes.GetEvent(e.event)
					v.kind, v.text = "text", (e.text and e.text ~= "") and e.text or (event and event.label or "?")
					v.color = { 1, 1, 1 }
					if event and (not e.text or e.text == "") then v.word = "ev_" .. event.key end
					v.rank = e.event == "big" and 2 or (e.event == "defensive" and 4 or 3)
					if e.event == "offensive" then v.useCDs = true end
				end
				CopyWarnings(e, v)
			elseif e.kind == "text" then
				v.kind, v.text, v.color = "text", e.text, e.color
				CopyWarnings(e, v)
			end
			if v.kind then table.insert(entries, v) end
		elseif e.tell ~= false and Notes.IsOnMe(e, myName) and me and ns.IsTankSpec() then
			-- A tank is told as of any cooldown, or not at all: their own choice.
			if ns.AnnouncesExternals() then
				local v = Notes.Incoming(e.spellID, Notes.ShortName(e.who) or "?")
				v.id, v.time, v.phase, v.fromNote = e.id, e.time, e.phase, true
				table.insert(entries, v)
			end
		elseif e.tell ~= false and Notes.IsOnMe(e, myName) then
			-- I am the target of someone's external: a quiet text line, like a hold call.
			table.insert(entries, {
				id = e.id, phase = e.phase, fromNote = true, kind = "text", color = INCOMING_COLOR,
				text = (C_Spell.GetSpellName(e.spellID) or "External") .. " from " .. (Notes.ShortName(e.who) or "?"),
				time = math.max(0, e.time - Notes.HOLD_LEAD),
				warn = 0, sound = "NONE", noNumber = true, showFor = Notes.HOLD_SHOW,
			})
		end
	end
	table.sort(entries, function(a, b)
		local pa, pb = a.phase or 1, b.phase or 1
		if pa ~= pb then return pa < pb end
		if a.time == b.time then return a.id < b.id end
		return a.time < b.time
	end)
	return entries
end

--- Entries of a note this player has to choose a spell for (Defensive / Big / Use CDs).
function Notes.MyChoiceEntries(note)
	local list = {}
	local me, role = ns.PlayerName(), Notes.MyRole()
	for _, e in ipairs(note.entries) do
		local event = e.kind == "event" and Notes.GetEvent(e.event)
		if event and event.category and Notes.AppliesTo(e, me, role) then
			table.insert(list, e)
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Roster cooldowns (raid leader's planning)
--
-- Roster player: { name, class = token, role = "TANK"|"HEALER"|"DAMAGER", specID = nil|id,
--   cds = { [spellID] = { cd = seconds override, talents = { [talentSpellID] = true|false } } } }

local function Contains(list, value)
	for _, v in ipairs(list) do
		if v == value then return true end
	end
	return false
end

--- Specs a roster player may be: their spec if set, else every spec of the class with their role.
local function PossibleSpecs(player)
	if player.specID then return { player.specID } end
	local class = ns.GetClassByToken(player.class)
	local list = {}
	if class then
		for _, spec in ipairs(ns.GetClassSpecs(class.id)) do
			if spec.role == player.role then table.insert(list, spec.id) end
		end
	end
	return list
end

--- Planned cooldowns this roster player has, sorted by spell ID.
function Notes.PlayerCooldowns(player)
	local list = {}
	local specs = PossibleSpecs(player)
	for spellID, data in pairs(ns.GameData.cooldowns) do
		if data.class == player.class then
			local ok = not data.specs
			if data.specs then
				for _, specID in ipairs(specs) do
					if Contains(data.specs, specID) then ok = true end
				end
			end
			if ok then table.insert(list, spellID) end
		end
	end
	table.sort(list)
	return list
end

--- Is a talent counted for this player? Choice-node talents are off unless the leader ticks them.
function Notes.TalentTaken(player, spellID, talent)
	local override = player.cds and player.cds[spellID]
	if override and override.talents and override.talents[talent.spellID] ~= nil then
		return override.talents[talent.spellID]
	end
	if talent.specs and player.specID and not Contains(talent.specs, player.specID) then
		return false
	end
	return not talent.choice
end

function Notes.SetTalentTaken(player, spellID, talentSpellID, taken)
	player.cds = player.cds or {}
	player.cds[spellID] = player.cds[spellID] or {}
	player.cds[spellID].talents = player.cds[spellID].talents or {}
	player.cds[spellID].talents[talentSpellID] = taken
end

--- The planned cooldowns of `note` that a talent shortens, one row per player and spell
--- ({ player, spellID, data, talents }), in the order of the note's players.
function Notes.TalentRows(note)
	local rows, seen, place = {}, {}, {}
	for index, player in ipairs(note.players or {}) do place[player] = index end
	for _, entry in ipairs(note.entries or {}) do
		local data = entry.kind == "cd" and ns.GameData.cooldowns[entry.spellID] or nil
		local player = data and entry.who and Notes.FindIn(note.players, entry.who) or nil
		local key = player and (player.name .. ":" .. entry.spellID)
		if data and player and key and not seen[key] then
			seen[key] = true
			local talents = {}
			for _, talent in ipairs(data.talents) do
				if not (talent.specs and player.specID and not Contains(talent.specs, player.specID)) then
					table.insert(talents, talent)
				end
			end
			if #talents > 0 then
				table.insert(rows, { player = player, spellID = entry.spellID, data = data, talents = talents })
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.player ~= b.player then return place[a.player] < place[b.player] end
		return a.data.name < b.data.name
	end)
	return rows
end

local function DefaultKey(player) return Notes.ShortName(player.name):lower() end

--- Keeps what the note says of its players' talents for later imports, per player name
--- (ns.db.talentDefaults[name] = { class, cds = { [spellID] = { [talentID] = taken } } };
--- the leader's own, never sent). Returns the number of players kept.
function Notes.SaveTalentDefaults(note)
	ns.db.talentDefaults = ns.db.talentDefaults or {}
	local players, count = {}, 0
	for _, row in ipairs(Notes.TalentRows(note)) do
		local key = DefaultKey(row.player)
		local kept = ns.db.talentDefaults[key]
		if not kept or kept.class ~= row.player.class then
			kept = { class = row.player.class, cds = {} }
			ns.db.talentDefaults[key] = kept
		end
		kept.cds[row.spellID] = kept.cds[row.spellID] or {}
		for _, talent in ipairs(row.talents) do
			kept.cds[row.spellID][talent.spellID] = Notes.TalentTaken(row.player, row.spellID, talent) and true or false
		end
		if not players[key] then players[key], count = true, count + 1 end
	end
	return count
end

--- Sets the kept talents on the players of a note that was just imported. Returns the
--- number of players something was kept for.
function Notes.ApplyTalentDefaults(note)
	local all, count = ns.db and ns.db.talentDefaults, 0
	if not all then return 0 end
	for _, player in ipairs(note.players or {}) do
		local kept = all[DefaultKey(player)]
		if kept and kept.class == player.class then
			count = count + 1
			for spellID, talents in pairs(kept.cds) do
				for talentID, taken in pairs(talents) do
					Notes.SetTalentTaken(player, spellID, talentID, taken)
				end
			end
		end
	end
	return count
end

--- Cooldown length in seconds for a roster player: override, else base minus taken talents.
function Notes.CooldownLength(player, spellID)
	local data = ns.GameData.cooldowns[spellID]
	if not data then return 0 end
	local override = player and player.cds and player.cds[spellID]
	if override and override.cd then return override.cd end
	local length = data.cd
	if player then
		for _, talent in ipairs(data.talents) do
			if Notes.TalentTaken(player, spellID, talent) then
				length = length - talent.reduce
			end
		end
	end
	return math.max(1, length)
end

--- The player called `name` (realm ignored) in a list of players, and its index.
function Notes.FindIn(list, name)
	local short = Notes.ShortName(name)
	for i, p in ipairs(list or {}) do
		if Notes.ShortName(p.name) == short then return p, i end
	end
end

--- The note's own record of a player.
function Notes.FindPlayer(note, name)
	return Notes.FindIn(note and note.players, name)
end

--- Is entry.who a player name (not "all" or a role)?
function Notes.IsPlayerTarget(who)
	return who ~= nil and Notes.TARGET_LABELS[who] == nil
end

function Notes.CopyPlayer(player)
	local copy = { name = player.name, class = player.class, role = player.role, specID = player.specID }
	if player.cds then
		copy.cds = {}
		for spellID, data in pairs(player.cds) do
			local c = { cd = data.cd }
			if data.talents then
				c.talents = {}
				for talentID, taken in pairs(data.talents) do c.talents[talentID] = taken end
			end
			copy.cds[spellID] = c
		end
	end
	return copy
end

function Notes.CopyPlayers(list)
	local copy = {}
	for _, p in ipairs(list or {}) do table.insert(copy, Notes.CopyPlayer(p)) end
	return copy
end

--- Add a copy of `player` to the note unless someone with that name is already in it.
function Notes.AddPlayer(note, player)
	note.players = note.players or {}
	local existing = Notes.FindIn(note.players, player.name)
	if existing then return existing, false end
	local copy = Notes.CopyPlayer(player)
	table.insert(note.players, copy)
	return copy, true
end

function Notes.RemovePlayer(note, player)
	for i, p in ipairs(note.players or {}) do
		if p == player then
			table.remove(note.players, i)
			return
		end
	end
end

--- Entries of the note addressed to this player by name.
function Notes.EntriesFor(note, name)
	local list = {}
	local short = Notes.ShortName(name)
	for _, e in ipairs(note.entries) do
		for _, who in ipairs(Notes.Targets(e)) do
			if Notes.IsPlayerTarget(who) and Notes.ShortName(who) == short then
				table.insert(list, e)
				break
			end
		end
	end
	return list
end

--- Players from `pool` who could take over `player`'s place in the note: same class, no
--- entries of their own in the note, and able to have every cooldown assigned to `player`.
--- A player whose role in the group is not the one the note has for them (a DPS who went
--- healer; `was` / `fromGroup` set by Roster.GroupPlayers) counts in the new role, also
--- with entries of their own: those they can no longer cast are for Notes.Impossible.
function Notes.SwapCandidates(note, player, pool)
	local needed = {}
	for _, e in ipairs(Notes.EntriesFor(note, player.name)) do
		if e.kind == "cd" then needed[e.spellID] = true end
	end
	local list, seen = {}, { [Notes.ShortName(player.name) or ""] = true }
	for _, candidate in ipairs(pool) do
		local short = Notes.ShortName(candidate.name)
		if short and not seen[short] and candidate.class == player.class then
			seen[short] = true
			-- The note's own record of the candidate wins (the leader may have set talents there).
			local record = Notes.FindPlayer(note, candidate.name) or candidate
			if record ~= candidate and (candidate.was or candidate.fromGroup) and candidate.role ~= record.role then
				local now = Notes.CopyPlayer(record)
				now.role, now.specID, now.was = candidate.role, candidate.specID, record.role
				record = now
			end
			local free = #Notes.EntriesFor(note, candidate.name) == 0 or record.was ~= nil
			local has = {}
			for _, spellID in ipairs(Notes.PlayerCooldowns(record)) do has[spellID] = true end
			local ok = true
			for spellID in pairs(needed) do
				if not has[spellID] then ok = false end
			end
			if ok and free then table.insert(list, record) end
		end
	end
	return list
end

local function Deep(value)
	if type(value) ~= "table" then return value end
	local copy = {}
	for k, v in pairs(value) do copy[k] = Deep(v) end
	return copy
end

--- Before a player who changed role takes someone's place (a DPS who goes healer for a
--- while), the note is kept as it was: `note.before` = { player, was, now, missing,
--- entries, players }. Never sent or exported. When that player is back in the old role
--- (or gone) the leader is asked whether to go back to it (Notes.Restore), and plans on
--- from there: whoever comes instead of the lost healer may be another class. One copy
--- only: a second such swap keeps the first, so going back undoes both.
function Notes.KeepBefore(note, newPlayer, oldName)
	if note.before then return end
	note.before = {
		player = Notes.ShortName(newPlayer.name), was = newPlayer.was, now = newPlayer.role,
		missing = Notes.ShortName(oldName),
		entries = Deep(note.entries), players = Deep(note.players or {}),
	}
end

--- Back to the note as it was before the swap; what was changed in it since is lost.
--- Entries that are still there keep their tables (a selected entry stays valid).
function Notes.Restore(note)
	local before = note.before
	if not before then return false end
	local byId = {}
	for _, e in ipairs(note.entries) do byId[e.id] = e end
	local entries = {}
	for _, saved in ipairs(before.entries) do
		local e = byId[saved.id] or {}
		for k in pairs(e) do e[k] = nil end
		for k, v in pairs(saved) do e[k] = v end
		table.insert(entries, e)
	end
	note.entries, note.players, note.before = entries, before.players, nil
	return true
end

--- Give everything assigned to `oldName` to `newPlayer`. The old player stays in the
--- note's player list (benched), so swapping back later is one click too.
function Notes.SwapPlayer(note, oldName, newPlayer)
	if newPlayer.was then Notes.KeepBefore(note, newPlayer, oldName) end
	local old = Notes.FindPlayer(note, oldName)
	local new, added = Notes.AddPlayer(note, newPlayer)
	if not added and new ~= newPlayer and newPlayer.was and new.role ~= newPlayer.role then
		new.role, new.specID = newPlayer.role, newPlayer.specID -- the role they have in the group now
	end
	if old and not new.specID and new.class == old.class and new.role == old.role then
		new.specID = old.specID -- same class and role: assume the same spec until told otherwise
	end
	for _, e in ipairs(Notes.EntriesFor(note, oldName)) do
		Notes.RenameTarget(e, oldName, new.name)
	end
	-- Externals aimed at the old player follow to the new one, and their place in the
	-- battle res order.
	ns.Groups.Rename(note, oldName, new.name)
	local short = Notes.ShortName(oldName)
	for index, name in ipairs(note.res or {}) do
		if Notes.ShortName(name) == short then note.res[index] = new.name end
	end
	for _, e in ipairs(note.entries) do
		if e.target and Notes.ShortName(e.target) == short then e.target = new.name end
	end
	return new
end

--- How a Defensive / Big defensive / Use CDs event is drawn in the editor, so that it is
--- not taken for a spell of its own (the user, 2026-12-11): the icon of the spell this
--- player would be shown first for it (their own order for the event, then their CD
--- priority), or none: then a plain tile in `colour`. `tag` is the short word on it.
--- Returns nil for any other entry.
local CALL_LOOK = {
	defensive = { tag = "Def", colour = "callDefensive" },
	big = { tag = "Big", colour = "callBig" },
	offensive = { tag = "CDs", colour = "offensive" },
	heal = { tag = "Heal", colour = "callDefensive" },
}
function Notes.CallLook(note, entry)
	local event = entry.kind == "event" and Notes.GetEvent(entry.event)
	local look = event and event.category and CALL_LOOK[event.category]
	if not look then return nil end
	local first = Notes.EventOrder(note, entry)[1]
	local icon = first and ns.DefDisplay(first) or nil
	return { icon = icon, tag = look.tag, colour = ns.W.C[look.colour] }
end

--- The windows of damage of a note's boss that have no call for a defensive yet, in time
--- order: { phase, time, stop, level, event ("big" for extreme damage, else "defensive"),
--- abilities }. A window counts as covered when a Defensive or Big defensive for everyone
--- is planned from 5 s before it to its end. With `all`: every window, those that are
--- covered too, each with `covered` = the events that cover it (empty when none).
Notes.CALL_LEAD = 1 -- seconds before a hit begins that its call is placed

function Notes.DamageCalls(note, all)
	local list = {}
	for phase = 1, #ns.GetPhases(note) do
		for _, w in ipairs(ns.DamageWindows(note, phase)) do
			local covered, by = false, {}
			for _, e in ipairs(note.entries) do
				if e.kind == "event" and (e.event == "defensive" or e.event == "big") and (e.who or "all") == "all"
					and (e.phase or 1) == phase and e.time >= w.time - 5 and e.time <= w.stop then
					covered = true
					table.insert(by, e)
				end
			end
			if all or not covered then
				table.insert(list, { phase = phase, time = w.time, stop = w.stop, level = w.level, covered = by,
					event = w.level == "extreme" and "big" or "defensive", abilities = w.abilities })
			end
		end
	end
	return list
end

--- One window of Notes.DamageCalls as a line to read: when, how bad, what the boss casts,
--- and the call that would be added.
function Notes.DamageCallLabel(note, call, plain)
	local from = ns.FormatPhaseTime(note, call.phase, call.time)
	local what = #call.abilities > 0 and table.concat(call.abilities, ", ") or "no cast at a fixed time"
	return string.format(plain and "%s  %s damage (%s): \"%s\"" or "%s  %s damage (%s): add \"%s\"", from,
		call.level == "extreme" and "|cffff6060Extreme|r" or "|cfff2b84bLarge|r", what,
		call.event == "big" and "Big defensive" or "Defensive")
end

--- Make a copy of a note that is the player's own (for a raid leader whose raid has a note
--- that none of its authors is there to change): a new key, so it is another note to
--- everyone, and the player as its owner.
function Notes.CopyAsOwn(note)
	local copy = ns.CreateTimeline("note", note.encounterID, note.difficultyID)
	local function Deep(value)
		if type(value) ~= "table" then return value end
		local t = {}
		for k, v in pairs(value) do t[k] = Deep(v) end
		return t
	end
	copy.name = note.name .. " (my copy)"
	copy.phases, copy.length = Deep(note.phases), note.length
	copy.players = Deep(note.players or {})
	copy.entries = {}
	for _, e in ipairs(note.entries) do
		local entry = Deep(e)
		entry.id = nil
		ns.AddEntry(copy, entry)
	end
	copy.enabled = false
	return copy
end

--- Add the raid call of a window from Notes.DamageCalls to the note (for everyone, at the
--- start of the window). The entry has no id yet when the note is not saved.
function Notes.AddDamageCall(note, call)
	-- One second before the hit begins (the user, 2026-12-15): the call is "now".
	local entry = { kind = "event", event = call.event, who = "all", time = math.max(0, call.time - Notes.CALL_LEAD) }
	if #ns.GetPhases(note) > 1 then entry.phase = call.phase end
	table.insert(note.entries, entry) -- (sorted when the note is saved: no ids before that)
	return entry
end

--- Cooldowns planned for a player who cannot have them as the note has that player (the
--- spec, or the role where no spec is set): { entry, player }. Seen after a DPS took a
--- healer's place and still has rows from before.
function Notes.Impossible(note)
	local list, has = {}, {}
	for _, e in ipairs(note.entries) do
		local player = e.kind == "cd" and e.spellID and ns.GameData.cooldowns[e.spellID]
			and Notes.IsPlayerTarget(e.who) and Notes.FindPlayer(note, e.who)
		if player then
			if not has[player] then
				has[player] = {}
				for _, spellID in ipairs(Notes.PlayerCooldowns(player)) do has[player][spellID] = true end
			end
			if not has[player][e.spellID] then table.insert(list, { entry = e, player = player }) end
		end
	end
	return list
end

--- Uses of a cooldown that come sooner after the same player's previous use of it than
--- its cooldown allows, in time order: { entry, previous, at, gap, length }. Phases are
--- placed at their expected starts.
function Notes.Clashes(note)
	local uses = {}
	for _, e in ipairs(note.entries) do
		if e.kind == "cd" and e.who and e.spellID then
			local key = Notes.ShortName(e.who) .. ":" .. e.spellID
			uses[key] = uses[key] or {}
			table.insert(uses[key], { entry = e, at = ns.AbsoluteTime(note, e) })
		end
	end
	local clashes = {}
	for _, list in pairs(uses) do
		table.sort(list, function(a, b) return a.at < b.at end)
		for i = 2, #list do
			local entry = list[i].entry
			local length = Notes.CooldownLength(Notes.FindPlayer(note, entry.who), entry.spellID)
			local gap = list[i].at - list[i - 1].at
			if gap < length then
				table.insert(clashes, { entry = entry, previous = list[i - 1].entry, at = list[i].at, gap = gap, length = length })
			end
		end
	end
	table.sort(clashes, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		if a.entry.who ~= b.entry.who then return a.entry.who < b.entry.who end
		return a.entry.spellID < b.entry.spellID
	end)
	return clashes
end

--- Talents that would explain a clash: a talent the player is not set to have, which
--- shortens the cooldown enough for the planned use. One per player, spell and talent:
--- { { player, spellID, talent } }. Nothing for a cooldown whose length was typed in.
function Notes.TalentFixes(note)
	local fixes, seen = {}, {}
	for _, clash in ipairs(Notes.Clashes(note)) do
		local entry = clash.entry
		local player = Notes.FindPlayer(note, entry.who)
		local data = ns.GameData.cooldowns[entry.spellID]
		local typed = player and player.cds and player.cds[entry.spellID] and player.cds[entry.spellID].cd
		if player and data and not typed then
			for _, talent in ipairs(data.talents) do
				local key = Notes.ShortName(player.name) .. ":" .. entry.spellID .. ":" .. talent.spellID
				local forSpec = not (talent.specs and player.specID and not Contains(talent.specs, player.specID))
				if not seen[key] and forSpec and (talent.reduce or 0) > 0
					and not Notes.TalentTaken(player, entry.spellID, talent)
					and clash.gap >= clash.length - talent.reduce then
					seen[key] = true
					table.insert(fixes, { player = player, spellID = entry.spellID, talent = talent })
				end
			end
		end
	end
	return fixes
end

--- Is `who`'s `spellID` free to use at `time` into `phase` of `note`? Phases are placed
--- at their expected starts. Returns true, or false and a reason ("Ready at P2 0:45" /
--- "Blocks use at 3:30"). `ignore` is the entry being edited.
function Notes.IsAvailable(note, who, spellID, phase, time, ignore, length)
	length = length or Notes.CooldownLength(Notes.FindPlayer(note, who), spellID)
	local short = Notes.ShortName(who)
	local at = ns.PhaseStart(note, phase) + time
	for _, e in ipairs(note.entries) do
		if e ~= ignore and e.kind == "cd" and e.spellID == spellID and Notes.ShortName(e.who) == short then
			local used = ns.AbsoluteTime(note, e)
			if at >= used and at < used + length then
				local readyPhase, readyTime = ns.SplitTime(note, used + length)
				return false, "Ready at " .. ns.FormatPhaseTime(note, readyPhase, readyTime)
			end
			if at < used and at + length > used then
				return false, "Blocks use at " .. ns.FormatPhaseTime(note, e.phase, e.time)
			end
		end
	end
	return true
end
