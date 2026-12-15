-- Healer backup (docs/plan-healer-change.html, part B; the user's rules, 2026-12-15): when
-- a healer dies in the fight and will not be back in time, the rest of the plan is worked
-- out again so that the damage events stay covered. Every player's addon does it alone
-- (nothing can be sent in a boss fight), from the note, who is dead and the fight's clock.
--
-- * Per note, on or off, with a number of seconds (`note.backup = { lead }`, sent with the
--   note as "backup=<lead>"; none = off). Note button "Healer backup...".
-- * Healers only (the note's players with the role), and only a healing cooldown of theirs
--   that is on a damage event matters: the next such use is what is looked at.
-- * While a battle res is left nothing happens: the healer is taken to be resurrected.
--   Unless that next use is closer than `lead` seconds: then the plan is worked out again.
--   With no battle res left, and none coming in time, it is worked out again at once.
-- * Worked out again: the dead healer's coming healing cooldowns are taken out, and every
--   coming event that is short is filled as in the swap with re-arranging (Cover.Fill),
--   with at least MIN_NOTICE seconds of notice. An event that stays short gets a warning
--   for everyone WARN seconds before it, and a call: a Defensive that is there becomes a
--   Big defensive, and where there is none a Defensive is added.
-- * A healer who is resurrected after that fills what is still short ahead with what they
--   have; the changed plan stays.
-- * Dead at the pull counts as dead. Nothing of it is saved: after the fight the note is
--   as it was.
-- Known limit: two players' clocks can differ by a moment, and on a boss whose phases
-- follow its health a player without a boss mod is seconds off, so two addons can
-- disagree about a row close to the death or to a change of phase.
local _, ns = ...

local Backup = {}
ns.Backup = Backup

Backup.DEFAULT_LEAD = 5
Backup.MIN_NOTICE = 8 -- seconds of notice a moved cooldown gets at least
Backup.WARN = 10 -- seconds before an event that stays short that everyone is told
local REBIRTH = 20484
local POLL = 0.5
local COLOR = { 1, 0.3, 0.3 }

local frame = CreateFrame("Frame")
local running -- { note, entries (the plan as it stands), out = { [short] = true }, told = {} }
local line = { id = "backupplan", kind = "text", time = 0, noNumber = true, showFor = 8, color = COLOR, hold = true }
Backup.pretend = {} -- /cr healerdead <name>: taken as dead, to try it without a death

local function Short(name) return ns.Notes.ShortName(name) end
local function Secret(value) return issecretvalue ~= nil and issecretvalue(value) end

function Backup.IsOn(note)
	return note ~= nil and note.backup ~= nil
end

function Backup.Lead(note)
	return note and note.backup and note.backup.lead or Backup.DEFAULT_LEAD
end

function Backup.Set(note, on, lead)
	note.backup = on and { lead = math.max(0, math.min(30, lead or Backup.Lead(note))) } or nil
end

--------------------------------------------------------------------------------
-- The rules (no game state)
--

local function At(note, entry)
	return ns.PhaseStart(note, entry.phase or 1) + entry.time
end

local function CopyAll(list)
	local copies = {}
	for _, e in ipairs(list) do
		local copy = {}
		for k, v in pairs(e) do copy[k] = v end
		table.insert(copies, copy)
	end
	return copies
end

--- When the healer next uses a healing cooldown on a damage event, in seconds into the
--- plan, after `now`; nil when they have none.
function Backup.NextUse(note, entries, name, now)
	local events, soonest = ns.Cover.Events(note), nil
	for _, e in ipairs(entries) do
		if e.kind == "cd" and Short(e.who or "") == Short(name) and At(note, e) > now then
			for _, event in ipairs(events) do
				if ns.Cover.Covers(e, event) and (not soonest or At(note, e) < soonest) then soonest = At(note, e) end
			end
		end
	end
	return soonest
end

--- Is it time to work the plan out again for this dead healer? `charges`: battle
--- resurrections left (nil = the game does not say: taken as one left); `nextCharge`:
--- seconds until one more comes (nil = not known).
function Backup.Due(note, entries, name, now, charges, nextCharge)
	local use = Backup.NextUse(note, entries, name, now)
	if not use then return false end
	local wait = 0
	if charges ~= nil and charges < 1 then wait = nextCharge or math.huge end
	return now + wait >= use - Backup.Lead(note)
end

--- The warnings and calls for the coming events that are short: taken away and made
--- again every time the plan changes.
local function Calls(note, entries, now)
	for _, e in ipairs(entries) do
		if not e.id then e.id = ns.NewId() end -- (a row the fill added)
	end
	for i = #entries, 1, -1 do
		local e = entries[i]
		if e.backup then
			table.remove(entries, i)
		elseif e.wasEvent then
			e.event, e.wasEvent = e.wasEvent, nil
		end
	end
	local short, done = {}, {}
	for _, s in ipairs(ns.Cover.Short(note, entries)) do
		local event = s.event
		local key = event.phase .. ":" .. event.time
		if ns.PhaseStart(note, event.phase) + event.time > now then
			table.insert(short, s)
			if not done[key] then
				done[key] = true
				table.insert(entries, { id = ns.NewId(), backup = true, kind = "text", who = "all", color = COLOR, phase = event.phase,
					time = math.max(0, event.time - Backup.WARN),
					text = ("Only %d healing %s available"):format(s.has, s.has == 1 and "CD" or "CDs") })
				local call
				for _, e in ipairs(entries) do
					if e.kind == "event" and (e.event == "defensive" or e.event == "big") and (e.who or "all") == "all" and not e.also
						and (e.phase or 1) == event.phase and e.time >= event.time - 5 and e.time <= event.stop then
						if not call or e.event == "big" then call = e end
					end
				end
				if not call then
					table.insert(entries, { id = ns.NewId(), backup = true, kind = "event", event = "defensive", who = "all", phase = event.phase,
						time = math.max(0, event.time - ns.Notes.CALL_LEAD) })
				elseif call.event == "defensive" then
					call.event, call.wasEvent = "big", "defensive"
				end
			end
		end
	end
	return short
end

local function Find(note)
	return function(name) return (ns.Notes.FindPlayer(note, name)) end
end

--- A healer is gone at `now`: their coming healing cooldowns are taken out of `entries`
--- (in place) and the coming events are filled. `out`: the healers who are gone, by
--- short name. Returns the events that stay short.
function Backup.Lose(note, entries, name, now, out)
	for i = #entries, 1, -1 do
		local e = entries[i]
		if e.kind == "cd" and Short(e.who or "") == Short(name) and ns.Cover.IsHealing(e.spellID) and At(note, e) > now then
			table.remove(entries, i)
		end
	end
	ns.Cover.Fill(note, entries, { after = now + Backup.MIN_NOTICE, out = out, find = Find(note) })
	return Calls(note, entries, now)
end

--- A healer who was gone is alive again: they fill what is short ahead with what they have.
function Backup.Regain(note, entries, name, now)
	local player = ns.Notes.FindPlayer(note, name)
	if player then
		ns.Cover.Fill(note, entries, { after = now + Backup.MIN_NOTICE, kit = player, move = false, find = Find(note) })
	end
	return Calls(note, entries, now)
end

--------------------------------------------------------------------------------
-- In the fight
--

local function Charges()
	local ok, info = pcall(C_Spell.GetSpellCharges, REBIRTH)
	if not ok or type(info) ~= "table" or Secret(info) then return nil, nil end
	local okField, current, start, duration = pcall(function() return info.currentCharges, info.cooldownStartTime, info.cooldownDuration end)
	if not okField or type(current) ~= "number" or Secret(current) then return nil, nil end
	local next
	if type(start) == "number" and type(duration) == "number" and not Secret(start) and not Secret(duration) and duration > 0 then
		next = math.max(0, start + duration - GetTime())
	end
	return current, next
end

--- Seconds until one more battle resurrection: the game's own number where it says, else
--- by the rule (one per 90 minutes / the number of players in the raid).
local function NextCharge(run, known)
	if known then return known end
	local interval = 5400 / math.max(1, GetNumGroupMembers())
	local fight = GetTime() - run.start
	return interval - fight % interval
end

--- The run of the note, and where the fight is on the plan's clock (the plan's start of
--- the phase the fight is in, plus the time spent in it).
local function Clock(note)
	for _, run in ipairs(ns.Engine:GetRuns()) do
		if run.timeline == note then
			local fight = GetTime() - run.start
			return run, ns.PhaseStart(note, run.phase) + math.max(0, fight - (run.phaseStart[run.phase] or 0))
		end
	end
	return nil, nil
end

local function DeadNow()
	local dead = {}
	local units = { "player" }
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	elseif IsInGroup() then
		for i = 1, GetNumGroupMembers() - 1 do units[#units + 1] = "party" .. i end
	end
	for _, unit in ipairs(units) do
		local okName, name = pcall(UnitName, unit)
		if okName and type(name) == "string" and not Secret(name) and UnitExists(unit) then
			local ok, isDead = pcall(UnitIsDeadOrGhost, unit)
			if ok and isDead ~= nil and not Secret(isDead) then dead[Short(name)] = isDead and true or false end
		end
	end
	-- (/cr healerdead: the name as it was typed, whatever its case)
	for name in pairs(Backup.pretend) do
		for _, player in ipairs(running and running.note.players or {}) do
			if Short(player.name):lower() == name:lower() then dead[Short(player.name)] = true end
		end
	end
	return dead
end

--- Puts the plan as it stands into the running fight and tells this player of their rows
--- that changed.
local function Show()
	local note = running.note
	ns.Engine:Replace(note, setmetatable({ entries = running.entries }, { __index = note }))
	local me = Short(ns.PlayerName())
	for _, e in ipairs(running.entries) do
		if e.kind == "cd" and Short(e.who or "") == me and (e.new or e.movedFrom) and running.told[e] ~= e.time then
			running.told[e] = e.time
			line.text = ("Plan changed: %s at %s"):format(C_Spell.GetSpellName(e.spellID) or "cooldown",
				ns.FormatTime(e.time + ns.PhaseOffset(note, e.phase or 1)))
			ns.Display:RemoveReminder(line)
			ns.Display:AddReminder(line, GetTime(), "countdown")
			ns.Display:FireReminder(line)
			ns.PlaySoundKey(ns.db.sound.atHold)
		end
	end
end

function Backup.Poll()
	if not running then return end
	local note = running.note
	local run, now = Clock(note)
	if not run then return end
	local dead = DeadNow()
	local changed = false
	for _, player in ipairs(note.players or {}) do
		local short = Short(player.name)
		if player.role == "HEALER" and dead[short] ~= nil then
			if dead[short] and not running.out[short] then
				local charges, known = Charges()
				if Backup.Due(note, running.entries, short, now, charges, NextCharge(run, known)) then
					running.out[short] = true
					Backup.Lose(note, running.entries, short, now, running.out)
					changed = true
				end
			elseif not dead[short] and running.out[short] then
				running.out[short] = nil
				Backup.Regain(note, running.entries, short, now)
				changed = true
			end
		end
	end
	if changed then Show() end
end

function Backup.Start(note)
	running = { note = note, entries = CopyAll(note.entries), out = {}, told = {} }
	local since = POLL -- (the first look at once: dead at the pull)
	frame:SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < POLL then return end
		since = 0
		Backup.Poll()
	end)
end

function Backup.Stop()
	running = nil
	frame:SetScript("OnUpdate", nil)
	ns.Display:RemoveReminder(line)
end

--- The plan as it stands in the running fight (for the tests), or nil.
function Backup.Running()
	return running
end

ns:OnInit(function()
	ns:Listen("RUN_STARTED", function(timeline)
		if timeline and timeline.kind == "note" and Backup.IsOn(timeline) and #ns.Cover.Events(timeline) > 0 then Backup.Start(timeline) end
	end)
	ns:Listen("RUN_STOPPED", function(timeline)
		if running and timeline == running.note then Backup.Stop() end
	end)
end)

--------------------------------------------------------------------------------
-- The window: on or off for the note, and the seconds.
--

local win, shown

function Backup:Refresh()
	if not win or not win:IsShown() or not shown then return end
	local author = ns.Notes.IsAuthor(shown)
	win.title:SetText("Healer backup - " .. shown.name)
	win.on:Refresh()
	win.on:SetEnabled(author)
	win.lead:SetShown(Backup.IsOn(shown))
	win.leadLabel:SetShown(Backup.IsOn(shown))
	win.lead.Refresh()
	win.none:SetShown(#ns.Cover.Events(shown) == 0)
end

function Backup:Open(note)
	local W = ns.W
	shown = note
	if not win then
		win = W.Window("CritReminderBackup", "Healer backup", 460, 330)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		win.info = W.Label(win, "When a healer dies in the fight and will not be back in time, every player's addon works the rest of the plan out again, so that each damage event keeps as many healing cooldowns as it had: cooldowns of the other healers that are on no damage event are moved there. An event that still ends up short gets a warning for everyone and a Defensive (a Defensive that is there becomes a Big defensive).\n\nWhile a battle res is left nothing is changed: the healer is taken to be resurrected.", "GameFontDisableSmall")
		win.info:SetPoint("TOPLEFT", 16, -36)
		win.info:SetWidth(428)
		win.on = W.Checkbox(win, "Work the plan out again when a healer dies", function()
			return Backup.IsOn(shown)
		end, function(value)
			Backup.Set(shown, value)
			ns:Send("TIMELINES_CHANGED")
			Backup:Refresh()
		end)
		win.on:SetPoint("TOPLEFT", 16, -170)
		win.leadLabel = W.Label(win, "Also with a battle res left, when the dead healer's next cooldown on a damage event is closer than:", "GameFontDisableSmall")
		win.leadLabel:SetPoint("TOPLEFT", 16, -200)
		win.leadLabel:SetWidth(428)
		win.lead = W.Stepper(win, "Seconds", 0, 30, 1, function()
			return Backup.Lead(shown)
		end, function(value)
			if not ns.Notes.IsAuthor(shown) then return end
			Backup.Set(shown, true, value)
			ns:Send("TIMELINES_CHANGED")
		end, function(value) return value .. " s" end)
		win.lead:SetPoint("TOPLEFT", 16, -232)
		ns.Editor.Tip(win.on, "Healer backup", "Sent with the note: every player needs the same setting, since each addon works the plan out alone. Only healers count, and only their healing cooldowns on a damage event.")
		win.none = W.Label(win, "This boss has no damage events in the addon's data yet, so nothing will happen here.", "GameFontDisableSmall")
		win.none:SetPoint("TOPLEFT", 16, -266)
		win.none:SetWidth(428)
		win.none:SetTextColor(W.C.dangerText[1], W.C.dangerText[2], W.C.dangerText[3])
		W.Footer(win)
		local close = W.Button(win, "Close", 90, 24, function() win:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
	end
	win:Show()
	Backup:Refresh()
end

ns:OnInit(function()
	ns:Listen("TIMELINES_CHANGED", function()
		if win and win:IsShown() and shown and not ns.GetTimelineById(shown.id) then win:Hide() end
	end)
end)
