-- Engine: runs timelines and tells the display what is queued, what is being
-- warned (early heads-up, countdown) and what fires now.
--
-- Several timelines can run together: on a raid boss both your own raid timeline
-- and the raid leader's note start at ENCOUNTER_START. Note runs come first, and
-- when speech would collide the note's voice wins (your own entry still shows as text).
--
-- Triggers:
--   dummy  - entering combat outside dungeons/raids (PLAYER_REGEN_DISABLED), stops on leaving combat
--   raid   - ENCOUNTER_START with matching encounterID + difficulty (own timeline and note),
--            stops on ENCOUNTER_END
--   custom - started and stopped by hand (control frame). "Play" in the editor runs any
--            other timeline or a note the same way, as a test: Engine:GetTest
--
-- Phases: raid timelines and notes count entry times from the start of their phase.
-- Phases start at their expected times, but in a boss fight with BigWigs or DBM loaded,
-- later phases wait for the boss mod's stage change (each new stage = next phase).
-- Entries of a phase that ended early are dropped. /cr phase moves on by hand.
local _, ns = ...

local Engine = {}
ns.Engine = Engine

local UPDATE_INTERVAL = 0.05
local ticker = CreateFrame("Frame")

-- Active runs: { timeline, entries, source, isNote, start, lastTime,
--   state = { [entryId] = "early" | "countdown" | "fired" }, spoken = { [entryId] = n },
--   phase = current phase, phaseStart = { [phase] = seconds from start }, waitSignal }
local runs = {}
local stageCount = 1 -- phases begun in this fight (shared by all runs)
local sinceUpdate = 0
local queue, queueStarts = {}, {} -- reused every tick

local NAME_AHEAD = 3 -- seconds before a countdown that its name may begin

--- The sound at an entry's time: its own if it has one, else the sound effect of its look.
local function EntrySound(entry)
	if entry.sound ~= nil then
		ns.PlaySoundKey(entry.sound)
	else
		ns.PlayLookSound(entry, "suffix")
	end
end

--- Does a phase of this run still wait for the boss mod? Not when every phase between
--- the current one and it is on a timer: those start by the clock.
local function Waits(run, phase)
	for p = run.phase + 1, phase do
		if not run.fixed[p] then return true end
	end
	return false
end

--- Process one run. Returns the soonest entry in its countdown that is read out, and its
--- remaining time. Who is read out when two come close: ns.Speech (Voice.lua).
--- Is the spell planned by a raid note, for this player, so soon after `at` (seconds into
--- the fight) that a use at `at` would leave it on cooldown then? The user's rule,
--- 2026-12-15: a spell that is both an external and a defensive (Ironbark, Pain
--- Suppression) is not shown as the player's defensive when the note needs it.
function Engine.Saved(spellID, at)
	for _, run in ipairs(runs) do
		for _, entry in ipairs(run.entries) do
			if entry.cdLength and entry.spellID == spellID and run.state[entry.id] ~= "fired" then
				local use = (run.phaseStart[entry.phase or 1] or 0) + entry.time
				local length = entry.cdLength > 0 and entry.cdLength or 180
				if use >= at - 1 and at + length > use then return true end
			end
		end
	end
	return false
end

local function TickRun(run, fightTime)
	local soonest, soonestRemaining
	-- A phase on a timer starts by itself, boss mod or not.
	while run.fixed[run.phase + 1] and fightTime >= run.phaseStart[run.phase + 1] do
		run.phase = run.phase + 1
	end
	-- Waiting for the boss mod: a later phase that is overdue slides forward.
	local nextStart = run.waitSignal and not run.fixed[run.phase + 1] and run.phaseStart[run.phase + 1]
	if nextStart and fightTime > nextStart then
		local delta = fightTime - nextStart
		for p = run.phase + 1, #run.phaseStart do run.phaseStart[p] = run.phaseStart[p] + delta end
	end
	for _, entry in ipairs(run.entries) do
		local entryPhase = entry.phase or 1
		-- (A warning for a change of phase that has come already is dropped.)
		if entry.phaseWarn and run.phase > entryPhase then run.state[entry.id] = "fired" end
		local state = run.state[entry.id]
		local base = run.phaseStart[entryPhase] or 0
		if state ~= "fired" and run.waitSignal and Waits(run, entryPhase) then
			-- Not started yet: show as upcoming only.
			queue[#queue + 1] = entry
			queueStarts[#queueStarts + 1] = run.start + base
		elseif state ~= "fired" then
			local remaining = base + entry.time - fightTime
			local phase = ns.EntryPhase(entry, remaining)
			local expires = run.start + base + entry.time
			ns.TargetGlow.Offer(entry, remaining, expires)
			-- Speech is sent a moment early (Voice.Lead), so it is heard on time. What is
			-- shown on screen and the sound effects stay exactly on time.
			local lead = ns.Voice.Lead(entry)
			local early = ns.EarlySeconds(entry)
			if remaining < 60 then ns.Speech.Offer(entry, expires, 0) end
			local speak = remaining > 60 or ns.Speech.MaySpeak(entry, expires)
			run.said = run.said or { name = {}, early = {} }
			-- A defensive shows the first spell of its list that is ready; the choice
			-- follows the cooldowns from just before it is first shown until its time.
			if entry.role == "def" and ns.IsDefensive(entry)
				and remaining <= math.max(early, ns.WarnSeconds(entry)) + lead + 0.5 then
				local at = base + entry.time
				local pick = ns.PickDefensive(entry, function(id) return Engine.Saved(id, at) end)
				if pick ~= ns.picked[entry] then
					ns.picked[entry] = pick
					ns.Display:UpdateReminder(entry)
				end
			end
			if speak and lead > 0 and remaining > 0 then
				if remaining <= lead and not run.said.name[entry.id] then
					run.said.name[entry.id] = true
					ns.Voice.OnFire(entry)
				elseif early > 0 and phase == "queued" and remaining <= early + lead and not run.said.early[entry.id] then
					run.said.early[entry.id] = true
					ns.Voice.OnEarly(entry, early)
				end
			end
			-- The one whose name and numbers are said: from a little before its countdown,
			-- so that the name ends as the numbers begin (Voice.Tick).
			local warn = ns.WarnSeconds(entry)
			if speak and remaining > 0 and warn > 0 and remaining <= warn + NAME_AHEAD
				and (not soonest or remaining < soonestRemaining) then
				soonest, soonestRemaining = entry, remaining
			end
			if phase == "now" then
				if not state then
					ns.Display:AddReminder(entry, expires, "countdown")
				end
				run.state[entry.id] = "fired"
				ns.Display:FireReminder(entry)
				EntrySound(entry)
				if speak and not run.said.name[entry.id] then
					ns.Voice.OnFire(entry)
				end
				ns.Speech.Forget(entry)
			elseif phase == "queued" and not state and warn > 0 and ns.Voice.Named(entry) then
				-- The name is being said ahead of the countdown: the text comes with it
				-- (the number waits for the countdown; Display).
				run.state[entry.id] = "countdown"
				ns.Display:AddReminder(entry, expires, "countdown")
				ns.PlayLookSound(entry, "name")
			elseif phase == "queued" and state == "countdown" then
				-- shown already, waiting for its countdown
			elseif phase == "queued" then
				queue[#queue + 1] = entry
				queueStarts[#queueStarts + 1] = run.start + base
			else
				if not state then
					run.state[entry.id] = phase
					ns.Display:AddReminder(entry, expires, phase)
					ns.PlayLookSound(entry, "name")
					if phase == "early" and speak and not run.said.early[entry.id] then
						ns.Voice.OnEarly(entry, remaining)
					end
				elseif state == "early" and phase == "countdown" then
					run.state[entry.id] = "countdown"
					ns.Display:SetPhase(entry, "countdown")
				end
			end
		end
	end
	return soonest, soonestRemaining
end

local function SortQueue()
	-- Insertion sort on the parallel arrays (at most a few dozen items).
	for i = 2, #queue do
		local e, s = queue[i], queueStarts[i]
		local key = s + e.time
		local j = i - 1
		while j >= 1 and queueStarts[j] + queue[j].time > key do
			queue[j + 1], queueStarts[j + 1] = queue[j], queueStarts[j]
			j = j - 1
		end
		queue[j + 1], queueStarts[j + 1] = e, s
	end
end

local function OnUpdate(_, elapsed)
	sinceUpdate = sinceUpdate + elapsed
	if sinceUpdate < UPDATE_INTERVAL then return end
	sinceUpdate = 0

	local now = GetTime()
	for i = #queue, 1, -1 do queue[i], queueStarts[i] = nil, nil end

	local soonest, remaining, ownFrom
	for _, run in ipairs(runs) do
		local entry, left = TickRun(run, now - run.start)
		if entry and (not soonest or left < remaining) then soonest, remaining = entry, left end
	end

	SortQueue()
	ns.Display:SetQueue(queue, queueStarts)

	-- Spoken numbers only during an entry's countdown, never from further out than it.
	Engine.counting = soonest ~= nil -- the tracker keeps its own spoken numbers quiet meanwhile
	if soonest then
		ownFrom = math.min(ns.db.voice.from, ns.WarnSeconds(soonest))
		local spoken = runs[1].spoken -- shared by all runs, keyed by entry table
		ns.Voice.Tick(spoken, { entry = soonest, remaining = remaining, from = ownFrom })
	end

	-- Custom runs have no natural end, so stop once everything has played out. With
	-- tracked cooldowns there is always more to come: those run until stopped by hand.
	local first = runs[1]
	local tracking = first and first.timeline.autos and #first.timeline.autos > 0
	if first and first.source == "custom" and not tracking
		and now - first.start > first.lastTime + ns.db.display.nowDuration + 1 then
		Engine:Stop("finished")
	end
end

--- Entries to run for a timeline: a note shows only what applies to this player.
local function EntriesFor(timeline)
	if timeline.kind == "note" then
		return ns.Notes.BuildView(timeline)
	end
	ns.SortEntries(timeline)
	return timeline.entries
end

-- A warning before every change of phase (the user, 2026-12-15: so that nobody uses their
-- cooldowns just before it; the choice is the player's). A text line of its own in the
-- phase that is ending, PHASE_WARN seconds before the next one. Only before a phase that
-- starts on a timer (`fixed`, Ula'tek): where a phase follows the boss's health nobody
-- knows when it comes, so there is no warning (the user's rule for every boss to come).
Engine.PHASE_WARN = 15
Engine.PHASE_WARN_TEXT = "Phase change soon: hold your CDs"
local PHASE_WARN_COLOR = { 1, 0.25, 0.2 }

local function PhaseWarnings(phaseStart, fixed)
	local list = {}
	for p = 2, #phaseStart do
		if fixed[p] then
			local length = phaseStart[p] - phaseStart[p - 1]
			table.insert(list, {
				id = "phasewarn" .. p, kind = "text", text = Engine.PHASE_WARN_TEXT, color = PHASE_WARN_COLOR,
				phase = p - 1, time = math.max(0, length - Engine.PHASE_WARN), phaseWarn = true,
				warn = 0, noNumber = true, showFor = 8, sound = ns.db.sound.atHold, rank = 1,
			})
		end
	end
	return list
end

--- Is a boss mod loaded that reports stage changes?
function Engine.HasStageSource()
	return BigWigsLoader ~= nil or DBM ~= nil
end

--- Add a timeline to the running set without stopping the others.
function Engine:Add(timeline, source)
	local entries = EntriesFor(timeline)
	local phases = ns.GetPhases(timeline)
	local phaseStart, fixed = {}, {}
	for i = 1, #phases do
		phaseStart[i] = ns.PhaseStart(timeline, i)
		fixed[i] = phases[i].fixed == true or nil
	end
	-- The warnings before a change of phase, once: not in a second timeline of the same fight.
	local warned = false
	for _, other in ipairs(runs) do
		for _, entry in ipairs(other.entries) do
			if entry.phaseWarn then warned = true end
		end
	end
	if #phases > 1 and not warned and (timeline.kind == "note" or timeline.kind == "raid") then
		local all = {}
		for _, entry in ipairs(entries) do table.insert(all, entry) end
		for _, entry in ipairs(PhaseWarnings(phaseStart, fixed)) do table.insert(all, entry) end
		entries = all
	end
	local lastTime = 0
	for _, entry in ipairs(entries) do
		ns.picked[entry] = nil
		-- Resolve names/icons now so item data is requested before it is needed.
		ns.GetEntryDisplay(entry)
		local shownUntil = (phaseStart[entry.phase or 1] or 0) + entry.time + (entry.showFor or 0)
		if shownUntil > lastTime then lastTime = shownUntil end
	end
	local run = {
		timeline = timeline,
		entries = entries,
		source = source,
		isNote = timeline.kind == "note",
		start = GetTime(),
		state = {},
		spoken = runs[1] and runs[1].spoken or {},
		lastTime = lastTime,
		phase = 1,
		phaseStart = phaseStart,
		fixed = fixed, -- [phase] = true: starts on a timer, not on the boss mod's signal
		waitSignal = source == "raid" and #phases > 1 and Engine.HasStageSource(),
	}
	if run.isNote then
		table.insert(runs, 1, run)
	else
		table.insert(runs, run)
	end
	sinceUpdate = UPDATE_INTERVAL
	ticker:SetScript("OnUpdate", OnUpdate)
	ns:Send("RUN_STARTED", timeline, source)
	return run
end

--- Stop everything and run only `timeline`.
function Engine:Start(timeline, source)
	if #runs > 0 then
		self:Stop("restart")
	end
	stageCount = 1
	return self:Add(timeline, source)
end

--- Pause and go on (the control frame, for a timeline started by hand): the clock stands
--- still, what is on screen is taken away and comes again by the clock when it goes on.
local pausedAt
function Engine:IsPaused()
	return pausedAt ~= nil
end

function Engine:Pause()
	if #runs == 0 or pausedAt then return end
	pausedAt = GetTime()
	Engine.counting = false
	ticker:SetScript("OnUpdate", nil)
	ns.Display:ClearReminders()
	ns.TargetGlow.StopAll()
	ns.Speech.Reset()
	for _, run in ipairs(runs) do
		for _, entry in ipairs(run.entries) do
			if run.state[entry.id] ~= "fired" then
				run.state[entry.id] = nil
				if run.said then run.said.name[entry.id], run.said.early[entry.id] = nil, nil end
			end
		end
	end
	ns:Send("RUN_PAUSED", true)
end

function Engine:Resume()
	if not pausedAt then return end
	local waited = GetTime() - pausedAt
	pausedAt = nil
	for _, run in ipairs(runs) do run.start = run.start + waited end
	if #runs > 0 then ticker:SetScript("OnUpdate", OnUpdate) end
	ns:Send("RUN_PAUSED", false)
end

function Engine:Stop(reason)
	pausedAt = nil
	if #runs == 0 then return end
	local stopped = runs
	runs = {}
	Engine.counting = false
	ticker:SetScript("OnUpdate", nil)
	ns.Display:ClearReminders()
	ns.TargetGlow.StopAll()
	for entry in pairs(ns.picked) do ns.picked[entry] = nil end
	if #runs == 0 then ns.Speech.Reset() end
	for _, run in ipairs(stopped) do
		ns:Send("RUN_STOPPED", run.timeline, reason)
	end
end

--- The rest of a running note is replaced (Backup.lua: the plan worked out again when a
--- healer dies). `noteLike` is the note with other entries; rows keep their ids, so what
--- has fired stays fired; everything that has not is taken off the screen and comes
--- again by the new plan.
function Engine:Replace(timeline, noteLike)
	for _, run in ipairs(runs) do
		if run.timeline == timeline then
			local list = {}
			for _, old in ipairs(run.entries) do
				if old.phaseWarn then
					table.insert(list, old)
				elseif run.state[old.id] ~= "fired" then
					ns.Display:RemoveReminder(old)
					ns.TargetGlow.Stop(old)
					ns.Speech.Forget(old)
					ns.picked[old] = nil
					run.state[old.id] = nil
					if run.said then run.said.name[old.id], run.said.early[old.id] = nil, nil end
				end
			end
			for _, entry in ipairs(ns.Notes.BuildView(noteLike)) do
				if run.state[entry.id] ~= "fired" then
					ns.GetEntryDisplay(entry)
					table.insert(list, entry)
					local shownUntil = (run.phaseStart[entry.phase or 1] or 0) + entry.time + (entry.showFor or 0)
					if shownUntil > run.lastTime then run.lastTime = shownUntil end
				end
			end
			run.entries = list
		end
	end
end

--- Start the next phase in every run (a boss mod's stage change, or /cr phase).
function Engine:NextPhase()
	if #runs == 0 then return false end
	stageCount = stageCount + 1
	local now = GetTime()
	for _, run in ipairs(runs) do
		local newPhase = math.min(stageCount, #run.phaseStart)
		-- A phase on a timer is entered by the clock (TickRun): the signal for it, a
		-- moment before or after, changes nothing.
		if newPhase > run.phase and not run.fixed[newPhase] then
			local shift = (now - run.start) - run.phaseStart[newPhase]
			for p = newPhase, #run.phaseStart do run.phaseStart[p] = run.phaseStart[p] + shift end
			run.phase = newPhase
			for _, entry in ipairs(run.entries) do
				local p = entry.phase or 1
				local state = run.state[entry.id]
				if p < newPhase and state ~= "fired" then
					-- The phase ended before this came up.
					run.state[entry.id] = "fired"
					ns.Display:RemoveReminder(entry)
					ns.TargetGlow.Stop(entry)
				elseif p >= newPhase and (state == "early" or state == "countdown") then
					-- Shown with the old timing: let the next tick add it again.
					run.state[entry.id] = nil
					if run.said then run.said.name[entry.id], run.said.early[entry.id] = nil, nil end
					ns.Display:RemoveReminder(entry)
					ns.TargetGlow.Stop(entry)
				end
			end
		end
	end
	sinceUpdate = UPDATE_INTERVAL
	return true
end

function Engine:GetPhase()
	return runs[1] and runs[1].phase or nil
end

function Engine:IsRunning()
	return #runs > 0
end

--- The first run (a note run if one is active), or nil.
function Engine:GetRun()
	return runs[1]
end

function Engine:GetRuns()
	return runs
end

function Engine:IsTimelineRunning(timeline)
	for _, run in ipairs(runs) do
		if run.timeline == timeline then return true end
	end
	return false
end

--- What is being tried with "Play": a timeline or note that otherwise starts by itself, run
--- by hand. nil when nothing is, or for a custom timeline (started for real). A test never
--- outlives what shows that it runs: the window, or the small box of Minimize.
function Engine:GetTest()
	local run = runs[1]
	if run and run.source == "custom" and run.timeline.kind ~= "custom" then return run.timeline end
end

function Engine:GetElapsed()
	if not runs[1] then return 0 end
	return (pausedAt or GetTime()) - runs[1].start
end

--------------------------------------------------------------------------------
-- Triggers
--

--- Something to run: entries at fixed times, or cooldowns to track.
function Engine.HasContent(timeline)
	return #timeline.entries > 0 or (timeline.autos ~= nil and #timeline.autos > 0)
end

local function FindEnabled(kind, predicate)
	for _, timeline in ipairs(ns.db.timelines) do
		if timeline.kind == kind and timeline.enabled and Engine.HasContent(timeline)
			and ns.SpecMatches(timeline) and (not predicate or predicate(timeline)) then
			return timeline
		end
	end
end

--- Start the own raid timeline and the raid note for a boss, if there are any.
function Engine:StartEncounter(encounterID, difficultyID)
	local function Matches(tl)
		return tl.encounterID == encounterID and tl.difficultyID == difficultyID
	end
	local own = FindEnabled("raid", Matches)
	local note = FindEnabled("note", Matches)
	if not own and not note then
		if self:GetTest() then self:Stop("boss fight") end
		return
	end
	self:Stop("restart")
	stageCount = 1
	if note then self:Add(note, "raid") end
	if own then self:Add(own, "raid") end
end

ns:OnInit(function()
	ns:On("PLAYER_REGEN_DISABLED", function()
		if #runs > 0 then return end
		local _, instanceType = IsInInstance()
		if instanceType == "party" or instanceType == "raid" then return end
		local timeline = FindEnabled("dummy")
		if timeline then
			Engine:Start(timeline, "dummy")
		end
	end)

	ns:On("PLAYER_REGEN_ENABLED", function()
		if runs[1] and runs[1].source == "dummy" then
			Engine:Stop("combat ended")
		end
	end)

	ns:On("ENCOUNTER_START", function(encounterID, _, difficultyID)
		Engine:StartEncounter(encounterID, difficultyID)
	end)

	-- Boss mod stage changes. Each new stage value starts the next phase, so bosses that
	-- go back and forth (1, 2, 1, 2) count every change. Both mods may report the same
	-- change; the shared lastStage makes the second one a no-op.
	local lastStage = 1
	local function OnStage(stage)
		if type(stage) ~= "number" or (issecretvalue and issecretvalue(stage)) then return end
		if stage == lastStage then return end
		lastStage = stage
		if runs[1] and runs[1].source == "raid" then Engine:NextPhase() end
	end
	if BigWigsLoader then
		BigWigsLoader.RegisterMessage(Engine, "BigWigs_SetStage", function(_, _, stage) OnStage(stage) end)
	end
	if DBM and DBM.RegisterCallback then
		DBM:RegisterCallback("DBM_SetStage", function(_, _, _, stage) OnStage(stage) end)
	end
	ns:On("ENCOUNTER_START", function() lastStage = 1 end)

	-- Phases need a boss mod to follow the real fight; say so once when there is none
	-- and the player has something with phases.
	ns:On("PLAYER_LOGIN", function()
		if Engine.HasStageSource() then return end
		for _, timeline in ipairs(ns.db.timelines) do
			if timeline.kind == "raid" or timeline.kind == "note" then
				ns.Print("BigWigs or DBM is not running. Boss phases will start at their planned times, which is less exact; with one of them the phases follow the real fight.")
				return
			end
		end
	end)

	ns:On("ENCOUNTER_END", function()
		lastStage = 1
		if runs[1] and runs[1].source == "raid" then
			Engine:Stop("encounter ended")
		end
	end)
end)
