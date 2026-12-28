-- Import/export: timelines as readable text that can be copy-pasted between players.
-- The same text is what raid notes are sent as over addon comms.
--
-- Format (one item per line, lines starting with # are comments):
--   # Crit Reminder v1
--   name=Fire dummy
--   kind=dummy            (dummy | custom | raid | note)
--   spec=63               (a specialization ID, or "all"; not used for notes)
--   length=5:00
--   0:45 spell 45438 @role=def @alts=235450,55342   (a defensive: the first of the list
--                         that is ready is shown; spell 0 = none chosen yet)
--   auto spell 365350 @early=10   (own timelines: reminded each time the cooldown is
--                                  ready, counted from when it is used; no fixed time)
--   boss=3470             (raid and note: encounter ID)
--   difficulty=15         (raid and note: 14 Normal, 15 Heroic, 16 Mythic, 17 LFR)
--   key=Name-12-1800000000  author=Name   (note only: identity, so an update replaces it)
--   phase=2:30 Stage One  (raid and note: one line per phase, expected length then name)
--   player=Kalle-Realm DEMONHUNTER DAMAGER 577 196718/+389783   (note only: one line per
--                         player: name, class, role, spec ID or 0, then per cooldown the
--                         leader's choices: /c180 = length override, /+id /-id = talent on/off)
--   0:30 spell 190319
--   1:10 item 212265 @warn=5
--   1:20 item trinket1    (trinket1 | trinket2: whatever is equipped in that trinket slot)
--   1:25 spell 190319 @early=10 @warn=5
--   2:47 text Move to green @color=4dff4d @sound=READY_CHECK
--   3:00 spell 45438 @label=Ice Block NOW
-- Note entries:
--   1:10 cd 196718 @who=Kalle @cd=180 @talents=389783 @id=12
--   1:20 cd 33206 @who=Mia @on=Olle @cd=180 @id=15       (external: @on = the target;
--                                                         @tell=0 = do not tell the target)
--   1:30 event defensive @who=all @text=Big hit @id=13   (defensive | big | offensive | hold)
--   2:00 text Healers spread @who=HEALER @id=14
--
-- Options come after " @" and are key=value: early (heads-up, seconds), warn
-- (countdown seconds, 0 = off; missing = default), sound (SOUNDKIT name
-- or NONE), color (hex rrggbb, text only), label (display text for spell/item),
-- who (all, TANK, HEALER, DAMAGER or a player name), cd (planned cooldown length),
-- talents (talent spell IDs the plan assumes), text (event text), id (entry id),
-- ph (phase number; times count from the start of that phase; missing = 1).
local _, ns = ...

local IE = {}
ns.ImportExport = IE

local HEADER = "# Crit Reminder v1"
local IMPORTABLE_KINDS = { dummy = true, custom = true, raid = true, note = true }

local function ColorToHex(c)
	return string.format("%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
		math.floor(c[3] * 255 + 0.5))
end

local function HexToColor(hex)
	local r, g, b = hex:match("^#?(%x%x)(%x%x)(%x%x)$")
	if not r then return nil end
	return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255 }
end

local function Trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Talent spell IDs the plan assumes for a cd entry: from the note's player list if the
--- player is in it, else what came with the entry.
function IE.AssumedTalents(note, entry)
	local player = ns.Notes.FindPlayer(note, entry.who)
	local data = ns.GameData.cooldowns[entry.spellID]
	if not player or not data then return entry.talents or {} end
	local list = {}
	for _, talent in ipairs(data.talents) do
		if ns.Notes.TalentTaken(player, entry.spellID, talent) then
			table.insert(list, talent.spellID)
		end
	end
	return list
end

--- Planned cooldown length for a cd entry (note's player list, else what came with the entry).
function IE.AssumedCooldown(note, entry)
	local player = ns.Notes.FindPlayer(note, entry.who)
	if player then return ns.Notes.CooldownLength(player, entry.spellID) end
	return entry.cd or ns.Notes.CooldownLength(nil, entry.spellID)
end

local ROLES = { TANK = true, HEALER = true, DAMAGER = true }

local function SortedKeys(t)
	local keys = {}
	for k in pairs(t) do table.insert(keys, k) end
	table.sort(keys)
	return keys
end

--- "Kalle-Realm DEMONHUNTER DAMAGER 577 196718/c180/+389783"
local function PlayerLine(p)
	local parts = { p.name, p.class, p.role, tostring(p.specID or 0) }
	local cds = {}
	for _, spellID in ipairs(SortedKeys(p.cds or {})) do
		local data = p.cds[spellID]
		local token = tostring(spellID)
		if data.cd then token = token .. "/c" .. data.cd end
		for _, talentID in ipairs(SortedKeys(data.talents or {})) do
			token = token .. (data.talents[talentID] and "/+" or "/-") .. talentID
		end
		if token ~= tostring(spellID) then table.insert(cds, token) end
	end
	if #cds > 0 then table.insert(parts, table.concat(cds, ",")) end
	return table.concat(parts, " ")
end

local function ParsePlayer(value)
	local name, class, role, spec, rest = value:match("^(%S+)%s+(%u+)%s+(%u+)%s+(%d+)%s*(.*)$")
	if not name then return nil end
	local player = { name = name, class = class, role = ROLES[role] and role or "DAMAGER" }
	if tonumber(spec) > 0 then player.specID = tonumber(spec) end
	for token in rest:gmatch("[^,%s]+") do
		local spellID = tonumber(token:match("^(%d+)"))
		if spellID then
			local data = {}
			for kind, id in token:gmatch("/([c%+%-])(%d+)") do
				if kind == "c" then
					data.cd = tonumber(id)
				else
					data.talents = data.talents or {}
					data.talents[tonumber(id)] = kind == "+"
				end
			end
			player.cds = player.cds or {}
			player.cds[spellID] = data
		end
	end
	return player
end

function IE.Export(timeline)
	local isNote = timeline.kind == "note"
	local lines = {
		HEADER,
		"name=" .. timeline.name,
		"kind=" .. timeline.kind,
		"length=" .. ns.FormatTime(timeline.length),
	}
	if not isNote then
		table.insert(lines, "spec=" .. (timeline.specID and tostring(timeline.specID) or "all"))
	end
	if timeline.encounterID then
		table.insert(lines, "boss=" .. timeline.encounterID)
		table.insert(lines, "difficulty=" .. (timeline.difficultyID or 15))
	end
	if isNote then
		if timeline.key then table.insert(lines, "key=" .. timeline.key) end
		if timeline.author then table.insert(lines, "author=" .. timeline.author) end
		-- Who else may change and send it (older versions skip the line).
		local co = ns.Notes.CoAuthors(timeline)
		if #co > 0 then table.insert(lines, "authors=" .. table.concat(co, ",")) end
		-- Who resurrects in combat, in order (BattleRes.lua).
		if timeline.res and #timeline.res > 0 then table.insert(lines, "res=" .. table.concat(timeline.res, ",")) end
		-- Where the raid splits into groups (Groups.lua).
		for _, line in ipairs(ns.Groups.Lines(timeline)) do table.insert(lines, line) end
		-- The plan is worked out again when a healer dies (Backup.lua).
		if timeline.backup then table.insert(lines, "backup=" .. (timeline.backup.lead or 5)) end
	end
	if ns.IsPhased(timeline) then
		local fixed = {}
		for i, p in ipairs(ns.GetPhases(timeline)) do
			table.insert(lines, "phase=" .. ns.FormatTime(p.length) .. " " .. p.name)
			if p.fixed then table.insert(fixed, i) end
		end
		-- Phases that start on a timer; a line of its own, which older versions skip.
		if #fixed > 0 then table.insert(lines, "fixed=" .. table.concat(fixed, ",")) end
	end
	if isNote then
		for _, p in ipairs(timeline.players or {}) do
			table.insert(lines, "player=" .. PlayerLine(p))
		end
	end
	-- Timed entries, then the automatic ones ("auto" instead of a time).
	local all = {}
	for _, e in ipairs(timeline.entries) do table.insert(all, e) end
	for _, e in ipairs(timeline.autos or {}) do table.insert(all, e) end
	for _, e in ipairs(all) do
		local line = (e.auto and "auto" or ns.FormatTime(e.time)) .. " " .. e.kind .. " "
		if e.kind == "spell" or e.kind == "cd" then
			line = line .. (e.spellID or 0) -- 0: a defensive with no spell chosen yet
		elseif e.kind == "item" then
			local slot = ns.ItemSlot(e.itemID)
			line = line .. (slot and ("trinket" .. (slot - 12)) or e.itemID)
		elseif e.kind == "event" then
			line = line .. e.event
		else
			line = line .. (e.text or "")
		end
		if e.kind == "cd" or e.kind == "event" or (isNote and e.kind == "text") then
			line = line .. " @who=" .. (e.who or "all")
			if e.kind ~= "cd" and e.also and #e.also > 0 and (e.who or "all") ~= "all" then
				line = line .. " @also=" .. table.concat(e.also, ",")
			end
		end
		if e.kind == "cd" then
			if e.target then line = line .. " @on=" .. e.target end
			if e.target and e.tell == false then line = line .. " @tell=0" end
			line = line .. " @cd=" .. IE.AssumedCooldown(timeline, e)
			local talents = IE.AssumedTalents(timeline, e)
			if #talents > 0 then line = line .. " @talents=" .. table.concat(talents, ",") end
		end
		if e.kind == "event" and e.text and e.text ~= "" then line = line .. " @text=" .. e.text end
		if e.kind == "event" and e.event == "hold" and e.cds and e.cds ~= 120 then line = line .. " @cds=" .. e.cds end
		if e.early then line = line .. " @early=" .. e.early end
		if e.warn then line = line .. " @warn=" .. e.warn end
		if e.sound then line = line .. " @sound=" .. e.sound end
		if e.kind == "text" and e.color then line = line .. " @color=" .. ColorToHex(e.color) end
		if e.label and (e.kind == "spell" or e.kind == "item") then line = line .. " @label=" .. e.label end
		if e.kind == "spell" and e.role then line = line .. " @role=" .. e.role end
		if e.role == "def" and e.alts and #e.alts > 0 then line = line .. " @alts=" .. table.concat(e.alts, ",") end
		if e.auto and e.holdText and e.holdText ~= "" then line = line .. " @hold=" .. e.holdText end
		if not isNote and e.voice then line = line .. " @voice=" .. e.voice end
		if not isNote and e.phrase then line = line .. " @phrase=" .. e.phrase end
		if e.phase and e.phase > 1 then line = line .. " @ph=" .. e.phase end
		if isNote then line = line .. " @id=" .. e.id end
		table.insert(lines, line)
	end
	return table.concat(lines, "\n")
end

local OPTION_START = "%s+@%a+="

--- Split "main text @key=value @key2=value2" into main text and options.
--- Only " @word=" starts an option, so text like "Stack @ boss" stays intact.
local function SplitOptions(line)
	local first = line:find(OPTION_START)
	if not first then return line, {} end
	local main = line:sub(1, first - 1)
	local rest = line:sub(first)
	local options = {}
	while rest ~= "" do
		local _, keyEnd, key = rest:find("^%s+@(%a+)=")
		if not keyEnd then break end
		rest = rest:sub(keyEnd + 1)
		local nextStart = rest:find(OPTION_START)
		local value = nextStart and rest:sub(1, nextStart - 1) or rest
		options[key:lower()] = Trim(value)
		rest = nextStart and rest:sub(nextStart) or ""
	end
	return main, options
end

local function ParseEntry(line)
	local main, options = SplitOptions(line)

	local timeText, kind, value = main:match("^(%S+)%s+(%a+)%s*(.*)$")
	if not timeText then return nil, "cannot read the line" end
	local auto = timeText:lower() == "auto"
	local t = auto and 0 or ns.ParseTime(timeText)
	if not t then return nil, "invalid time '" .. timeText .. "'" end
	kind = kind:lower()
	value = Trim(value)
	if auto and kind ~= "spell" then return nil, "only spells can be tracked automatically (auto spell ...)" end

	local entry = { time = t, kind = kind }
	if auto then
		entry.auto = true
		if options.hold and options.hold ~= "" then entry.holdText = options.hold end
	end
	if kind == "spell" and (options.role == "def" or options.role == "util") then entry.role = options.role end
	-- Own voice and phrase of an entry (own timelines).
	if options.voice and options.voice:match("^%l+$") then entry.voice = options.voice end
	if options.phrase == "cast" or options.phrase == "use" or options.phrase == "name" or options.phrase == "auto" then
		entry.phrase = options.phrase
	end
	if kind == "spell" or kind == "item" then
		local id = tonumber(value)
		local trinket = kind == "item" and tonumber(value:lower():match("^trinket([12])$"))
		if trinket then id = -(12 + trinket) end
		if not id then return nil, "missing " .. kind .. " ID" end
		if kind == "spell" then entry.spellID = id else entry.itemID = id end
		if kind == "spell" and id == 0 then
			if entry.role ~= "def" or auto then return nil, "missing spell ID" end
			entry.spellID = nil
		end
		-- A defensive: the other spells of its list, in order.
		if entry.role == "def" and entry.spellID and options.alts then
			local alts = {}
			for alt in options.alts:gmatch("%-?%d+") do
				if #alts < ns.MAX_DEFENSIVES - 1 then table.insert(alts, tonumber(alt)) end
			end
			if #alts > 0 then entry.alts = alts end
		end
		if options.label and options.label ~= "" then entry.label = options.label end
	elseif kind == "text" then
		if value == "" then return nil, "empty text" end
		entry.text = value
		entry.color = options.color and HexToColor(options.color) or { 1, 1, 1 }
	elseif kind == "cd" then
		local id = tonumber(value)
		if not id then return nil, "missing spell ID" end
		if not options.who or options.who == "" then return nil, "cooldown without @who" end
		entry.spellID, entry.who = id, options.who
		entry.cd = tonumber(options.cd)
		if options.on and options.on ~= "" then
			entry.target = options.on
			if options.tell == "0" then entry.tell = false end
		end
		entry.talents = {}
		for talent in (options.talents or ""):gmatch("%d+") do
			table.insert(entry.talents, tonumber(talent))
		end
	elseif kind == "event" then
		if not ns.Notes.GetEvent(value:lower()) then return nil, "unknown raid event '" .. value .. "'" end
		entry.event = value:lower()
		if options.text and options.text ~= "" then entry.text = options.text end
		local cds = tonumber(options.cds)
		if entry.event == "hold" and (cds == 90 or cds == 180) then entry.cds = cds end
	else
		return nil, "unknown type '" .. kind .. "' (spell, item, text, cd or event)"
	end
	if options.who and options.who ~= "" and (kind == "event" or kind == "text") then
		local targets = { options.who }
		for who in (options.also or ""):gmatch("[^,]+") do table.insert(targets, who) end
		ns.Notes.SetTargets(entry, targets)
	end
	if options.ph then
		local n = tonumber(options.ph)
		if not n or n < 1 or n ~= math.floor(n) then return nil, "invalid phase '" .. options.ph .. "'" end
		entry.phase = n > 1 and n or nil
	end
	if options.id then
		entry.id = tonumber(options.id)
	end
	if options.warn then
		local n = tonumber(options.warn)
		if n then entry.warn = ns.Clamp(math.floor(n + 0.5), 0, ns.MAX_WARN) end
	end
	if options.early then
		local n = tonumber(options.early)
		if n and n >= 1 then entry.early = ns.Clamp(math.floor(n + 0.5), 1, ns.MAX_EARLY) end
	end
	if options.sound then
		entry.sound = options.sound:upper()
	end
	return entry
end

--------------------------------------------------------------------------------
-- Plans pasted from a raid planner (Viserio and others export this text; raid leaders
-- paste it in chat):
--   EncounterID:3429;Difficulty:Mythic;Name:Coiled Altar
--   time:68;ph:2;tag:Kalle;spellid:102342;glowunit:Olle;
-- One line per assignment: seconds into the phase, the phase (2.5 = the intermission
-- after stage two), who, the spell, and for an external its target. It becomes a raid
-- note; the players' classes and specs are worked out from their cooldowns.
--

local PLANNER_DIFFICULTY = { lfr = 17, normal = 14, heroic = 15, mythic = 16 }

--- The boss's phases with the number a planner gives each: stages count 1, 2, 3 and an
--- intermission is the stage before it and a half.
local function PlannerPhases(encounterID, difficultyID)
	local phases, numbers, stage = ns.DefaultPhases(encounterID, difficultyID), {}, 0
	for i, phase in ipairs(phases) do
		if phase.name == "Intermission" then
			numbers[stage + 0.5] = i
		else
			stage = stage + 1
			numbers[stage] = i
		end
	end
	return phases, numbers
end

local function RoleOfSpec(specID, cooldownKind)
	local role = specID and GetSpecializationRoleByID and GetSpecializationRoleByID(specID)
	if ROLES[role] then return role end
	return cooldownKind == "healing" and "HEALER" or "DAMAGER"
end

-- Group names a planner writes in "tag:", and the note target they mean.
local PLANNER_GROUPS = {
	everyone = "all", all = "all",
	tank = "TANK", tanks = "TANK",
	healer = "HEALER", healers = "HEALER",
	dps = "DAMAGER", damager = "DAMAGER", damagers = "DAMAGER", damage = "DAMAGER",
}

-- Planners have no raid events of their own; the leader writes them as text. The rule
-- (the user, 2026-12-11): a text that is exactly one of these (compared without case,
-- spaces and punctuation) becomes the addon's event, so that every player gets their own
-- spell for it; any other text stays a text line (a raid warning).
local PLANNER_EVENTS = {
	defensive = "defensive", bigdefensive = "big", usecds = "offensive", dontusecds = "hold",
	healthstone = "healthstone", healthpotion = "potion", healthpot = "potion", healingpotion = "potion",
}
-- How the export writes them, and the note's targets.
local PLANNER_EVENT_TEXT = { defensive = "Defensive", big = "Big defensive", offensive = "Use CDs", hold = "Don't use CDs",
	healthstone = "Healthstone", potion = "Health potion" }
local PLANNER_TAG = { all = "Everyone", TANK = "Tanks", HEALER = "Healers", DAMAGER = "DPS" }

local function PlannerEvent(text)
	return text and PLANNER_EVENTS[(text:lower():gsub("[%s%p]", ""))]
end

local function ImportPlanner(text)
	local header, rows, errors = nil, {}, {}
	local lineNumber = 0
	for rawLine in (text .. "\n"):gmatch("(.-)\r?\n") do
		lineNumber = lineNumber + 1
		local fields, any = {}, false
		for key, value in rawLine:gmatch("(%a+):([^;]*)") do
			fields[key:lower()], any = Trim(value), true
		end
		if fields.encounterid then
			header = fields
		elseif any then
			fields.line = lineNumber
			table.insert(rows, fields)
		end
	end
	if not header then return nil, "No \"EncounterID:\" line." end
	local encounterID = tonumber(header.encounterid)
	local boss = ns.GetBoss(encounterID)
	if not boss then
		return nil, "This plan is for a boss that is not in the current raid (EncounterID " .. tostring(header.encounterid) .. ")."
	end
	local difficultyID = PLANNER_DIFFICULTY[(header.difficulty or ""):lower()] or 15
	local phases, numbers = PlannerPhases(encounterID, difficultyID)

	-- A plan with phase numbers the boss does not have: phases in the order of the numbers.
	local used, fits = {}, true
	for _, row in ipairs(rows) do
		row.ph = tonumber(row.ph) or 1
		used[row.ph] = true
		if not numbers[row.ph] then fits = false end
	end
	if not fits then
		phases, numbers = {}, {}
		for _, n in ipairs(SortedKeys(used)) do
			table.insert(phases, { name = "Phase " .. n, length = 60 })
			numbers[n] = #phases
		end
		if #phases > ns.MAX_PHASES then return nil, "At most " .. ns.MAX_PHASES .. " phases." end
	end

	local timeline = {
		kind = "note",
		name = ((header.name and header.name ~= "") and header.name or boss.name) .. " " .. ns.GetDifficulty(difficultyID).name,
		encounterID = encounterID, difficultyID = difficultyID,
		phases = phases, entries = {}, players = {}, length = 300,
		author = ns.PlayerName(),
	}
	-- A note of its own unless the player chooses one to replace (IE.CommitPlanner).
	timeline.key = (timeline.author or "?") .. "-planner-" .. encounterID .. "-" .. difficultyID .. "-" .. ns.NewId()
	timeline.fromPlanner = true
	-- Where each phase starts. Phases on a timer are planned on one running clock: a
	-- row that runs past the end of its phase belongs to the phase that has begun by then.
	local starts, total = {}, 0
	for i, phase in ipairs(phases) do
		starts[i] = total
		total = total + phase.length
	end
	for _, row in ipairs(rows) do
		local time, who = tonumber(row.time), row.tag
		local spellID = tonumber(row.spellid)
		if not time or time < 0 then
			table.insert(errors, "Line " .. row.line .. ": no time")
		elseif not who or who == "" then
			table.insert(errors, "Line " .. row.line .. ": no player (tag)")
		elseif not spellID and (not row.text or row.text == "") then
			table.insert(errors, "Line " .. row.line .. ": no spell")
		else
			local index = numbers[row.ph]
			time = math.floor(time + 0.5)
			while phases[index + 1] and phases[index + 1].fixed and starts[index] + time >= starts[index + 1] do
				time = starts[index] + time - starts[index + 1]
				index = index + 1
			end
			local entry = { time = time, phase = index > 1 and index or nil }
			local group = PLANNER_GROUPS[who:lower()]
			local cooldown = spellID and ns.GameData.cooldowns[spellID]
			local event = not spellID and PlannerEvent(row.text)
			if event then
				entry.kind, entry.event, entry.who = "event", event, group or who
			elseif cooldown and not group then
				entry.kind, entry.spellID, entry.who, entry.talents = "cd", spellID, who, {}
				if row.glowunit and row.glowunit ~= "" then entry.target = row.glowunit end
				local player = ns.Notes.FindIn(timeline.players, who)
				if not player then
					local specID = cooldown.specs and #cooldown.specs == 1 and cooldown.specs[1] or nil
					table.insert(timeline.players, { name = who, class = cooldown.class, specID = specID,
						role = RoleOfSpec(specID, cooldown.kind) })
				elseif player.class ~= cooldown.class then
					table.insert(errors, "Line " .. row.line .. ": " .. who .. " has cooldowns of two classes")
				end
			else
				-- Not a cooldown the addon plans with (or for a whole group): a text line.
				entry.kind, entry.who, entry.color = "text", group or who, { 1, 1, 1 }
				entry.text = (row.text and row.text ~= "") and row.text
					or (spellID and C_Spell.GetSpellName(spellID)) or ("Spell " .. tostring(spellID))
			end
			table.insert(timeline.entries, entry)
			local phase = phases[index]
			if entry.time > phase.length then phase.length = entry.time end
		end
	end
	if #errors > 0 then return nil, table.concat(errors, "\n") end
	if #timeline.entries == 0 then return nil, "The plan has no assignments." end
	ns.SyncLength(timeline)
	-- What the leader has said of these players' talents in an earlier import.
	ns.Notes.ApplyTalentDefaults(timeline)
	return timeline
end

--- A raid note as the plan text raid planners export and read (what ImportPlanner reads):
--- a header line, then a row per assignment. Phases on a timer are written on one running
--- clock from the phase before them, as such a boss is planned.
function IE.ExportPlanner(timeline)
	local boss = ns.GetBoss(timeline.encounterID)
	local lines = { string.format("EncounterID:%d;Difficulty:%s;Name:%s", timeline.encounterID or 0,
		ns.GetDifficulty(timeline.difficultyID).name, boss and boss.name or timeline.name) }
	local phases = ns.GetPhases(timeline)
	local _, numbers = PlannerPhases(timeline.encounterID, timeline.difficultyID)
	local numberOf, count = {}, 0
	for number, index in pairs(numbers) do
		numberOf[index] = number
		count = count + 1
	end
	if count ~= #phases then numberOf = {} end -- phases of the leader's own making: 1, 2, 3
	local rows = {}
	for order, entry in ipairs(timeline.entries) do
		local index, time = entry.phase or 1, entry.time
		while index > 1 and phases[index].fixed do
			index = index - 1
			time = time + phases[index].length
		end
		-- A planner reads one target a row: a row with several becomes one row each.
		for _, who in ipairs(ns.Notes.Targets(entry)) do
			local row = string.format("time:%d;ph:%s;tag:%s;", time, tostring(numberOf[index] or index), PLANNER_TAG[who] or who)
			if entry.kind == "cd" then
				row = row .. "spellid:" .. entry.spellID .. ";"
				if entry.target then row = row .. "glowunit:" .. entry.target .. ";" end
			elseif entry.kind == "event" then
				row = row .. "text:" .. (PLANNER_EVENT_TEXT[entry.event] or entry.event) .. ";"
			else
				row = row .. "text:" .. ((entry.text or ""):gsub("[;\r\n]", " ")) .. ";"
			end
			table.insert(rows, { at = ns.AbsoluteTime(timeline, entry), order = order, text = row })
		end
	end
	table.sort(rows, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		return a.order < b.order
	end)
	for _, row in ipairs(rows) do table.insert(lines, row.text) end
	return table.concat(lines, "\n")
end

--- Parse text into a new timeline (not yet saved). Returns timeline or nil, error.
function IE.Import(text)
	if text:find("EncounterID:%s*%d+") then return ImportPlanner(text) end
	local timeline = { kind = "custom", name = "Imported", length = 300, entries = {} }
	local phases, fixedPhases
	local players = {}
	local errors = {}
	local lineNumber = 0
	local sawContent = false
	for rawLine in (text .. "\n"):gmatch("(.-)\r?\n") do
		lineNumber = lineNumber + 1
		local line = Trim(rawLine)
		if line ~= "" and not line:match("^#") then
			sawContent = true
			local key, value = line:match("^(%a+)=(.*)$")
			if key then
				key, value = key:lower(), Trim(value)
				if key == "name" and value ~= "" then
					timeline.name = value
				elseif key == "kind" then
					timeline.kind = IMPORTABLE_KINDS[value:lower()] and value:lower() or "custom"
				elseif key == "spec" then
					timeline.specID = tonumber(value)
				elseif key == "track" then
					-- Older form of "auto spell" lines: a list of spell IDs.
					timeline.autos = timeline.autos or {}
					for id in value:gmatch("%d+") do
						table.insert(timeline.autos, { time = 0, kind = "spell", spellID = tonumber(id), auto = true })
					end
				elseif key == "length" then
					timeline.length = ns.ParseTime(value) or timeline.length
				elseif key == "fixed" then
					fixedPhases = {}
					for n in value:gmatch("%d+") do fixedPhases[tonumber(n)] = true end
				elseif key == "phase" then
					local lengthText, phaseName = value:match("^(%S+)%s*(.*)$")
					local phaseLength = lengthText and ns.ParseTime(lengthText)
					if phaseLength then
						phases = phases or {}
						table.insert(phases, { name = phaseName ~= "" and phaseName or ("Phase " .. (#phases + 1)),
							length = ns.Clamp(phaseLength, 5, 1800) })
					else
						table.insert(errors, "Line " .. lineNumber .. ": invalid phase length")
					end
				elseif key == "player" then
					local player = ParsePlayer(value)
					if not player then
						table.insert(errors, "Line " .. lineNumber .. ": cannot read the player")
					elseif not ns.Notes.FindIn(players, player.name) then
						table.insert(players, player)
					end
				elseif key == "boss" then
					timeline.encounterID = tonumber(value)
				elseif key == "difficulty" then
					timeline.difficultyID = tonumber(value)
				elseif key == "key" and value ~= "" then
					timeline.key = value
				elseif key == "author" and value ~= "" then
					timeline.author = value
				elseif key == "authors" then
					timeline.authors = {}
					for name in value:gmatch("[^,]+") do table.insert(timeline.authors, Trim(name)) end
				elseif key == "res" then
					timeline.res = {}
					for name in value:gmatch("[^,]+") do table.insert(timeline.res, Trim(name)) end
				elseif key == "split" then
					ns.Groups.Read(timeline, value)
				elseif key == "backup" and tonumber(value) then
					timeline.backup = { lead = math.max(0, math.min(30, tonumber(value))) }
				end
			else
				local entry, err = ParseEntry(line)
				if entry and entry.auto then
					timeline.autos = timeline.autos or {}
					table.insert(timeline.autos, entry)
				elseif entry then
					table.insert(timeline.entries, entry)
				else
					table.insert(errors, "Line " .. lineNumber .. ": " .. err)
				end
			end
		end
	end
	if not sawContent then
		return nil, "Nothing to import."
	end
	if #errors > 0 then
		return nil, table.concat(errors, "\n")
	end
	local isRaid = timeline.kind == "raid" or timeline.kind == "note"
	if isRaid and not ns.GetBoss(timeline.encounterID) then
		return nil, "Unknown or missing boss (boss=" .. tostring(timeline.encounterID) .. ")."
	end
	if isRaid then
		timeline.difficultyID = ns.GetDifficulty(timeline.difficultyID or 15) and timeline.difficultyID or 15
	else
		timeline.encounterID, timeline.difficultyID = nil, nil
	end
	if timeline.kind == "note" then
		if timeline.autos then return nil, "A raid note cannot track cooldowns automatically (auto lines)." end
		timeline.specID = nil
		timeline.players = players
		timeline.key = timeline.key or ((timeline.author or "?") .. "-import-" .. math.floor(GetServerTime()))
	else
		timeline.key, timeline.author = nil, nil
	end
	for _, e in ipairs(timeline.entries) do
		local noteOnly = e.kind == "cd" or e.kind == "event"
		if noteOnly and timeline.kind ~= "note" then
			return nil, "Cooldown and raid event lines only belong in a raid note (kind=note)."
		end
		if timeline.kind == "note" and (e.kind == "spell" or e.kind == "item") then
			return nil, "A raid note cannot hold spell or potion lines; use cd lines."
		end
	end
	if isRaid then
		timeline.phases = phases
		if not phases then
			-- No phase lines: one phase covering the whole fight.
			timeline.length = ns.Clamp(timeline.length, 30, 1800)
			timeline.phases = { { name = "Fight", length = timeline.length } }
		end
		if #timeline.phases > ns.MAX_PHASES then return nil, "At most " .. ns.MAX_PHASES .. " phases." end
		for i, p in ipairs(timeline.phases) do
			if i > 1 and fixedPhases and fixedPhases[i] then p.fixed = true end
		end
		for _, e in ipairs(timeline.entries) do
			local index = e.phase or 1
			local p = timeline.phases[index]
			if not p then return nil, "An entry uses phase " .. e.phase .. ", but there are only " .. #timeline.phases .. "." end
			-- Not the phase before one on a timer: its length is when that one starts.
			local pinned = timeline.phases[index + 1] and timeline.phases[index + 1].fixed
			if e.time > p.length and not pinned then p.length = e.time end
		end
		ns.SyncLength(timeline)
		return timeline
	end
	for _, e in ipairs(timeline.entries) do
		if e.phase then return nil, "Phases (@ph) only belong in raid timelines and notes." end
		if e.time > timeline.length then timeline.length = e.time end
	end
	timeline.length = ns.Clamp(timeline.length, 30, 1800)
	return timeline
end

--- Save a parsed timeline: assign ids and add it to the saved list.
--- A note keeps its entry ids, so players' spell choices survive an updated note,
--- and replaces a saved note with the same key.
--- The saved raid notes a planner import could replace: same boss and difficulty.
--- One line of text per cooldown that a note plans sooner than its cooldown allows.
function IE.ClashLines(note)
	local lines = {}
	for _, clash in ipairs(ns.Notes.Clashes(note)) do
		local entry, previous = clash.entry, clash.previous
		table.insert(lines, ns.Notes.ShortName(entry.who) .. ": " .. ns.GameData.cooldowns[entry.spellID].name
			.. " at " .. ns.FormatPhaseTime(note, entry.phase, entry.time)
			.. " is " .. math.floor(clash.gap) .. " s after the use at " .. ns.FormatPhaseTime(note, previous.phase, previous.time)
			.. " (cooldown " .. ns.FormatTime(clash.length) .. ")")
	end
	return lines
end

--- What is wrong with a note, as lines to read: uses planned sooner than the cooldown
--- allows, and (in a group) assigned players who are not there. Returns the lines of
--- each kind, and third the cooldowns planned for a player who cannot have them in the
--- role or spec the note has for them.
function IE.Issues(note)
	local missing = {}
	for _, m in ipairs(ns.Comms.MissingPlayers(note)) do
		table.insert(missing, ns.Notes.ShortName(m.name))
	end
	local cannot = {}
	for _, item in ipairs(ns.Notes.Impossible(note)) do
		local entry, player = item.entry, item.player
		table.insert(cannot, ns.Notes.ShortName(entry.who) .. ": " .. ns.GameData.cooldowns[entry.spellID].name
			.. " at " .. ns.FormatPhaseTime(note, entry.phase, entry.time) .. " cannot be cast as "
			.. ns.Notes.RoleLabel(player.role))
	end
	return IE.ClashLines(note), missing, cannot
end

function IE.IssueCount(note)
	local clashes, missing, cannot = IE.Issues(note)
	return #clashes + #missing + #cannot
end

local MAX_FIXES = 4

--- The list of a note's problems, with a tick box for every talent that would explain a
--- clash (ticking it sets the talent on the note's player, as under "Players...", and the
--- note is checked again). Used by the import window and by the "Errors" box.
function IE.IssuesView(parent, onChange)
	local W = ns.W
	local view = CreateFrame("Frame", nil, parent)
	view.offered, view.checks = {}, {}
	view.caption = W.Label(view, "Tick the talents these players have, and the plan is checked again:", "GameFontNormalSmall")
	view.caption:SetPoint("TOPLEFT")
	for i = 1, MAX_FIXES do
		local check
		check = W.Checkbox(view, "", function()
			local fix = check and check.fix
			return fix ~= nil and ns.Notes.TalentTaken(fix.player, fix.spellID, fix.talent)
		end, function(value)
			local fix = check.fix
			ns.Notes.SetTalentTaken(fix.player, fix.spellID, fix.talent.spellID, value)
			view:Set(view.note, view.height, view.canEdit)
			if onChange then onChange() end
		end)
		check:SetPoint("TOPLEFT", 0, -18 - (i - 1) * 22)
		view.checks[i] = check
	end
	view.text = W.Label(view, "", "GameFontRedSmall")
	-- Larger than the small print: this list is what the leader has to read.
	local font, _, flags = view.text:GetFont()
	if font then view.text:SetFont(font, 13, flags) end
	view.text:SetJustifyH("LEFT")
	view.text:SetJustifyV("TOP")

	--- Shows the problems of `note` in `height` pixels; what does not fit is counted.
	function view:Set(note, height, canEdit)
		if note ~= self.note then self.offered = {} end
		self.note, self.height, self.canEdit = note, height, canEdit
		-- A talent that was offered stays listed after it is ticked, so it can be unticked.
		if canEdit then
			for _, fix in ipairs(ns.Notes.TalentFixes(note)) do
				local known = false
				for _, o in ipairs(self.offered) do
					if o.player == fix.player and o.spellID == fix.spellID and o.talent == fix.talent then known = true end
				end
				if not known and #self.offered < MAX_FIXES then table.insert(self.offered, fix) end
			end
		end
		local boxes = #self.offered
		self.caption:SetShown(boxes > 0)
		for i, check in ipairs(self.checks) do
			local fix = self.offered[i]
			check.fix = fix
			check:SetShown(fix ~= nil)
			if fix then
				local reduce = fix.talent.reduce
				check.label:SetText(ns.Notes.ShortName(fix.player.name) .. " has " .. fix.talent.name .. " ("
					.. ns.GameData.cooldowns[fix.spellID].name .. " " .. ns.FormatTime(reduce) .. " shorter)")
				check:SetHitRectInsets(0, -(check.label:GetStringWidth() + 8), 0, 0)
				check:Refresh()
			end
		end
		local top = boxes > 0 and (18 + boxes * 22 + 6) or 0
		local clashes, missing, cannot = IE.Issues(note)
		local list = {}
		if #cannot > 0 then
			list[#list + 1] = "Planned for a player who cannot cast it in the role the note has for them (" .. #cannot .. "):"
			for index = 1, math.min(4, #cannot) do list[#list + 1] = cannot[index] end
			if #cannot > 4 then list[#list + 1] = "and " .. (#cannot - 4) .. " more." end
			list[#list + 1] = "Move or remove them, or set the player's role back under Players..."
		end
		if #clashes > 0 then
			local fit = math.max(0, math.floor((height - top) / 15) - 3 - (#missing > 0 and 2 or 0) - (#cannot > 0 and math.min(4, #cannot) + 2 or 0))
			list[#list + 1] = "Planned sooner than the cooldown allows (" .. #clashes .. "):"
			for i = 1, math.min(fit, #clashes) do list[#list + 1] = clashes[i] end
			if #clashes > fit then
				list[#list + 1] = (fit > 0 and ("and " .. (#clashes - fit) .. " more. ") or "") .. "All are listed in chat after the import."
			end
			if boxes == 0 then
				list[#list + 1] = "A cooldown that is shorter for a player is set under Players..."
			end
		elseif boxes > 0 then
			list[#list + 1] = "|cff60ff60No cooldown is planned too soon now.|r"
		end
		if #missing > 0 then
			list[#list + 1] = "|cffffd060In the note but not in your group: " .. table.concat(missing, ", ")
				.. ". Ignore it if they are still coming.|r"
		end
		self.text:ClearAllPoints()
		self.text:SetPoint("TOPLEFT", 0, -top)
		self.text:SetPoint("TOPRIGHT", 0, -top)
		self.text:SetText(table.concat(list, "\n"))
	end
	return view
end

local issuesBox

--- The "Errors" box of the editor: what is wrong with a saved note, to fix before sending.
function IE.ShowIssues(note)
	local W = ns.W
	if not issuesBox then
		issuesBox = W.Window("CritReminderIssues", "", 624, 300)
		issuesBox:SetFrameStrata("DIALOG")
		issuesBox.view = IE.IssuesView(issuesBox, function()
			ns:Send("TIMELINES_CHANGED")
			ns.Editor:Refresh()
		end)
		issuesBox.view:SetPoint("TOPLEFT", 14, -40)
		issuesBox.view:SetPoint("BOTTOMRIGHT", -14, 44)
		local close = W.Button(issuesBox, "Close", 80, 22, function() issuesBox:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -14, 12)
		local players = W.Button(issuesBox, "Players...", 90, 22, function() ns.Roster:Open(issuesBox.note) end)
		players:SetPoint("RIGHT", close, "LEFT", -6, 0)
	end
	issuesBox.note = note
	issuesBox.title:SetText("Errors: " .. note.name)
	issuesBox.view:Set(note, 216, not ns.Notes.Locked(note))
	issuesBox:Show()
	return issuesBox
end

function IE.PlannerTargets(timeline)
	local targets = {}
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == "note" and tl.encounterID == timeline.encounterID and tl.difficultyID == timeline.difficultyID
			and not ns.Notes.Locked(tl) then
			table.insert(targets, tl)
		end
	end
	return targets
end

--- Save a plan read from a raid planner: as a new note, or in place of `target` (one
--- of IE.PlannerTargets). A replaced note keeps its key, so sending it again updates it
--- for the raid, and what the leader set per player (talents, cooldown lengths) is
--- kept for the players that are still in the plan. `name` is optional.
function IE.CommitPlanner(timeline, target, name)
	name = name and Trim(name) or ""
	if name ~= "" then timeline.name = name end
	-- A plan from a planner or the generator is the note of the one who saves it; a
	-- replaced note keeps its owner and co-authors.
	timeline.author = timeline.author or ns.PlayerName()
	if target then
		timeline.key = target.key
		timeline.author, timeline.authors = target.author or timeline.author, target.authors
		timeline.res = timeline.res or target.res -- (a planner's plan has no battle res list)
		timeline.splits = timeline.splits or target.splits -- (nor groups)
		timeline.backup = timeline.backup or target.backup
		-- A raid event that was in the note before keeps its id, and with it every
		-- player's own choice of spell for it: first the ones at the same time, then
		-- the rest of the same kind and target in order of time. Times are counted from
		-- the pull, so that it also holds when the note's phases are split differently.
		local function Group(e) return e.event .. "|" .. tostring(e.who or "all"):lower() end
		local at = {}
		for _, e in ipairs(target.entries or {}) do at[e] = ns.AbsoluteTime(target, e) end
		for _, e in ipairs(timeline.entries) do at[e] = ns.AbsoluteTime(timeline, e) end
		local before, taken = {}, {}
		for _, e in ipairs(target.entries or {}) do
			if e.kind == "event" and e.id then
				before[Group(e)] = before[Group(e)] or {}
				table.insert(before[Group(e)], e)
			end
		end
		for _, list in pairs(before) do table.sort(list, function(a, b) return at[a] < at[b] end) end
		local events = {}
		for _, e in ipairs(timeline.entries) do
			if e.kind == "event" then table.insert(events, e) end
		end
		table.sort(events, function(a, b) return at[a] < at[b] end)
		for _, e in ipairs(events) do
			for _, old in ipairs(before[Group(e)] or {}) do
				if not taken[old] and at[old] == at[e] then
					e.id, taken[old] = old.id, true
					break
				end
			end
		end
		for _, e in ipairs(events) do
			if not e.id then
				for _, old in ipairs(before[Group(e)] or {}) do
					if not taken[old] then
						e.id, taken[old] = old.id, true
						break
					end
				end
			end
		end
		for _, player in ipairs(timeline.players) do
			local before = ns.Notes.FindIn(target.players or {}, player.name)
			if before and before.class == player.class then
				-- The settings of the note that is replaced, plus what was ticked in this import.
				local ticked = player.cds
				player.cds = before.cds
				for spellID, data in pairs(ticked or {}) do
					for talentID, taken in pairs(data.talents or {}) do
						ns.Notes.SetTalentTaken(player, spellID, talentID, taken)
					end
				end
				player.specID = player.specID or before.specID
				if not player.specID then player.role = before.role or player.role end
			end
		end
	end
	return IE.Commit(timeline)
end

function IE.Commit(timeline, activate)
	timeline.fromPlanner = nil
	local entries = timeline.entries
	timeline.entries = {}
	if timeline.kind == "note" then
		-- Reserve the ids that came with the note before handing out new ones.
		for _, e in ipairs(entries) do
			if e.id and e.id >= ns.db.nextId then ns.db.nextId = e.id + 1 end
		end
	end
	for _, e in ipairs(entries) do
		if timeline.kind == "note" and e.id then
			table.insert(timeline.entries, e)
		else
			ns.AddEntry(timeline, e)
		end
	end
	ns.SortEntries(timeline)
	for _, e in ipairs(timeline.autos or {}) do e.id = ns.NewId() end

	local old
	if timeline.kind == "note" then
		for i, tl in ipairs(ns.db.timelines) do
			if tl.kind == "note" and tl.key == timeline.key then
				old = i
				break
			end
		end
	end
	if old then
		-- Update in place so the editor and anything else holding the table stay valid.
		local previous = ns.db.timelines[old]
		if ns.Engine:IsTimelineRunning(previous) then ns.Engine:Stop("note updated") end
		local id, enabled = previous.id, previous.enabled
		for k in pairs(previous) do previous[k] = nil end
		for k, v in pairs(timeline) do previous[k] = v end
		previous.id, previous.enabled = id, enabled
		timeline = previous
	else
		timeline.id = ns.NewId()
		timeline.enabled = false -- never auto-activate imported plans
		table.insert(ns.db.timelines, timeline)
	end
	if activate then ns.SetActive(timeline, true) end
	ns:Send("TIMELINES_CHANGED")
	return timeline, old ~= nil
end

--------------------------------------------------------------------------------
-- Dialog
--

local dialog

local function BuildDialog()
	local W = ns.W
	dialog = W.Window("CritReminderImportExport", "", 624, 440)
	W.Over(dialog)
	dialog:SetFrameStrata("DIALOG")

	dialog.info = W.Label(dialog, "", "GameFontNormalSmall")
	dialog.info:SetPoint("TOPLEFT", 14, -30)
	dialog.info:SetPoint("TOPRIGHT", -14, -30)

	local scroll = CreateFrame("ScrollFrame", nil, dialog, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 14, -52)
	scroll:SetPoint("BOTTOMRIGHT", -34, 80)
	local bg = dialog:CreateTexture(nil, "BACKGROUND", nil, 1)
	bg:SetPoint("TOPLEFT", scroll, -4, 4)
	bg:SetPoint("BOTTOMRIGHT", scroll, 4, -4)
	bg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)

	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetMaxLetters(0) -- no length limit
	box:SetAutoFocus(false)
	box:SetFontObject(ChatFontNormal)
	box:SetWidth(564)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnTextChanged", function(self, userInput)
		if dialog.mode == "export" and userInput then
			-- Keep the export text intact if the player types into it by mistake.
			self:SetText(dialog.exportText)
			self:HighlightText()
		end
	end)
	scroll:SetScrollChild(box)
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseDown", function() box:SetFocus() end)
	dialog.box = box

	dialog.error = W.Label(dialog, "", "GameFontRedSmall")
	dialog.error:SetPoint("TOPLEFT", scroll, "BOTTOMLEFT", 0, -8)
	dialog.error:SetPoint("TOPRIGHT", scroll, "BOTTOMRIGHT", 20, -8)
	dialog.error:SetJustifyV("TOP")
	dialog.error:SetHeight(36)

	-- Second step for a plan from a raid planner: a new note or replace one, and its name.
	local choose = CreateFrame("Frame", nil, dialog)
	choose:SetPoint("TOPLEFT", 14, -52)
	choose:SetPoint("BOTTOMRIGHT", -14, 44)
	choose:Hide()
	dialog.choose = choose
	choose.rows = {}
	choose.more = W.Label(choose, "", "GameFontDisableSmall")
	choose.issues = IE.IssuesView(choose)
	choose.warn = choose.issues.text
	local nameLabel = W.Label(choose, "Name:", "GameFontNormalSmall")
	nameLabel:SetPoint("BOTTOMLEFT", 0, 6)
	choose.name = W.EditBox(choose, 380)
	choose.name:SetPoint("LEFT", nameLabel, "RIGHT", 8, 0)
	dialog.planName = choose.name
	-- Every planned cooldown that a talent shortens, to tick before the note is saved.
	choose.talents = W.Button(choose, "Setup talents...", 130, 22, function()
		ns.TalentSetup:Open(choose.timeline, function()
			choose.issues:Set(choose.timeline, choose.issues.height, true)
		end)
	end)
	choose.talents:SetPoint("BOTTOMRIGHT", 0, 4)
	ns.Editor.Tip(choose.talents, "Setup talents", "Lists every cooldown in this plan that a talent makes shorter, per player, with a tick box for each talent. The plan is checked again as you tick. \"Save for future imports\" there keeps your choices per player, so the next plan with the same players starts from them.")

	-- The boss's windows of damage that the plan has no defensive call for: the ones the
	-- leader ticks are added to the note when it is saved (Notes.DamageCalls). None is
	-- ticked from the start: whether a hit needs a call is the leader's choice.
	local MAX_CALLS = 8
	choose.calls, choose.callChecks = {}, {}
	choose.callCaption = W.Label(choose, "", "GameFontNormalSmall")
	choose.callCaption:SetJustifyH("LEFT")
	for index = 1, MAX_CALLS do
		local check
		check = W.Checkbox(choose, "", function()
			local call = choose.calls[index]
			return call ~= nil and call.add
		end, function(value)
			if choose.calls[index] then choose.calls[index].add = value end
		end)
		choose.callChecks[index] = check
	end
	--- Lays the list out from the bottom of the step and returns its height.
	local function ShowCalls(timeline)
		choose.calls = ns.Notes.DamageCalls(timeline)
		while #choose.calls > MAX_CALLS do table.remove(choose.calls) end
		local count = #choose.calls
		choose.callCaption:SetShown(count > 0)
		for index, check in ipairs(choose.callChecks) do
			local call = choose.calls[index]
			check:SetShown(call ~= nil)
			if call then
				call.add = false -- the leader ticks the ones they want
				check.label:SetText(ns.Notes.DamageCallLabel(timeline, call))
				check:SetHitRectInsets(0, -(check.label:GetStringWidth() + 8), 0, 0)
				check:ClearAllPoints()
				check:SetPoint("BOTTOMLEFT", 0, 34 + (count - index) * 22)
				check:Refresh()
			end
		end
		if count == 0 then return 0 end
		choose.callCaption:ClearAllPoints()
		choose.callCaption:SetPoint("BOTTOMLEFT", 0, 34 + count * 22 + 2)
		choose.callCaption:SetText("Big damage with no defensive call in this plan. Tick the ones to add a call for everyone:")
		return count * 22 + 24
	end
	dialog.baseHeight = 440

	local MAX_ROWS = 9
	local function Pick(target)
		choose.target = target
		for _, row in ipairs(choose.rows) do row:SetSelected(row:IsShown() and row.target == target) end
		choose.name:SetText(target and target.name or choose.timeline.name)
		dialog.action:SetText(target and "Replace" or (dialog.generated and "Save" or "Import"))
	end
	local function ShowChoose(timeline)
		choose.timeline = timeline
		local targets = IE.PlannerTargets(timeline)
		for i = 1, MAX_ROWS + 1 do
			local row = choose.rows[i]
			if not row then
				row = W.Button(choose, "", 100, 22, nil, "default")
				row:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
				row:SetPoint("TOPRIGHT", 0, -(i - 1) * 24)
				row:SetScript("OnClick", function(self) Pick(self.target) end)
				choose.rows[i] = row
			end
			local target = targets[i - 1]
			row.target = target
			if i == 1 then
				row:SetText("New note")
				row:Show()
			elseif target then
				row:SetText("Replace: " .. target.name .. (target.enabled and "  (active)" or ""))
				row:Show()
			else
				row:Hide()
			end
		end
		local shown = math.min(#targets, MAX_ROWS)
		choose.more:ClearAllPoints()
		choose.more:SetPoint("TOPLEFT", 0, -(shown + 1) * 24 - 4)
		choose.more:SetText(#targets > MAX_ROWS and ("and " .. (#targets - MAX_ROWS) .. " more notes for this boss, not listed") or "")
		-- What is wrong with the plan, and the talents that would explain it: as much as
		-- fits, the rest goes to chat.
		local top = (shown + 1) * 24 + 4 + (#targets > MAX_ROWS and 16 or 0)
		-- The window grows by the list of damage windows, so the rest keeps its room.
		local callsHeight = ShowCalls(timeline)
		dialog:SetHeight(dialog.baseHeight + callsHeight)
		choose.issues:ClearAllPoints()
		choose.issues:SetPoint("TOPLEFT", 0, -top - 6)
		choose.issues:SetPoint("BOTTOMRIGHT", 0, 34 + callsHeight)
		choose.issues:Set(timeline, 340 - top - 40, true)
		dialog.info:SetText(#targets > 0
			and "There are already raid notes for this boss and difficulty. Make a new note, or replace one of them."
			or "This plan becomes a new raid note. Give it a name.")
		dialog.error:SetText("")
		scroll:Hide()
		bg:Hide()
		choose:Show()
		Pick(nil)
		dialog.back:SetShown(not dialog.generated)
	end
	dialog.ShowChoose = ShowChoose
	local function ShowPaste()
		dialog.generated, dialog.onSaved = nil, nil
		if dialog.copy then dialog.copy:Hide() end
		if dialog.formats then
			for _, button in ipairs(dialog.formats) do button:Hide() end
		end
		dialog:SetHeight(dialog.baseHeight)
		choose:Hide()
		choose.timeline, choose.target = nil, nil
		scroll:Show()
		bg:Show()
		dialog.back:Hide()
		dialog.action:SetText("Import")
	end
	dialog.ShowPaste = ShowPaste

	dialog.action = W.Button(dialog, "Import", 110, 22, nil, "primary")
	dialog.action:SetScript("OnClick", function()
		if choose:IsShown() then
			local replacing = choose.target ~= nil
			local added = 0
			for _, call in ipairs(choose.calls) do
				if call.add then
					ns.Notes.AddDamageCall(choose.timeline, call)
					added = added + 1
				end
			end
			choose.calls = {}
			local saved = IE.CommitPlanner(choose.timeline, choose.target, choose.name:GetText())
			local onSaved = dialog.onSaved
			dialog:Hide()
			if onSaved then onSaved(saved) end
			if replacing then
				ns.Print("Replaced \"" .. saved.name .. "\" with the plan (" .. #saved.entries .. " events). Send it to the raid again to update it for them.")
			else
				ns.Print((dialog.generated and "Saved \"" or "Imported \"") .. saved.name .. "\" with " .. #saved.entries .. " events. It is not active until you activate it.")
			end
			if added > 0 then
				ns.Print("Added " .. added .. (added == 1 and " defensive call" or " defensive calls") .. " for the boss's big damage.")
			end
			local clashes = IE.ClashLines(saved)
			if #clashes > 0 then
				ns.Print("Planned sooner than the cooldown allows:")
				for _, line in ipairs(clashes) do ns.Print("  " .. line) end
			end
			ns.Editor:SelectTimeline(saved)
			return
		end
		local timeline, err = IE.Import(box:GetText())
		if not timeline then
			dialog.error:SetText(err)
			return
		end
		if timeline.fromPlanner then
			ShowChoose(timeline)
			return
		end
		local saved, updated = IE.Commit(timeline)
		dialog:Hide()
		if updated then
			ns.Print("Updated \"" .. saved.name .. "\" (same note key) with " .. #saved.entries .. " events.")
		else
			ns.Print("Imported \"" .. saved.name .. "\" with " .. #saved.entries .. " events. It is not active until you activate it.")
		end
		ns.Editor:SelectTimeline(saved)
	end)
	dialog.action:SetPoint("BOTTOMRIGHT", -14, 12)

	local close = W.Button(dialog, "Close", 80, 22, function() dialog:Hide() end)
	close:SetPoint("RIGHT", dialog.action, "LEFT", -6, 0)
	dialog.back = W.Button(dialog, "Back", 80, 22, function()
		ShowPaste()
		dialog.info:SetText("Paste the text with Ctrl+V and press Import. It becomes a new timeline.")
	end)
	dialog.back:SetPoint("BOTTOMLEFT", 14, 12)
	dialog.back:Hide()
	-- Export: whether the game lets an addon fill the clipboard is not known, so the text
	-- is selected too and Ctrl+C always works.
	dialog.copy = W.Button(dialog, "Copy", 110, 22, function()
		if CopyToClipboard then CopyToClipboard(dialog.exportText or "") end
		box:SetFocus()
		box:HighlightText()
		dialog.info:SetText("Copied. If pasting gives nothing, press Ctrl+C here: the text is selected.")
	end, "primary")
	dialog.copy:SetPoint("BOTTOMRIGHT", -14, 12)
	dialog.copy:Hide()

	-- A raid note can be exported in two formats: the one raid planners and raid note
	-- addons read (rows of time, phase, player and spell), or the addon's own, which
	-- carries everything (players' talents, authors, phases).
	local planner = W.Button(dialog, "Raid planner", 110, 22, function() dialog.SetFormat("planner") end)
	planner:SetPoint("BOTTOMLEFT", 14, 12)
	planner.format = "planner"
	local own = W.Button(dialog, "Crit Reminder", 110, 22, function() dialog.SetFormat("own") end)
	own:SetPoint("LEFT", planner, "RIGHT", 6, 0)
	own.format = "own"
	ns.Editor.Tip(planner, "Raid planner format", "Rows as raid planners such as Viserio and raid note addons such as Northern Sky read them: time, phase, player and spell. Paste it there. What only this addon knows (talents, authors) is not in it.")
	ns.Editor.Tip(own, "Crit Reminder format", "The addon's own text with everything in the note, for somebody to paste into Import from text in this addon.")
	local readable = W.Button(dialog, "Readable", 90, 22, function() dialog.SetFormat("readable") end)
	readable:SetPoint("LEFT", own, "RIGHT", 6, 0)
	readable.format = "readable"
	ns.Editor.Tip(readable, "Readable", "The plan as plain text for people to read: time, who and what, a row each. For pasting into a chat or a document to show the plan. It cannot be imported.")
	dialog.formats = { planner, own, readable }
	for _, button in ipairs(dialog.formats) do button:Hide() end
	function dialog.SetFormat(format)
		local timeline = dialog.exportTimeline
		if not timeline then return end
		dialog.format = format
		for _, button in ipairs(dialog.formats) do button:SetSelected(button.format == format) end
		dialog.exportText = format == "planner" and IE.ExportPlanner(timeline)
			or (format == "readable" and IE.ExportReadable(timeline)) or IE.Export(timeline)
		box:SetText(dialog.exportText)
		box:SetFocus()
		box:HighlightText()
	end
end

--- A raid note as plain text for people to read (the user, 2026-12-05: to show a plan
--- quickly to others): a row per entry, "1:10  Kalle: Darkness", in order of time. Not
--- something the import reads.
function IE.ExportReadable(timeline)
	local lines = { timeline.name }
	local rows = {}
	for order, entry in ipairs(timeline.entries) do
		local what
		if entry.kind == "cd" then
			what = (ns.Notes.ShortName(entry.who) or "?") .. ": " .. (C_Spell.GetSpellName(entry.spellID) or ("Spell " .. tostring(entry.spellID)))
			if entry.target then what = what .. " on " .. ns.Notes.ShortName(entry.target) end
		elseif entry.kind == "event" then
			what = ns.Notes.WhoLabel(entry) .. ": " .. ns.Notes.EventLabel(entry)
		else
			what = ns.Notes.WhoLabel(entry) .. ": " .. (entry.text or "")
		end
		table.insert(rows, { at = ns.AbsoluteTime(timeline, entry), order = order,
			text = ns.FormatPhaseTime(timeline, entry.phase, entry.time) .. "  " .. what:gsub("[\r\n]", " ") })
	end
	table.sort(rows, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		return a.order < b.order
	end)
	for _, row in ipairs(rows) do table.insert(lines, row.text) end
	return table.concat(lines, "\n")
end

--- Shows the export window with `text` (default: a raid note in the planner's format with
--- a choice of the addon's own, any other timeline in the addon's own format).
function IE.ShowExport(timeline, text, info)
	if not dialog then BuildDialog() end
	dialog.mode = "export"
	dialog.ShowPaste()
	dialog.exportText = text or IE.Export(timeline)
	dialog.title:SetText("Export: " .. timeline.name)
	dialog.info:SetText(info or "The text is selected. Press Copy or Ctrl+C and send it to someone.")
	dialog.error:SetText("")
	dialog.action:Hide()
	dialog.copy:Show()
	dialog:Show()
	dialog.box:SetText(dialog.exportText)
	dialog.box:SetFocus()
	dialog.box:HighlightText()
	-- A raid note: the planner's format first, the addon's own one click away.
	dialog.exportTimeline = nil
	if not text and timeline.kind == "note" and timeline.encounterID then
		dialog.exportTimeline = timeline
		for _, button in ipairs(dialog.formats) do button:Show() end
		dialog.SetFormat("planner")
	end
end

--- A note from the Generate tab: the same question as for a plan from a raid planner
--- (a new note or replace a saved one, and its name), without the paste step.
function IE.ShowGenerated(timeline, onSaved)
	if not dialog then BuildDialog() end
	dialog.mode = "import"
	dialog.ShowPaste()
	dialog.generated, dialog.onSaved = true, onSaved
	dialog.title:SetText("Save the generated note")
	dialog.action:Show()
	dialog:Show()
	dialog.ShowChoose(timeline)
end

function IE.ShowImport()
	if not dialog then BuildDialog() end
	dialog.mode = "import"
	dialog.ShowPaste()
	dialog.title:SetText("Import timeline")
	dialog.info:SetText("Paste the text with Ctrl+V and press Import. It becomes a new timeline.")
	dialog.error:SetText("")
	dialog.action:Show()
	dialog:Show()
	dialog.box:SetText("")
	dialog.box:SetFocus()
end
