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
-- What the game allows in combat (tested in game with /cr cdtest):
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
local states = {} -- [spellID] = state while it is cooling down or active
local holds = {} -- [spellID] = the "Don't use" text line shown for it
local spoken = {} -- [entry] = last countdown number said (see Voice.Tick)
local HOLD_SHOW = 6 -- seconds a "Don't use" warning stays up after the spell is ready
local HOLD_LEAD = 5 -- seconds before the spell is ready that the warning comes (measured lengths only)
local HOLD_COLOR = { 1, 0.45, 0.3 }
local PAIR_WINDOW = 30 -- seconds a spell is saved for its partner while its own length is not measured
local PAIR_NEAR = 10 -- seconds around the partner's planned time in which the tracked spell is silent
local sincePoll = 0
local logging = false -- /cr tracklog: say in chat what the tracker sees and decides

local function Log(spellID, text)
	if not logging then return end
	ns.Print(string.format("|cff888888track|r %s: %s", C_Spell.GetSpellName(spellID) or tostring(spellID), text))
end

function Tracker.ToggleLog()
	logging = not logging
	ns.Print(logging and "Tracker log on: casts and decisions for tracked cooldowns are printed. /cr tracklog again turns it off."
		or "Tracker log off.")
	if not logging then return end
	local names = {}
	for id in pairs(active) do table.insert(names, C_Spell.GetSpellName(id) or tostring(id)) end
	ns.Print("Reminded of right now: " .. (#names > 0 and table.concat(names, ", ") or "nothing (out of combat, tracking switched off here, or no tracked spells: Preferences > Auto tracking)"))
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
	if partner then return "Save " .. name .. " for " .. (C_Spell.GetSpellName(partner) or "the next use") end
	return "Don't use " .. name
end

--- One line for the editor: what is known about the spell's cooldown.
function Tracker.Describe(spellID)
	if Tracker.HasCharges(spellID) then
		return "Has charges: you are told when a charge is back after you ran out."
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

local function EntrySound(entry)
	if entry.sound ~= nil then return entry.sound end
	return ns.db.sound.atZero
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

--- Seconds until the raid note's next "Use CDs" that this spell is one of the player's
--- spells for (their order for that event), and that has not come yet; or nil.
local function NextCall(spellID, now)
	local function Has(list)
		for _, id in ipairs(list or {}) do
			if id == spellID then return true end
		end
		return false
	end
	local soonest
	for _, run in ipairs(ns.Engine:GetRuns()) do
		local fightTime = now - run.start
		for _, e in ipairs(run.entries) do
			if e.useCDs and run.state[e.id] ~= "fired" and Has(e.defList) then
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
	local remaining = NextCall(spellID, now)
	return remaining ~= nil and remaining <= (Tracker.Length(spellID) or PAIR_WINDOW)
end

local function Planned(spellID, now)
	local length = Tracker.Length(spellID)
	local remaining = NextUse(spellID, now)
	if remaining ~= nil and (not length or remaining <= length) then return true end
	return Called(spellID, now)
end

--- Seconds since the latest use of the spell planned by hand came due, or nil.
local function LastUse(spellID, now)
	local latest
	for _, run in ipairs(ns.Engine:GetRuns()) do
		local fightTime = now - run.start
		for _, e in ipairs(run.entries) do
			if e.spellID == spellID and not e.auto and run.state[e.id] == "fired" then
				local since = fightTime - ((run.phaseStart[e.phase or 1] or 0) + e.time)
				if since >= 0 and (not latest or since < latest) then latest = since end
			end
		end
	end
	return latest
end

--- The main spell this automatic entry is used together with (Spell pairs tab), or nil.
local function MainOf(entry)
	local pair = ns.PairOf(entry.spellID)
	return pair and pair.main or nil
end

--- Used together: is the main spell of this automatic entry planned so close that the
--- entry's own cooldown would not be back for it? Returns the seconds until then, or nil.
--- Until the own length is measured, the spell is saved for the last PAIR_WINDOW seconds.
local function HeldFor(entry, now)
	local main = MainOf(entry)
	if not main then return nil end
	local remaining = NextUse(main, now)
	if not remaining then return nil end
	return remaining <= (Tracker.Length(entry.spellID) or PAIR_WINDOW) and remaining or nil
end

--- Used together: did the main spell's planned use just come due? Then the tracked spell
--- is cast with it and gets no reminder of its own, also when it is ready a moment later.
local function JustUsedTogether(entry, now)
	local main = MainOf(entry)
	local since = main and LastUse(main, now)
	return since ~= nil and since <= PAIR_NEAR
end

--- Mark a tracked spell as saved for its main spell until `untilTime` (nil: no longer).
--- When the tracked spell is the one named of the two, the main spell's line follows.
local function SetHeld(s, untilTime)
	local changed = (s.heldUntil == nil) ~= (untilTime == nil)
	s.heldUntil = untilTime
	local pair = ns.PairOf(s.id)
	if not changed or not pair or pair.say ~= "with" then return end
	for _, run in ipairs(ns.Engine:GetRuns()) do
		for _, e in ipairs(run.entries) do
			if e.spellID == pair.main and not e.auto then ns.Display:UpdateReminder(e) end
		end
	end
end

--- The entry that is named, on screen and by the voice, in place of `entry`: the tracked
--- spell used together with it, when that one was chosen as the spell to show and say
--- and it is ready (or about to be) for this use. Otherwise `entry` itself.
function Tracker.SpokenFor(entry)
	if entry.auto or not entry.spellID then return entry end
	local now = GetTime()
	for _, pair in ipairs(ns.PairsOfMain(entry.spellID)) do
		local auto, s = active[pair.with], states[pair.with]
		if pair.say == "with" and auto and s then
			if not s.cooling then return auto end
			if s.expected and s.expected - now <= (NextUse(pair.main, now) or 0) + PAIR_NEAR then return auto end
		end
	end
	return entry
end

local function Hide(s)
	if s.shown and s.entry then ns.Display:RemoveReminder(s.entry) end
	if s.entry then spoken[s.entry] = nil end
	s.shown, s.said = false, false
end

--- The spell is ready (or will be in `lead` seconds), but a planned use is close: a short
--- "Don't use" line instead, with the sound chosen for it. It is not read out.
local function ShowHold(s, now, partner, lead)
	local entry = active[s.id]
	local hold = holds[s.id]
	if not hold then
		hold = { id = "hold" .. s.id, kind = "text", time = 0, noNumber = true, showFor = HOLD_SHOW, color = HOLD_COLOR, hold = true }
		holds[s.id] = hold
	end
	-- Saved for the raid's Use CDs and for nothing of the player's own: say what for.
	if not partner and Called(s.id, now) and not NextUse(s.id, now) then partner = "useCDs" end
	hold.text = (entry.holdText and entry.holdText ~= "" and partner ~= "useCDs") and entry.holdText
		or Tracker.DefaultHoldText(s.id, partner)
	hold.showFor = HOLD_SHOW + (lead or 0)
	ns.Display:RemoveReminder(hold)
	ns.Display:AddReminder(hold, now, "countdown")
	ns.Display:FireReminder(hold)
	ns.PlaySoundKey(ns.db.sound.atHold)
end

--- The spell is ready: say so now.
local function Announce(s, now)
	local entry = active[s.id]
	if Planned(s.id, now) then
		Log(s.id, "ready, but a use is planned at a fixed time: \"don't use\" shown instead")
		Hide(s)
		if not s.warned then ShowHold(s, now) end
		s.warned = nil
		return
	end
	if JustUsedTogether(entry, now) then
		Log(s.id, "ready just after the spell it is used with came due: cast together, nothing shown")
		Hide(s)
		s.warned = nil
		return
	end
	local together = HeldFor(entry, now)
	if together then
		Log(s.id, string.format("ready, saved for the spell it is used with (planned in %.0f s)", together))
		Hide(s)
		SetHeld(s, now + together)
		-- Close to the planned time the main spell's own line is up: no second text.
		if not s.warned and together > PAIR_NEAR then ShowHold(s, now, MainOf(entry)) end
		s.warned = nil
		return
	end
	Log(s.id, "ready: reminder shown")
	s.warned = nil
	s.entry = entry
	if not s.shown then ns.Display:AddReminder(entry, now, "countdown") end
	ns.Display:FireReminder(entry)
	ns.PlaySoundKey(EntrySound(entry))
	if not s.said then ns.Voice.OnFire(entry) end
	spoken[entry] = nil
	s.shown, s.said = false, false
end

local function Poll()
	local now = GetTime()
	local soonest, soonestRemaining
	for id, s in pairs(states) do
		local running = Tracker.IsOnCooldown(id)
		local paired = active[id]
		local main = paired and MainOf(paired)
		if not s.cooling and paired and main then
			-- Ready and used together with another spell: saved while that one is close.
			-- At its time only one of the two is named, on screen and by the voice (see
			-- SpokenFor); the tracked spell gets no line of its own.
			local remaining = NextUse(main, now)
			if s.heldUntil then
				if remaining then
					s.heldUntil = now + remaining
				else
					local due = now >= s.heldUntil - 1
					SetHeld(s, nil)
					if due then
						Log(id, "the spell it was saved for is due: used together, no reminder of its own")
					else
						Announce(s, now) -- the planned use is gone
					end
				end
			elseif HeldFor(paired, now) then
				Announce(s, now)
			end
		elseif s.heldUntil then
			SetHeld(s, nil)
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
					Announce(s, now)
				else
					Log(id, not active[id] and "ready, but not reminded now (out of combat, or switched off here): nothing shown"
						or "still had a charge: nothing shown")
					Hide(s)
				end
			end
		end
		local entry = active[id]
		if s.cooling and s.expected and entry then
			-- Warnings on the measured length; the game's "ready" still decides.
			local remaining = s.expected - now
			-- Saved for a planned use: the warning comes a little before the spell is ready,
			-- not at the moment it lights up.
			if remaining <= HOLD_LEAD and not s.warned then
				local own = Planned(id, now)
				local together = not own and HeldFor(entry, now)
				-- Not when the main spell is due about when this one is ready: its line is up.
				if own or (together and together - remaining > PAIR_NEAR) then
					s.warned = true
					Log(id, string.format("ready in %.1f s but saved for a planned use: warning shown", remaining))
					ShowHold(s, now, not own and MainOf(entry) or nil, math.max(remaining, 0))
				end
			end
			local warn, early = ns.WarnSeconds(entry), ns.EarlySeconds(entry)
			local due = (warn > 0 and remaining <= warn) or (early > 0 and remaining <= early)
			if due and s.shown ~= "countdown" and not Planned(id, now) and not HeldFor(entry, now)
				and not JustUsedTogether(entry, now) then
				s.entry = entry
				if warn > 0 and remaining <= warn then
					if s.shown then
						ns.Display:SetPhase(entry, "countdown")
					else
						ns.Display:AddReminder(entry, s.expected, "countdown")
						ns.PlaySoundKey(ns.db.sound.atWarn)
					end
					s.shown = "countdown"
					Log(id, string.format("countdown started, %.1f s left by the measured length", remaining))
				elseif not s.shown then
					s.shown = "early"
					ns.Display:AddReminder(entry, s.expected, "early")
					ns.PlaySoundKey(ns.db.sound.atWarn)
					ns.Voice.OnEarly(entry, remaining)
					Log(id, string.format("early warning, %.1f s left by the measured length", remaining))
				end
			end
			if s.shown and (HeldFor(entry, now) or JustUsedTogether(entry, now)) then
				Hide(s) -- the main spell came close while this one was counting down
			end
			if s.shown and not s.said and remaining <= ns.Voice.Lead(entry) then
				s.said = true
				ns.Voice.OnFire(entry)
			end
			if s.shown == "countdown" and remaining > 0 and (not soonest or remaining < soonestRemaining) then
				soonest, soonestRemaining = entry, remaining
			end
		end
		if not s.cooling and not active[id] then states[id] = nil end
	end
	-- Spoken numbers, unless a timed entry is being counted down right now.
	if soonest and not ns.Engine.counting then
		ns.Voice.Tick(spoken, { entry = soonest, remaining = soonestRemaining,
			from = math.min(ns.db.voice.from, ns.WarnSeconds(soonest)) })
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
	SetHeld(s, nil)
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
	if inCombat and Tracker.IsOn(Tracker.Context()) then
		for _, entry in ipairs(Tracker.List()) do active[entry.spellID] = entry end
	end
	for id in pairs(was) do
		if not active[id] then
			Log(id, "combat ended or tracking switched off: no longer reminded")
			if states[id] then
				Hide(states[id])
				states[id].heldUntil = nil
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
				elseif Planned(id, now) or HeldFor(active[id], now) then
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
	wanted = {}
	for _, entry in ipairs(Tracker.List()) do
		wanted[entry.spellID] = true
		-- The pairing was first set on the entry: moved to the pairs of the spec.
		if entry.with and ns.GetSpecID() then
			if not ns.PairOf(entry.spellID) then
				table.insert(ns.Pairs(), { main = entry.with, with = entry.spellID, say = entry.say == "self" and "with" or nil })
			end
			entry.with, entry.say = nil, nil
		end
	end
	RefreshActive()
end

ns:OnInit(function()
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
