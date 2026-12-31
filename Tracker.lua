-- Tracker: reminds you of chosen cooldowns from when you actually use them.
--
-- The player keeps one list of tracked spells per spec (Preferences > Auto tracking,
-- AutoTrack.lua; `ns.db.tracked[specID]`): automatic entries, spell entries without a
-- time. In combat, where the player has it switched on (open world, each dungeon and raid
-- difficulty; `ns.db.trackOn`), each of them is announced when its spell comes back after
-- a use. They carry the options of timed entries (early warning, countdown, sound,
-- display text). Timelines and raid notes run whatever is switched on here; a use they
-- plan at a fixed time holds the tracked spell back ("Don't use").
-- (Until 2026-12-11 the list was kept per timeline, `timeline.autos`: moved over at login.)
--
-- What the game allows in combat (tested in game):
--   * our own casts are visible (UNIT_SPELLCAST_SUCCEEDED),
--   * whether a cooldown is running is readable (isActive and isOnGCD of
--     C_Spell.GetSpellCooldown), also for charge spells, where it means "no charge left",
--   * how long is left is hidden, and so is the number of charges.
-- So "ready now" comes straight from the game, and the countdown before it is counted
-- from the cast with a length this addon measured itself (cast -> ready), saved per spec.
-- The spell data is not used for lengths: it says 0 for some spells that have a cooldown,
-- and it knows nothing about talents or set bonuses. When the measured lengths differ
-- (cooldown reduction), there is no countdown for that spell, only "ready now".
local _, ns = ...

local Tracker = {}
ns.Tracker = Tracker

local POLL = 0.1
local SETTLE = 1 -- seconds after a cast before "not on cooldown" is believed
local MAX_SAMPLES = 5
local VARIABLE_SPREAD = 3 -- seconds between shortest and longest sample: no countdown

local frame = CreateFrame("Frame")
local lastCast = {} -- [spellID] = GetTime() of the latest own cast
local wanted = {} -- [spellID] = true: tracked in some timeline, so measured whenever cast
local active = {} -- [spellID] = the automatic entry that is reminded of now (in combat, switched on)
local holdOnly = false -- tracking is switched off here: the spells are only saved for the raid's Use CDs
local states = {} -- [spellID] = state while it is cooling down or active
local holds = {} -- [spellID] = the "Don't use" text line shown for it
local spoken = {} -- [entry] = last countdown number said (see Voice.Tick)
local HOLD_SHOW = 6 -- seconds a "Don't use" warning stays up after the spell is ready
local HOLD_LEAD = 5 -- seconds before the spell is ready that the warning comes (measured lengths only)
local HOLD_COLOR = { 1, 0.45, 0.3 }
local PAIR_WINDOW = 30 -- seconds a spell is saved for a Use CDs while its own length is not measured
local sincePoll = 0

--- Tells whoever listens (`Tracker.onLog`) what the tracker sees and decides.
local function Log(spellID, text)
	if Tracker.onLog then Tracker.onLog(spellID, text) end
end

--- The spells that are reminded of right now, as a list of ids.
function Tracker.ActiveSpells()
	local ids = {}
	for id in pairs(active) do table.insert(ids, id) end
	return ids
end

--------------------------------------------------------------------------------
-- Reading the game
--

--- Is the spell's own cooldown running (for charge spells: no charge left)?
--- nil when the game does not say.
function Tracker.IsOnCooldown(spellID)
	local ok, running = pcall(function()
		local info = C_Spell.GetSpellCooldown(spellID)
		if info == nil or issecretvalue(info) then return nil end
		local onGCD, isActive = info.isOnGCD, info.isActive
		if issecretvalue(onGCD) or issecretvalue(isActive) or isActive == nil then return nil end
		return (not onGCD) and isActive and true or false
	end)
	if not ok then return nil end
	return running
end

--- GetTime() of your latest cast of the spell this session, or nil.
function Tracker.LastCast(spellID)
	return lastCast[spellID]
end

--- Does the spell have more than one charge? (Readable in combat too.)
function Tracker.HasCharges(spellID)
	local ok, result = pcall(function()
		local info = C_Spell.GetSpellCharges(spellID)
		if info == nil or issecretvalue(info) then return false end
		local max = info.maxCharges
		return not issecretvalue(max) and type(max) == "number" and max > 1
	end)
	return ok and result or false
end

--------------------------------------------------------------------------------
-- Measured cooldown lengths (per spec)
--

local function Store()
	local spec = ns.GetSpecID() or 0
	ns.db.learned[spec] = ns.db.learned[spec] or {}
	return ns.db.learned[spec]
end

--- Remember one measured cooldown (cast -> ready) of a spell.
function Tracker.Learn(spellID, seconds)
	if seconds < 2 then return end -- the global cooldown, not a cooldown
	local store = Store()
	local record = store[spellID] or { samples = {} }
	store[spellID] = record
	table.insert(record.samples, math.floor(seconds * 10 + 0.5) / 10)
	while #record.samples > MAX_SAMPLES do table.remove(record.samples, 1) end
	local sorted = {}
	for i, v in ipairs(record.samples) do sorted[i] = v end
	table.sort(sorted)
	record.length = sorted[math.ceil(#sorted / 2)]
	record.variable = (sorted[#sorted] - sorted[1]) > VARIABLE_SPREAD or nil
end

--- The measured length in seconds (the middle of the last samples), or nil.
function Tracker.Length(spellID)
	local record = Store()[spellID]
	return record and record.length or nil
end

--- True when the last measurements differ too much for a countdown.
function Tracker.IsVariable(spellID)
	local record = Store()[spellID]
	return record ~= nil and record.variable == true
end

--- The "Don't use" text shown when the spell is ready but a planned use is close. With
--- `partner` (the main spell it is used together with): the text while it is saved for that.
function Tracker.DefaultHoldText(spellID, partner)
	local name = C_Spell.GetSpellName(spellID) or "it"
	if partner == "useCDs" then return "Save " .. name .. " for Use CDs" end
	return "Don't use " .. name
end

--- One line for the editor: what is known about the spell's cooldown.
function Tracker.Describe(spellID)
	if Tracker.HasCharges(spellID) then
		return "Has charges: you are told when a charge is back after you ran out, and a warning line says when every charge is back."
	end
	local record = Store()[spellID]
	if not record or not record.length then
		return "Not measured yet: the first time you are only told when it is ready."
	end
	if record.variable then
		local low, high = math.huge, 0
		for _, v in ipairs(record.samples) do low, high = math.min(low, v), math.max(high, v) end
		return string.format("Cooldown varies (%d-%d s): no countdown, you are told when it is ready.", low, high)
	end
	return "Measured cooldown: " .. ns.FormatTime(record.length) .. " (countdown before it is ready)."
end

--------------------------------------------------------------------------------
-- Tracked spells (one list per spec) and where tracking is on
--

--- The tracked spells of a spec (default: the current one): automatic entries.
function Tracker.List(specID)
	specID = specID or ns.GetSpecID() or 0
	ns.db.tracked = ns.db.tracked or {}
	ns.db.tracked[specID] = ns.db.tracked[specID] or {}
	return ns.db.tracked[specID]
end

--- A DPS spec's list starts with the spec's usual offensive cooldowns (RankData.lua, the
--- major ones first), so that nobody has to add them before anything is tracked (the
--- user, 2026-12-15). Only spells the character has, only once per spec, and only into a
--- list that is empty; `again` (the page's "Reset to default spells") empties it first.
--- Returns how many were added.
function Tracker.Seed(specID, again)
	specID = specID or ns.GetSpecID()
	local usual = specID and ns.RankData.offensive[specID]
	if not usual then return 0 end
	ns.db.trackSeeded = ns.db.trackSeeded or {}
	local list = Tracker.List(specID)
	if again then
		for i = #list, 1, -1 do table.remove(list, i) end
	elseif ns.db.trackSeeded[specID] or #list > 0 then
		ns.db.trackSeeded[specID] = true
		return 0
	end
	local added = 0
	for _, ids in ipairs(usual) do
		for _, id in ipairs(ids) do
			if IsPlayerSpell(id) then
				table.insert(list, { id = ns.NewId(), spellID = id, kind = "spell", auto = true, time = 0 })
				added = added + 1
				break
			end
		end
	end
	-- (Nothing known yet, as at the very start of a login: tried again later.)
	if added > 0 then ns.db.trackSeeded[specID] = true end
	if again then ns:Send("TRACKED_CHANGED") end
	return added
end

--- Has this spec usual spells to start from?
function Tracker.HasUsual(specID)
	specID = specID or ns.GetSpecID()
	return specID ~= nil and ns.RankData.offensive[specID] ~= nil
end

--- The automatic entry for a spell, or nil.
function Tracker.Find(spellID, specID)
	for i, entry in ipairs(Tracker.List(specID)) do
		if entry.spellID == spellID then return entry, i end
	end
end

function Tracker.IsTracked(spellID)
	return Tracker.Find(spellID) ~= nil
end

--- Track a spell (one entry per spell). `entry` may carry options.
function Tracker.Add(spellID, entry, specID)
	if not spellID or Tracker.Find(spellID, specID) then return nil end
	entry = entry or {}
	entry.id = entry.id or ns.NewId()
	entry.spellID, entry.kind, entry.auto, entry.time, entry.phase = spellID, "spell", true, 0, nil
	table.insert(Tracker.List(specID), entry)
	ns:Send("TRACKED_CHANGED")
	return entry
end

function Tracker.Remove(spellID)
	local _, index = Tracker.Find(spellID)
	if not index then return end
	table.remove(Tracker.List(), index)
	ns:Send("TRACKED_CHANGED")
end

--- Where tracking can be switched on and off, in the order shown.
Tracker.CONTEXTS = {
	{ key = "world", label = "Open world and target dummies" },
	{ key = "dungeonNormal", label = "Normal", group = "Dungeons" },
	{ key = "dungeonHeroic", label = "Heroic", group = "Dungeons" },
	{ key = "dungeonMythic", label = "Mythic", group = "Dungeons" },
	{ key = "dungeonKeystone", label = "Mythic+", group = "Dungeons" },
	{ key = "raidLFR", label = "LFR", group = "Raids" },
	{ key = "raidNormal", label = "Normal", group = "Raids" },
	{ key = "raidHeroic", label = "Heroic", group = "Raids" },
	{ key = "raidMythic", label = "Mythic", group = "Raids" },
}
local DIFFICULTY = {
	party = { [1] = "dungeonNormal", [2] = "dungeonHeroic", [23] = "dungeonMythic", [8] = "dungeonKeystone" },
	raid = { [17] = "raidLFR", [14] = "raidNormal", [15] = "raidHeroic", [16] = "raidMythic" },
}

--- Where the player is now, as a key of Tracker.CONTEXTS. A dungeon or raid difficulty
--- that is not listed (timewalking) counts as Normal; everything else is "world".
function Tracker.Context()
	local _, instanceType, difficultyID = GetInstanceInfo()
	local map = DIFFICULTY[instanceType]
	if not map then return "world" end
	return map[difficultyID] or (instanceType == "party" and "dungeonNormal" or "raidNormal")
end

--- Is tracking switched on there? On everywhere until the player unticks it.
function Tracker.IsOn(key)
	local saved = ns.db.trackOn
	return not (saved and saved[key] == false)
end

--- The key of Tracker.CONTEXTS for a raid difficulty (of a raid note).
function Tracker.RaidContext(difficultyID)
	return DIFFICULTY.raid[difficultyID] or "raidNormal"
end

function Tracker.SetOn(key, on)
	ns.db.trackOn = ns.db.trackOn or {}
	ns.db.trackOn[key] = on and true or false
	ns:Send("TRACKED_CHANGED")
end

--------------------------------------------------------------------------------
-- Running
--

--- The sound when a tracked spell is ready: its own if it has one, else the sound effect
--- of its look.
local function EntrySound(entry)
	if entry.sound ~= nil then
		ns.PlaySoundKey(entry.sound)
	else
		ns.PlayLookSound(entry, "suffix")
	end
end

--- Is a use of the spell planned by hand, in an own timeline or the raid note, close
--- enough that the cooldown would not be back in time? Then the tracker keeps quiet
--- until the spell has been used.
--- Seconds until the next use of the spell planned by hand (own timeline or raid note)
--- that has not happened yet, or nil.
local function NextUse(spellID, now)
	local soonest
	for _, run in ipairs(ns.Engine:GetRuns()) do
		local fightTime = now - run.start
		for _, e in ipairs(run.entries) do
			if e.spellID == spellID and not e.auto and run.state[e.id] ~= "fired" then
				local remaining = (run.phaseStart[e.phase or 1] or 0) + e.time - fightTime
				if not soonest or remaining < soonest then soonest = remaining end
			end
		end
	end
	return soonest
end

--- Seconds until the raid note's next "Use CDs" for this player that has not come yet,
--- or nil. Every tracked spell is saved for it (the user, 2026-12-11: only what is
--- tracked counts, not the Use CDs list of CD priority).
local function NextCall(now)
	local soonest
	for _, run in ipairs(ns.Engine:GetRuns()) do
		local fightTime = now - run.start
		for _, e in ipairs(run.entries) do
			if e.useCDs and run.state[e.id] ~= "fired" then
				local remaining = (run.phaseStart[e.phase or 1] or 0) + e.time - fightTime
				if not soonest or remaining < soonest then soonest = remaining end
			end
		end
	end
	return soonest
end

--- Is the spell saved for a "Use CDs" of the raid note: one that comes before the spell
--- would be back, or within PAIR_WINDOW seconds while its length is not measured?
local function Called(spellID, now)
	local remaining = NextCall(now)
	return remaining ~= nil and remaining <= (Tracker.Length(spellID) or PAIR_WINDOW)
end

local function Planned(spellID, now)
	local length = Tracker.Length(spellID)
	local remaining = NextUse(spellID, now)
	if remaining ~= nil and (not length or remaining <= length) then return true end
	return Called(spellID, now)
end

local function Hide(s)
	if active[s.id] then ns.Speech.Forget(active[s.id]) end
	if s.shown and s.entry then ns.Display:RemoveReminder(s.entry) end
	if s.entry then spoken[s.entry] = nil end
	s.shown, s.said = false, false
end

--------------------------------------------------------------------------------
-- Spells that come ready close to each other. Two readings never overlap (ns.Speech in
-- Voice.lua: the rule for everything that is read out). Among the tracked spells the list
-- is the order of rank: a spell whose reading would overlap that of a spell above it, or
-- that is ready less than Tracker.Before(entry) seconds before it or Tracker.After(entry)
-- seconds after it ("Track on its own before" and "after"; the user, 2026-12-31: settings
-- of their own, not a result of how long the countdown is, and two of them: with 15 s left
-- of the one, the other can be used now), is not read out: it is shown without the voice, or as
-- the player chose for it (`entry.quiet`): true = not shown, except when it is ready
-- first: then as a text until the spell above it is read out; "never" = not shown (it is
-- always cast with that one, so it is on its own only NEVER_BEFORE seconds before it,
-- unless the player chose otherwise).
--

--- Move a tracked spell up (-1) or down (1) in the order of rank.
function Tracker.Move(spellID, direction)
	local list = Tracker.List()
	for index, entry in ipairs(list) do
		local to = index + direction
		if entry.spellID == spellID and list[to] then
			list[index], list[to] = list[to], entry
			ns:Send("TRACKED_CHANGED")
			return true
		end
	end
	return false
end

--- How many seconds before, and after, a spell above it a tracked spell must be ready to be
--- read out too. Never less in practice than the two readings take.
local APART, NEVER_BEFORE = 8, 15
function Tracker.Before(entry)
	return entry.before or (entry.quiet == "never" and NEVER_BEFORE or APART)
end

function Tracker.After(entry)
	return entry.after or APART
end

local GRACE = 1

--- Does the spell `id`, ready at `at`, come before or after the spells above it? The one
--- closest in time decides: "before" one that is still to be ready, "after" one that was
--- ready already; "together" when that is within a second. nil: there is none.
local function Side(id, at)
	local side, closest
	local function Take(distance, name)
		if not closest or distance < closest then side, closest = name, distance end
	end
	for _, entry in ipairs(Tracker.List()) do
		if entry.spellID == id then break end
		local s = active[entry.spellID] and states[entry.spellID]
		if s then
			for _, ready in ipairs({ s.readyAt or false, s.cooling and s.expected or false }) do
				if ready then
					if math.abs(ready - at) < 1 then return "together" end
					Take(math.abs(ready - at), ready > at and "before" or "after")
				end
			end
			-- (Used without having been seen to come back, as at the start of a fight; or
			-- ready since then and not used.)
			local cast = lastCast[entry.spellID]
			if cast and cast <= at then Take(at - cast, "after") end
			if not s.cooling and not s.readyAt then Take(math.huge, "after") end
		end
	end
	return side
end

--- "Don't track" (the user, 2026-12-31): the player wants nothing of the spell when it is
--- ready before the spells above it (`entry.noBefore`), or after them (`entry.noAfter`).
local function Untracked(entry, at)
	if not (entry.noBefore or entry.noAfter) then return false end
	local side = Side(entry.spellID, at)
	return (side == "before" and entry.noBefore or side == "after" and entry.noAfter) and true or false
end

--- How the spell `id`, ready at `at`, is told: nil = as usual, "silent" = shown without
--- the voice, "hidden" = not at all. Third value: for a spell that is shown only because
--- it is ready first, the seconds until the spell above it.
local function Company(id, at, now)
	local self = active[id] or Tracker.Find(id)
	if self and Untracked(self, at) then
		ns.Speech.Mute(self, at)
		return "hidden"
	end
	local said = {} -- { entry, t }: the readings that are to come or have been, in order of rank
	local mine, quiet, first, wait
	for _, entry in ipairs(Tracker.List()) do
		local other = entry.spellID
		local s = states[other]
		local t = other == id and at or (active[other] and s and s.cooling and not Planned(other, now) and s.expected) or nil
		if t then
			local near = false
			local from, to = ns.Speech.Span(entry, t)
			for _, above in ipairs(said) do
				local aboveFrom, aboveTo = ns.Speech.Span(above.entry, above.t)
				local close = (aboveFrom < to + GRACE and from < aboveTo + GRACE)
					or (above.t > t and above.t - t < Tracker.Before(entry))
					or (above.t <= t and t - above.t < Tracker.After(entry))
				if close then
					near = true
					if other == id then
						-- Ready first: before every spell above it that it comes with.
						if first == nil then first = true end
						if above.t <= t then first = false elseif not wait or above.t - t < wait then wait = above.t - t end
					end
				end
			end
			if other == id then
				mine, quiet = not near, entry.quiet
				break
			end
			-- (A spell with a sound effect or no sound is in nobody's way.)
			if not near and ns.Speech.Voiced(entry) and not Untracked(entry, t) then table.insert(said, { entry = entry, t = t }) end
		end
		-- What has been read out counts whatever became of the spell since: it is often used
		-- at once, and then it is its next time that is to come.
		if active[other] and s and s.heard then table.insert(said, { entry = entry, t = s.heard }) end
	end
	local entry = self
	if mine == false then
		if entry then ns.Speech.Mute(entry, at) end
		if quiet == "never" then return "hidden" end
		if quiet then
			if first then return "silent", nil, wait end
			return "hidden"
		end
		return "silent"
	end
	-- Not in the way of a tracked spell above it: the rule for everything decides
	-- (a Big defensive of the raid note comes before it, a Defensive after).
	if entry and ns.Speech.Voiced(entry) and not ns.Speech.MaySpeak(entry, at) then return "silent" end
	return nil
end
Tracker.Company = Company -- for the tests

--- The spell is ready (or will be in `lead` seconds), but a planned use is close: a short
--- "Don't use" line instead, with the sound chosen for it. It is not read out.
local function ShowHold(s, now, lead)
	local entry = active[s.id]
	local hold = holds[s.id]
	if not hold then
		hold = { id = "hold" .. s.id, kind = "text", time = 0, noNumber = true, showFor = HOLD_SHOW, color = HOLD_COLOR, hold = true }
		holds[s.id] = hold
	end
	-- Saved for the raid's Use CDs and for nothing of the player's own: say what for.
	local partner = Called(s.id, now) and not NextUse(s.id, now) and "useCDs" or nil
	hold.text = (entry.holdText and entry.holdText ~= "" and not partner) and entry.holdText
		or Tracker.DefaultHoldText(s.id, partner)
	hold.showFor = HOLD_SHOW + (lead or 0)
	ns.Display:RemoveReminder(hold)
	ns.Display:AddReminder(hold, now, "countdown")
	ns.Display:FireReminder(hold)
	ns.PlaySoundKey(ns.db.sound.atHold)
end

--- Every charge of a tracked spell is back (the user, 2026-12-15: a spell with charges is
--- not cast like a cooldown; the first charge is used and the next kept, so what matters
--- is that it now stands full and recharges nothing). The game hides the number of
--- charges in combat but not whether a charge is recharging, nor how many there can be.
--- A warning line with the "Don't use" sound, not read out.
function Tracker.ChargesFull(spellID)
	local ok, full, max = pcall(function()
		local info = C_Spell.GetSpellCharges(spellID)
		if info == nil or issecretvalue(info) then return nil end
		local recharging, most = info.isActive, info.maxCharges
		if recharging == nil or issecretvalue(recharging) then return nil end
		return not recharging, (not issecretvalue(most) and type(most) == "number") and most or nil
	end)
	if not ok then return nil end
	return full, max
end

local chargeLines = {}
local function ShowCharges(s, now, max)
	local line = chargeLines[s.id]
	if not line then
		line = { id = "charges" .. s.id, kind = "text", time = 0, noNumber = true, showFor = HOLD_SHOW, color = HOLD_COLOR, charges = true }
		chargeLines[s.id] = line
	end
	local name = C_Spell.GetSpellName(s.id) or "Spell"
	line.text = max and ("%s: %d charges back"):format(name, max) or (name .. ": all charges back")
	Log(s.id, "every charge is back: warning shown")
	ns.Display:RemoveReminder(line)
	ns.Display:AddReminder(line, now, "countdown")
	ns.Display:FireReminder(line)
	ns.PlaySoundKey(ns.db.sound.atHold)
end

--- The spell is ready: say so now.
local function Announce(s, now)
	local entry = active[s.id]
	if (holdOnly and Called(s.id, now)) or (not holdOnly and Planned(s.id, now)) then
		Log(s.id, "ready, but a use is planned at a fixed time: \"don't use\" shown instead")
		Hide(s)
		if not s.warned then ShowHold(s, now) end
		s.warned = nil
		return
	end
	s.warned = nil
	if holdOnly then
		-- Tracking is switched off here: the list only saves spells for the raid's Use CDs.
		Hide(s)
		return
	end
	local places = 0
	for index, other in ipairs(Tracker.List()) do
		if other.spellID == s.id then places = index end
	end
	ns.Speech.Offer(entry, now, places)
	local company, _, wait = Company(s.id, now, now)
	if company == "hidden" then
		Log(s.id, "ready with a spell above it, and set not to be shown then: nothing shown")
		Hide(s)
		return
	end
	Log(s.id, company and "ready with a spell above it: shown, not read out" or "ready: reminder shown")
	s.entry = entry
	if not s.shown then ns.Display:AddReminder(entry, now, "countdown") end
	-- Shown only because it is ready first: the text stays until the spell above it is due.
	entry.showFor = wait
	ns.Display:FireReminder(entry)
	entry.showFor = nil
	EntrySound(entry)
	if not s.said and not company then ns.Voice.OnFire(entry) end
	if (s.said or not company) and ns.Speech.Voiced(entry) then s.heard = now end
	ns.Speech.Forget(entry)
	spoken[entry] = nil
	s.shown, s.said = false, false
end

local function Poll()
	local now = GetTime()
	local soonest, soonestRemaining, soonestRoom
	local places = {}
	for index, entry in ipairs(Tracker.List()) do places[entry.spellID] = index end
	for id, s in pairs(states) do
		local running = Tracker.IsOnCooldown(id)
		if s.charges then
			local full, max = Tracker.ChargesFull(id)
			if full ~= nil then
				if full and s.recharging and active[id] and not holdOnly then ShowCharges(s, now, max) end
				s.recharging = not full
			end
		end
		if s.cooling and running ~= nil then
			if running then
				s.sawRunning = true
			elseif s.sawRunning or now - s.castAt > SETTLE then
				-- Back up. A charge spell that never ran out was castable all along.
				local wasOut = s.sawRunning or not s.charges
				if s.sawRunning and s.measureFrom then
					Tracker.Learn(id, now - s.measureFrom)
					Log(id, string.format("measured %.1f s, now using %.1f s", now - s.measureFrom, Tracker.Length(id) or 0))
				end
				s.cooling, s.expected = false, nil
				if active[id] and wasOut then
					s.readyAt = now
					Announce(s, now)
				else
					Log(id, not active[id] and "ready, but not reminded now (out of combat, or switched off here): nothing shown"
						or "still had a charge: nothing shown")
					Hide(s)
				end
			end
		end
		local entry = active[id]
		if s.cooling and s.expected and entry and not holdOnly then
			-- Warnings on the measured length; the game's "ready" still decides.
			local remaining = s.expected - now
			if remaining < 60 and not Planned(id, now) then ns.Speech.Offer(entry, s.expected, places[id] or 99) end
			-- Saved for a planned use: the warning comes a little before the spell is ready,
			-- not at the moment it lights up.
			if remaining <= HOLD_LEAD and not s.warned and Planned(id, now) then -- (never reached while holdOnly)
				s.warned = true
				Log(id, string.format("ready in %.1f s but saved for a planned use: warning shown", remaining))
				ShowHold(s, now, math.max(remaining, 0))
			end
			local warn, early = ns.WarnSeconds(entry), ns.EarlySeconds(entry)
			local due = (warn > 0 and remaining <= warn) or (early > 0 and remaining <= early)
			-- (The name is said a little before the countdown, so that it ends as the numbers begin.)
			local near = warn > 0 and remaining <= warn + 3 and not Planned(id, now)
			local company, room
			if due or s.shown or near then company, room = Company(id, s.expected, now) end
			if company == "hidden" then
				if s.shown then Hide(s) end -- a spell above it came close while it was counting down
			elseif (due or (near and not company and ns.Voice.Named(entry))) and s.shown ~= "countdown" and not Planned(id, now) then
				s.entry = entry
				-- (With the name said ahead of the countdown the text comes with it.)
				if warn > 0 and (remaining <= warn or not due) then
					if s.shown then
						ns.Display:SetPhase(entry, "countdown")
					else
						ns.Display:AddReminder(entry, s.expected, "countdown")
						ns.PlayLookSound(entry, "name")
					end
					s.shown = "countdown"
					Log(id, string.format("countdown started, %.1f s left by the measured length%s", remaining,
						company and " (with a spell above it: not read out)" or ""))
				elseif not s.shown then
					s.shown = "early"
					ns.Display:AddReminder(entry, s.expected, "early")
					ns.PlayLookSound(entry, "name")
					if not company then ns.Voice.OnEarly(entry, remaining) end
					Log(id, string.format("early warning, %.1f s left by the measured length", remaining))
				end
			end
			if s.shown and not s.said and not company and remaining <= ns.Voice.Lead(entry) then
				s.said = true
				ns.Voice.OnFire(entry)
			end
			if (s.shown == "countdown" or near) and not company and remaining > 0 and (not soonest or remaining < soonestRemaining) then
				soonest, soonestRemaining, soonestRoom = entry, remaining, room
			end
		end
		if not s.cooling and not active[id] then states[id] = nil end
	end
	-- Spoken numbers, unless a timed entry is being counted down right now.
	if soonest and not ns.Engine.counting then
		ns.Voice.Tick(spoken, { entry = soonest, remaining = soonestRemaining,
			from = math.min(ns.db.voice.from, ns.WarnSeconds(soonest), soonestRoom or math.huge) })
	end
	if next(states) == nil then frame:SetScript("OnUpdate", nil) end
end

local function StartPolling()
	sincePoll = 0
	frame:SetScript("OnUpdate", function(_, elapsed)
		sincePoll = sincePoll + elapsed
		if sincePoll < POLL then return end
		sincePoll = 0
		Poll()
	end)
end

local function State(spellID)
	local s = states[spellID]
	if not s then
		s = { id = spellID }
		states[spellID] = s
		StartPolling()
	end
	return s
end

--- When the cooldown should be back, counted from a cast; nil when there is no
--- trustworthy length (not measured, varies, or a charge spell).
local function Expected(s, castAt)
	if s.charges or Tracker.IsVariable(s.id) then return nil end
	local length = Tracker.Length(s.id)
	return length and castAt + length or nil
end

local function OnCast(spellID)
	if issecretvalue(spellID) or type(spellID) ~= "number" then return end
	local now = GetTime()
	lastCast[spellID] = now
	if not wanted[spellID] and not active[spellID] then return end
	local s = State(spellID)
	Hide(s)
	s.warned = nil
	s.charges = Tracker.HasCharges(spellID)
	-- A second cast while the first recharge still runs cannot be measured.
	s.measureFrom = (not s.cooling and not s.charges) and now or nil
	s.cooling, s.sawRunning, s.castAt = true, false, now
	s.expected = Expected(s, now)
	Log(spellID, "cast seen" .. (s.expected and string.format(", expected back in %.1f s", s.expected - now) or ", no measured length yet")
		.. (active[spellID] and "" or " (not reminded now: out of combat, or switched off here)"))
end

local inCombat = false

--- Which spells are reminded of now: the spec's tracked spells while in combat where
--- tracking is switched on. Called when combat, the list or the runs change.
local function RefreshActive(runStarted)
	local now = GetTime()
	local was = active
	active = {}
	-- Where tracking is switched off the list still saves the spells for a "Use CDs" of
	-- the raid note (the user, 2026-12-15): "Save X for Use CDs", and nothing else.
	local on = Tracker.IsOn(Tracker.Context())
	holdOnly = not on
	if inCombat and (on or NextCall(now) ~= nil) then
		for _, entry in ipairs(Tracker.List()) do active[entry.spellID] = entry end
	end
	for id in pairs(was) do
		if not active[id] then
			Log(id, "combat ended or tracking switched off: no longer reminded")
			if states[id] then
				Hide(states[id])
				states[id].heard, states[id].readyAt = nil, nil
			end
		end
	end
	for id in pairs(active) do
		-- (When a timeline starts in the middle of combat, a tracked spell that is ready
		-- is looked at again: the timeline may plan a use of it.)
		if not was[id] or runStarted == true then
			local s = State(id)
			if not s.cooling then
				s.charges = Tracker.HasCharges(id)
				if Tracker.IsOnCooldown(id) then
					-- Used before the fight began; counted from the cast if we saw it.
					s.cooling, s.sawRunning, s.castAt, s.measureFrom = true, true, lastCast[id] or now, nil
					s.expected = lastCast[id] and Expected(s, lastCast[id]) or nil
					Log(id, "combat began: on cooldown")
				elseif (holdOnly and Called(id, now)) or (not holdOnly and Planned(id, now)) then
					Announce(s, now) -- saved for a planned use: say so
				else
					-- Ready at the start: no reminder, you cast it when the fight begins.
					Log(id, "combat began: ready, nothing shown")
				end
			end
		end
	end
end

--- The lists that were kept per timeline until 2026-12-11 (and "auto" lines of an
--- imported timeline) move to the list of the timeline's spec.
local function MoveFromTimelines()
	for _, timeline in ipairs(ns.db.timelines) do
		local specID = timeline.autos and (timeline.specID or ns.GetSpecID())
		if specID then
			for _, entry in ipairs(timeline.autos) do
				if entry.spellID and not Tracker.Find(entry.spellID, specID) then
					entry.auto, entry.kind, entry.time, entry.phase = true, "spell", 0, nil
					entry.id = entry.id or ns.NewId()
					table.insert(Tracker.List(specID), entry)
				end
			end
			timeline.autos = nil
		end
	end
end

local function RefreshWanted()
	MoveFromTimelines()
	Tracker.Seed()
	wanted = {}
	for _, entry in ipairs(Tracker.List()) do
		wanted[entry.spellID] = true
		entry.with, entry.say = nil, nil -- (older data: Spell combos are gone)
		entry.warn = nil -- (the countdown is set per spell on the Cooldowns tab since 2026-12-15)
		entry.label, entry.holdText = nil, nil -- (their settings are gone, 2026-12-15)
		if entry.apart then -- (one number for both, for an hour on 2026-12-31)
			entry.before, entry.after, entry.apart = entry.apart, entry.apart, nil
		end
	end
	RefreshActive()
end

ns:OnInit(function()
	ns.db.pairs = nil -- (Spell combos, gone 2026-12-11)
	RefreshWanted()
	inCombat = InCombatLockdown() and true or false
	ns:Listen("TIMELINES_CHANGED", function() RefreshWanted() end)
	ns:Listen("TRACKED_CHANGED", function() RefreshWanted() end)
	ns:Listen("RUN_STARTED", function() RefreshActive(true) end)
	ns:Listen("RUN_STOPPED", function() RefreshActive() end)
	ns:On("PLAYER_REGEN_DISABLED", function()
		inCombat = true
		RefreshActive()
	end)
	ns:On("PLAYER_REGEN_ENABLED", function()
		inCombat = false
		RefreshActive()
	end)
	ns:On("PLAYER_SPECIALIZATION_CHANGED", function() RefreshWanted() end)
	ns:On("PLAYER_ENTERING_WORLD", function() RefreshWanted() end)
	frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	-- OnEvent args: frame, event, unit, castGUID, spellID
	frame:SetScript("OnEvent", function(_, _, _, _, spellID) OnCast(spellID) end)
end)
