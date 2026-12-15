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
-- * Do all addons agree? (The user, 2026-12-15: if they do not, the feature cannot be
--   used; the raid leader needs figures to decide on.) After every fight in which the
--   note ran with this on, each addon sends the group a fingerprint of the plan it ended
--   with ("B:<note key>:<fingerprint>:<rows changed>:<steps>"; "0" = nothing changed) and
--   keeps its own plan and everyone's fingerprints in `db.backupLog` (the last 40
--   fights; written to the saved variables file at logout or /reload). The fingerprint
--   is an addon message: no player sees it. The note's authors and Backup.WATCHER get a
--   line in their own chat frame (printed by their own addon, not sent) about how many
--   came to the same plan and who did not; `/cr backuplog` prints the fights kept.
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
-- Do all addons agree: a fingerprint of the plan, kept and sent after the fight
--

Backup.KEEP = 40 -- fights kept in db.backupLog
Backup.SUMMARY_WAIT = 15 -- seconds after the fight before the line is shown
-- Who gets the line in chat about how the addons compare: the note's authors, and the
-- addon's maker while it is being tried out (the user, 2026-12-15: the rest of the raid
-- need not know; a raid leader who is not an author is not told either).
Backup.WATCHER = "Badwolfpup"

--- What differs between the plan as it stands and the note, as sorted lines, and a
--- fingerprint of them ("0" when nothing differs).
function Backup.Fingerprint(note, entries)
	local lines, kept = {}, {}
	for _, e in ipairs(entries) do
		if e.backup then
			table.insert(lines, ("%s %d:%d %s"):format(e.kind == "text" and "warn" or "call", e.phase or 1, e.time, e.text or e.event or ""))
		elseif e.wasEvent then
			table.insert(lines, ("big %d:%d"):format(e.phase or 1, e.time))
		elseif e.kind == "cd" and (e.new or e.movedFrom) then
			table.insert(lines, ("%s %s %d %d:%d"):format(e.new and "new" or "moved", Short(e.who or "?"), e.spellID, e.phase or 1, e.time))
		end
		if e.id then kept[e.id] = true end
	end
	for _, e in ipairs(note.entries) do
		if not kept[e.id] then
			table.insert(lines, ("gone %s %d %d:%d"):format(Short(e.who or "?"), e.spellID or 0, e.phase or 1, e.time))
		end
	end
	if #lines == 0 then return "0", lines end
	table.sort(lines)
	local hash = 5381
	for i = 1, #lines do
		local line = lines[i]
		for c = 1, #line do hash = (hash * 33 + line:byte(c)) % 4294967296 end
		hash = (hash * 33 + 10) % 4294967296
	end
	return ("%08x"):format(hash), lines
end

local function Log()
	ns.db.backupLog = ns.db.backupLog or {}
	return ns.db.backupLog
end

--- The record of the fight that just ended for this note (made when it is first needed:
--- by this addon's own end of the fight, or by another player's report).
local function Fight(key, name)
	local log = Log()
	local last = log[#log]
	if last and last.key == key and time() - last.time < 300 then return last end
	local fight = { key = key, note = name, time = time(), at = date("%Y-%m-%d %H:%M"), reports = {} }
	table.insert(log, fight)
	while #log > Backup.KEEP do table.remove(log, 1) end
	return fight
end

--- How the addons' plans of a fight compare: { total, same (the largest group), groups =
--- { { fingerprint, names } }, changed (did any plan change at all) }.
function Backup.Compare(fight)
	local by, groups, total, changed = {}, {}, 0, false
	for name, report in pairs(fight.reports) do
		total = total + 1
		if report.fingerprint ~= "0" then changed = true end
		if not by[report.fingerprint] then
			by[report.fingerprint] = { fingerprint = report.fingerprint, names = {} }
			table.insert(groups, by[report.fingerprint])
		end
		table.insert(by[report.fingerprint].names, name)
	end
	for _, group in ipairs(groups) do table.sort(group.names) end
	table.sort(groups, function(a, b)
		if #a.names ~= #b.names then return #a.names > #b.names end
		return a.fingerprint < b.fingerprint
	end)
	return { total = total, same = groups[1] and #groups[1].names or 0, groups = groups, changed = changed }
end

--- One line about a fight, or nil when no plan changed in it.
function Backup.SummaryText(fight)
	local result = Backup.Compare(fight)
	if not result.changed then return nil end
	local text = ("%s, \"%s\": %d of %d addons came to the same plan."):format(fight.at, fight.note or "?", result.same, result.total)
	for i = 2, #result.groups do
		local group = result.groups[i]
		text = text .. (" %s: %s."):format(group.fingerprint == "0" and "No change at all" or "Another plan", table.concat(group.names, ", "))
	end
	return text
end

function Backup.OnReport(rest, sender)
	local key, fingerprint, rows, steps = rest:match("^([^:]*):(%x+):(%d+):(.*)$")
	if not key then return end
	local note
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == "note" and tl.key == key then note = tl end
	end
	if not note then return end
	Fight(key, note.name).reports[Short(sender)] = { fingerprint = fingerprint, rows = tonumber(rows), steps = steps }
end

--- The fight is over: this addon's plan is kept and its fingerprint sent, and a little
--- later the raid leader and the note's authors are told how the addons compare.
local function Report(state)
	local note = state.note
	local fingerprint, lines = Backup.Fingerprint(note, state.entries)
	local steps = table.concat(state.steps, ",")
	local fight = Fight(note.key or "", note.name)
	fight.mine = { fingerprint = fingerprint, steps = steps, lines = lines }
	fight.reports[Short(ns.PlayerName())] = { fingerprint = fingerprint, rows = #lines, steps = steps }
	ns.Comms.Tell(("B:%s:%s:%d:%s"):format(note.key or "", fingerprint, #lines, steps:sub(1, 150)))
	if Short(ns.PlayerName()) == Backup.WATCHER or ns.Notes.IsAuthor(note) then
		C_Timer.After(Backup.SUMMARY_WAIT, function()
			local text = Backup.SummaryText(fight)
			if text then ns.Print("|cffff6060Healer backup:|r " .. text .. " /cr backuplog shows the fights kept.") end
		end)
	end
end

--- /cr backuplog: the fights kept, newest last.
function Backup.PrintLog()
	local any = false
	for _, fight in ipairs(Log()) do
		local text = Backup.SummaryText(fight)
		if text then
			any = true
			ns.Print(text)
		end
	end
	if not any then
		ns.Print("Healer backup: no fight yet in which a plan was worked out again (" .. #Log() .. " fights kept).")
	else
		ns.Print("Every addon's own plan is in the saved variables file (CritReminder.lua, \"backupLog\"), written at logout or /reload.")
	end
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
					table.insert(running.steps, ("%d-%s"):format(math.floor(now or 0), short))
					running.out[short] = true
					Backup.Lose(note, running.entries, short, now, running.out)
					changed = true
				end
			elseif not dead[short] and running.out[short] then
				table.insert(running.steps, ("%d+%s"):format(math.floor(now or 0), short))
				running.out[short] = nil
				Backup.Regain(note, running.entries, short, now)
				changed = true
			end
		end
	end
	if changed then Show() end
end

function Backup.Start(note)
	running = { note = note, entries = CopyAll(note.entries), out = {}, told = {}, steps = {} }
	local since = POLL -- (the first look at once: dead at the pull)
	frame:SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < POLL then return end
		since = 0
		Backup.Poll()
	end)
end

function Backup.Stop()
	local state = running
	running = nil
	if state then Report(state) end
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
