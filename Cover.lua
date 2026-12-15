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
		local ta, tb = ns.AbsoluteTime(note, a), ns.AbsoluteTime(note, b)
		if ta ~= tb then return ta < tb end
		return a.spellID < b.spellID
	end)
	local kit, unmatched = HealingKit(note, newPlayer), {}
	for _, e in ipairs(old) do
		local placed = false
		for _, spellID in ipairs(kit) do
			if not placed and Ready(note, entries, newPlayer, spellID, e.phase or 1, e.time) then
				table.insert(entries, { kind = "cd", spellID = spellID, who = newPlayer.name, phase = e.phase, time = e.time,
					new = true, instead = e })
				placed = true
			end
		end
		if not placed then table.insert(unmatched, e) end
	end
	return { entries = entries, unmatched = unmatched, short = Cover.Short(note, entries), newPlayer = newPlayer, oldName = oldName }
end

--- The player of a row: the new healer, or a player of the note.
local function PlayerOf(note, proposal, name)
	if Short(name) == Short(proposal.newPlayer.name) then return proposal.newPlayer end
	return (ns.Notes.FindPlayer(note, name))
end

--- Choice two, the swap with re-arranging: the straight swap, and then for every event
--- that is short: first a cooldown the new healer still has, then a free healing
--- cooldown of any healer (the nearest in time), then one from an event that has more
--- than it had. A moved row has `movedFrom` (its time before). Events that are still
--- short are in `short`.
function Cover.Rearranged(note, oldName, newPlayer)
	local proposal = Cover.Straight(note, oldName, newPlayer)
	local entries = proposal.entries
	local events = Cover.Events(note)
	local before = Cover.Count(events, note.entries)

	local function Fits(entry, event)
		return not event.group or ns.Groups.Of(event.split, entry.who or "") == event.group
	end
	local function Spare(after)
		-- Rows that can be taken: free ones, and those on an event with more than it had.
		local spare, onEvent = {}, {}
		for i in ipairs(events) do
			for n, entry in ipairs(after[i]) do
				onEvent[entry] = true
				if n > #before[i] and #after[i] > #before[i] then spare[entry] = true end
			end
		end
		for _, entry in ipairs(entries) do
			if entry.kind == "cd" and Cover.IsHealing(entry.spellID) and not onEvent[entry] then spare[entry] = true end
		end
		return spare
	end

	for i, event in ipairs(events) do
		local guard = 0
		while guard < 10 do
			guard = guard + 1
			local after = Cover.Count(events, entries)
			if #after[i] >= #before[i] then break end
			local time = math.max(0, event.time - Cover.PREP)
			local done = false
			-- A cooldown the new healer has left.
			if not event.group or ns.Groups.Of(event.split, newPlayer.name) == event.group then
				for _, spellID in ipairs(HealingKit(note, newPlayer)) do
					if not done and Ready(note, entries, newPlayer, spellID, event.phase, time) then
						table.insert(entries, { kind = "cd", spellID = spellID, who = newPlayer.name, phase = event.phase, time = time, new = true })
						done = true
					end
				end
			end
			-- A row that is spare, the nearest in time first.
			if not done then
				local spare, best, bestGap = Spare(after), nil, nil
				local at = ns.PhaseStart(note, event.phase) + time
				for _, entry in ipairs(entries) do
					local player = spare[entry] and Fits(entry, event) and PlayerOf(note, proposal, entry.who)
					if player and Ready(note, entries, player, entry.spellID, event.phase, time, entry) then
						local gap = math.abs(ns.PhaseStart(note, entry.phase or 1) + entry.time - at)
						if not bestGap or gap < bestGap then best, bestGap = entry, gap end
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
	proposal.short = Cover.Short(note, entries)
	return proposal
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
