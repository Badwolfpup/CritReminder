-- Cover: how many healing cooldowns a raid note has on each damage event, and how a note
-- is changed when a healer is replaced by a healer of another class or spec so that the
-- events stay covered (the user's rules, 2026-12-15; docs/plan-healer-change.html, step 1:
-- the rules without any window). Nothing here changes a note: a proposal is a list of
-- copied rows that a later step shows and saves.
--
-- * An event is a damage window of the boss's data (ns.DamageWindows); while the raid is
--   split into groups that cannot reach each other (Groups.lua) it is one event per group.
-- * A healing cooldown covers an event when it is planned from LEAD seconds before the
--   event begins to its end. Only healing cooldowns count: raid cooldowns of others
--   (Darkness, Anti-Magic Zone) are extra and are never counted or moved, nor externals.
-- * The goal is the number, not the worth: three on an event before, three after.
-- * A healing cooldown that covers no event is free: it may be moved to an event.
local _, ns = ...

local Cover = {}
ns.Cover = Cover

Cover.LEAD = 5 -- seconds before an event that a cooldown still counts for it
Cover.PREP = 3 -- seconds before an event that a moved or new cooldown is placed

local function Short(name)
	return ns.Notes.ShortName(name)
end

function Cover.IsHealing(spellID)
	local data = ns.GameData.cooldowns[spellID]
	return data ~= nil and data.kind == "healing"
end

--- The events of a note in order of time: { phase, time, stop, level, group, split }.
function Cover.Events(note)
	local events = {}
	for phase = 1, #ns.GetPhases(note) do
		for _, w in ipairs(ns.DamageWindows(note, phase)) do
			local split
			for _, s in ipairs(ns.Groups.Splits(note)) do
				if s.apart and s.phase == phase and w.time < s.to and w.stop > s.from then split = s end
			end
			for group = 1, split and split.count or 1 do
				table.insert(events, { phase = phase, time = w.time, stop = w.stop, level = w.level,
					group = split and group or nil, split = split })
			end
		end
	end
	return events
end

--- Does this row cover the event?
function Cover.Covers(entry, event)
	if entry.kind ~= "cd" or not Cover.IsHealing(entry.spellID) then return false end
	if (entry.phase or 1) ~= event.phase then return false end
	if entry.time < event.time - Cover.LEAD or entry.time > event.stop then return false end
	return not event.group or ns.Groups.Of(event.split, entry.who or "") == event.group
end

--- The rows that cover each event: { [i] = { rows } } beside Cover.Events(note).
function Cover.Count(events, entries)
	local by = {}
	for i, event in ipairs(events) do
		by[i] = {}
		for _, entry in ipairs(entries) do
			if Cover.Covers(entry, event) then table.insert(by[i], entry) end
		end
	end
	return by
end

local function CoversAny(entry, events)
	for _, event in ipairs(events) do
		if Cover.Covers(entry, event) then return true end
	end
	return false
end

--- Can `who` use the spell at this time: no other use of it closer than its length?
local function Ready(note, entries, player, spellID, phase, time, ignore)
	local length = ns.Notes.CooldownLength(player, spellID)
	local at = ns.PhaseStart(note, phase) + time
	for _, e in ipairs(entries) do
		if e ~= ignore and e.kind == "cd" and e.spellID == spellID and Short(e.who or "") == Short(player.name) then
			if math.abs(ns.PhaseStart(note, e.phase or 1) + e.time - at) < length then return false end
		end
	end
	return true
end

local function HealingKit(note, player)
	local kit = {}
	for _, spellID in ipairs(ns.Notes.PlayerCooldowns(player)) do
		if Cover.IsHealing(spellID) then table.insert(kit, spellID) end
	end
	-- The biggest first: by what the logged kills show a cooldown is worth on this boss
	-- (the generator's data), and where that is not measured the longest cooldown.
	local data = ns.Generate.Data(note.encounterID, note.difficultyID)
	local values = data and data.values or {}
	table.sort(kit, function(a, b)
		local va, vb = values[a] or 0, values[b] or 0
		if va ~= vb then return va > vb end
		local la, lb = ns.Notes.CooldownLength(player, a), ns.Notes.CooldownLength(player, b)
		if la ~= lb then return la > lb end
		return a < b
	end)
	return kit
end

local function Copy(entry)
	local copy = {}
	for key, value in pairs(entry) do copy[key] = value end
	copy.from = entry -- the note's own row
	return copy
end

--- What is short after a change: { { event, had, has } } for every event with fewer
--- healing cooldowns than the note had.
--- Is this healing cooldown a major one? (RankData.lua: longer than a minute, or as the
--- user ranked it.)
function Cover.IsMajor(spellID)
	return ns.RankData.majorHealing[spellID] == true
end

--- The kit with the wanted rank first (the order inside a rank is kept).
local function Ranked(kit, major)
	local list = {}
	for _, id in ipairs(kit) do
		if Cover.IsMajor(id) == major then table.insert(list, id) end
	end
	for _, id in ipairs(kit) do
		if Cover.IsMajor(id) ~= major then table.insert(list, id) end
	end
	return list
end

local function Majors(list)
	local n = 0
	for _, entry in ipairs(list) do
		if Cover.IsMajor(entry.spellID) then n = n + 1 end
	end
	return n
end

--- The events that have as many healing cooldowns as the note had, but fewer major ones:
--- { { event, had, has } } (major cooldowns before and now).
function Cover.Lesser(note, entries)
	local events = Cover.Events(note)
	local before, after = Cover.Count(events, note.entries), Cover.Count(events, entries)
	local lesser = {}
	for i, event in ipairs(events) do
		local had, has = Majors(before[i]), Majors(after[i])
		if #after[i] >= #before[i] and has < had then table.insert(lesser, { event = event, had = had, has = has }) end
	end
	return lesser
end

function Cover.Short(note, entries)
	local events = Cover.Events(note)
	local before, after = Cover.Count(events, note.entries), Cover.Count(events, entries)
	local short = {}
	for i, event in ipairs(events) do
		if #after[i] < #before[i] then table.insert(short, { event = event, had = #before[i], has = #after[i] }) end
	end
	return short
end

--- Choice one, the straight swap: the new healer's healing cooldowns where the old
--- healer's were, the rows on an event first. Returns a proposal:
--- { entries (copies; a new row has `new = true`), unmatched = { the old healer's rows
--- that got nothing }, short = Cover.Short }. The old healer's other rows (an external,
--- a text for them) go to the new healer by name only where they are not cooldowns.
function Cover.Straight(note, oldName, newPlayer)
	local events = Cover.Events(note)
	local entries, old = {}, {}
	for _, e in ipairs(note.entries) do
		local mine = e.kind == "cd" and Short(e.who or "") == Short(oldName)
		if mine and Cover.IsHealing(e.spellID) then
			table.insert(old, e)
		elseif not mine then
			table.insert(entries, Copy(e))
		end
		-- (The old healer's externals and utility are dropped: another class has others.)
	end
	-- On an event first, then the rest, each in order of time.
	local onEvent = {}
	for _, e in ipairs(old) do onEvent[e] = CoversAny(e, events) end
	table.sort(old, function(a, b)
		if onEvent[a] ~= onEvent[b] then return onEvent[a] end
		-- (the major ones first, so that a major cooldown is there for them)
		if Cover.IsMajor(a.spellID) ~= Cover.IsMajor(b.spellID) then return Cover.IsMajor(a.spellID) end
		local ta, tb = ns.AbsoluteTime(note, a), ns.AbsoluteTime(note, b)
		if ta ~= tb then return ta < tb end
		return a.spellID < b.spellID
	end)
	local kit, unmatched = HealingKit(note, newPlayer), {}
	for _, e in ipairs(old) do
		local placed = false
		-- A major cooldown for a major one, a minor for a minor; the other rank only when
		-- there is none (`lesser`: a minor one stands where a major one was).
		local major = Cover.IsMajor(e.spellID)
		for _, spellID in ipairs(Ranked(kit, major)) do
			if not placed and Ready(note, entries, newPlayer, spellID, e.phase or 1, e.time) then
				table.insert(entries, { kind = "cd", spellID = spellID, who = newPlayer.name, phase = e.phase, time = e.time,
					new = true, instead = e, lesser = (major and not Cover.IsMajor(spellID)) or nil })
				placed = true
			end
		end
		if not placed then table.insert(unmatched, e) end
	end
	return { entries = entries, unmatched = unmatched, short = Cover.Short(note, entries), newPlayer = newPlayer, oldName = oldName }
end

--- Fills the events that have fewer healing cooldowns than the note had, in `entries`
--- (changed in place). For each such event, in order: a cooldown that `opts.kit` (a
--- player: the new healer, or one who was resurrected) still has, then a healing cooldown
--- that is spare (on no event, or on an event with more than it had), the nearest in
--- time first. A moved row gets `movedFrom` / `movedPhase`. `opts.find(name)` gives the
--- player of a row; `opts.after`: only events and rows later than this many seconds into
--- the fight are touched (a fight that is running); `opts.out[short name]`: players whose
--- rows are never taken (the dead); `opts.move == false`: only the kit is used.
function Cover.Fill(note, entries, opts)
	local events = Cover.Events(note)
	local before = Cover.Count(events, note.entries)
	local after0 = opts.after
	local function At(phase, time) return ns.PhaseStart(note, phase or 1) + time end
	local function Fits(name, event)
		return not event.group or ns.Groups.Of(event.split, name or "") == event.group
	end
	local function Spare(after)
		local spare, onEvent = {}, {}
		for i in ipairs(events) do
			for n, entry in ipairs(after[i]) do
				onEvent[entry] = true
				if n > #before[i] then spare[entry] = true end
			end
		end
		for _, entry in ipairs(entries) do
			if entry.kind == "cd" and Cover.IsHealing(entry.spellID) and not onEvent[entry] then spare[entry] = true end
		end
		return spare
	end
	for i, event in ipairs(events) do
		local time = math.max(0, event.time - Cover.PREP)
		local at = At(event.phase, time)
		local guard = 0
		while guard < 10 and (not after0 or at > after0) do
			guard = guard + 1
			local after = Cover.Count(events, entries)
			if #after[i] >= #before[i] then break end
			local done = false
			local kit = opts.kit
			-- A major cooldown is wanted where the event has fewer of them than it had.
			local major = Majors(after[i]) < Majors(before[i])
			if kit and Fits(kit.name, event) then
				for _, spellID in ipairs(Ranked(HealingKit(note, kit), major)) do
					if not done and Ready(note, entries, kit, spellID, event.phase, time) then
						table.insert(entries, { kind = "cd", spellID = spellID, who = kit.name, phase = event.phase, time = time, new = true })
						done = true
					end
				end
			end
			if not done and opts.move ~= false then
				local spare, best, bestGap, bestRank = Spare(after), nil, nil, nil
				for _, entry in ipairs(entries) do
					local usable = spare[entry] and Fits(entry.who, event) and not (opts.out and opts.out[Short(entry.who or "")])
						and (not after0 or At(entry.phase, entry.time) > after0)
					local player = usable and opts.find(entry.who)
					if player and Ready(note, entries, player, entry.spellID, event.phase, time, entry) then
						local gap = math.abs(At(entry.phase, entry.time) - at)
						local rank = Cover.IsMajor(entry.spellID) == major
						if not bestGap or (rank and not bestRank) or (rank == bestRank and gap < bestGap) then
							best, bestGap, bestRank = entry, gap, rank
						end
					end
				end
				if best then
					best.movedFrom, best.movedPhase = best.movedFrom or best.time, best.movedPhase or best.phase
					best.phase, best.time = event.phase, time
					done = true
				end
			end
			if not done then break end
		end
	end
end

--- Choice two, the swap with re-arranging: the straight swap, and then every event that
--- is short is filled (Cover.Fill). Events that are still short are in `short`.
function Cover.Rearranged(note, oldName, newPlayer)
	local proposal = Cover.Straight(note, oldName, newPlayer)
	Cover.Fill(note, proposal.entries, { kit = newPlayer, find = function(name)
		if Short(name) == Short(newPlayer.name) then return newPlayer end
		return (ns.Notes.FindPlayer(note, name))
	end })
	proposal.short = Cover.Short(note, proposal.entries)
	return proposal
end

--- Choice three, by hand: the old healer's healing cooldowns are taken out and the
--- author places the new healer's (and moves anyone's) in the window. The start of it.
function Cover.ByHand(note, oldName, newPlayer)
	local proposal = Cover.Straight(note, oldName, newPlayer)
	for i = #proposal.entries, 1, -1 do
		if proposal.entries[i].new then table.remove(proposal.entries, i) end
	end
	proposal.unmatched, proposal.hand = {}, true
	proposal.short = Cover.Short(note, proposal.entries)
	return proposal
end

--- Is this row of a proposal used again before it is back? (For the by-hand choice.)
function Cover.Clash(note, proposal, entry)
	local player = Short(entry.who or "") == Short(proposal.newPlayer.name) and proposal.newPlayer or ns.Notes.FindPlayer(note, entry.who or "")
	return player ~= nil and not Ready(note, proposal.entries, player, entry.spellID, entry.phase or 1, entry.time, entry)
end

--- The new healer's healing cooldowns, the biggest first.
function Cover.Kit(note, player)
	return HealingKit(note, player)
end

--- Saves a proposal into the note. The note as it was is kept first (`note.before`, a
--- new copy every time: "Back to before ..." under Players... goes back to it). Rows that
--- were in the note keep their tables and ids; the old healer's healing cooldowns are
--- gone; everything else of theirs (texts, targets, groups, battle res) goes to the new
--- healer as for any swap.
function Cover.Apply(note, proposal)
	local newPlayer, oldName = proposal.newPlayer, proposal.oldName
	note.before = nil
	ns.Notes.KeepBefore(note, newPlayer, oldName)
	local kept, added = {}, {}
	for _, e in ipairs(proposal.entries) do
		if e.from then
			e.from.phase, e.from.time = e.phase, e.time
			table.insert(kept, e.from)
		else
			table.insert(added, { kind = "cd", spellID = e.spellID, who = e.who, phase = e.phase, time = e.time })
		end
	end
	note.entries = kept
	ns.Notes.SwapPlayer(note, oldName, newPlayer)
	for _, e in ipairs(added) do ns.AddEntry(note, e) end
	ns.SortEntries(note)
end

--- Choice four: a new plan by the generator's rules with the new healer in the old
--- one's place, as a proposal (every row new; the note's rows that are not cooldowns or
--- calls are kept). Nil and a reason where the boss has no data.
function Cover.Generated(note, oldName, newPlayer)
	local players = {}
	for _, p in ipairs(note.players or {}) do
		if Short(p.name) ~= Short(oldName) and Short(p.name) ~= Short(newPlayer.name) then table.insert(players, p) end
	end
	table.insert(players, newPlayer)
	local split = ns.Groups.Splits(note)[1]
	local groups
	if split then
		groups = {}
		for _, p in ipairs(players) do groups[p.name] = ns.Groups.Of(split, Short(p.name) == Short(newPlayer.name) and oldName or p.name) end
	end
	local uses, _, err = ns.Generate.Plan(note.encounterID, note.difficultyID, players, groups, split and split.count or 1)
	if not uses then return nil, err end
	local entries = {}
	for _, e in ipairs(note.entries) do
		if e.kind ~= "cd" or not (Cover.IsHealing(e.spellID) or (ns.GameData.cooldowns[e.spellID] or {}).kind == "raid") then
			if not (e.kind == "cd" and Short(e.who or "") == Short(oldName)) then table.insert(entries, Copy(e)) end
		end
	end
	for _, use in ipairs(uses) do
		table.insert(entries, { kind = "cd", spellID = use.spellID, who = use.name, phase = use.phase, time = use.time, new = true })
	end
	return { entries = entries, unmatched = {}, short = Cover.Short(note, entries), newPlayer = newPlayer, oldName = oldName, generated = true }
end
