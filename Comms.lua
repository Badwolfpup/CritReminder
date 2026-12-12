-- Comms: raid notes over addon messages, and the ready-check talent check.
--
-- Sending a note: the note's export text is split into parts of at most 255 bytes and
-- sent in one go on the group channel. Addon messages are blocked during encounters,
-- so anything queued then goes out once the block lifts.
--
-- Receiving: every client saves the note automatically (no accept), but only from the
-- raid leader or an assist in the current group. An update replaces the note with the
-- same key, keeping the entry ids so personal spell choices survive.
--
-- Ready check: each client looks at the active notes' cooldowns assigned to it and
-- checks that it has the spell and the talents the plan assumes. Problems are printed
-- locally and sent to the group; the raid leader and the note's author print them.
--
-- Missing players: on a ready check, and before a note is sent, the raid leader and the
-- note's author are told about players the note assigns who are not in the group. If
-- someone of the same class is there who could take the place, a question offers to
-- swap them in; the changed note is then sent again.
--
-- Messages:  N:<msgId>:<part>:<parts>:<text>      note part
--            R:<author>:<spellID>:<talentID>:<cd>  ready-check problem (talentID 0 = the spell itself)
local _, ns = ...

local Comms = {}
ns.Comms = Comms

local PREFIX = "CritReminder"
local PART_SIZE = 220
local BURST = 8        -- messages sent at once before pacing
local PACE = 1.1       -- seconds between messages after the burst
local BUFFER_TIMEOUT = 120 -- seconds before a half-received note is dropped
local NEWLINE = "\030" -- newlines travel as ASCII record separators

local outbox = {}      -- { channel, text, onSent }
local tokens = BURST
local sinceToken = 0
local waitingNoted = false
local buffers = {}     -- [sender .. msgId] = { parts = {}, got, count }
local pump = CreateFrame("Frame")

--------------------------------------------------------------------------------
-- Group helpers
--

local function GroupChannel()
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
		return "INSTANCE_CHAT"
	end
	if IsInRaid() then return "RAID" end
	if IsInGroup() then return "PARTY" end
	return nil
end

--- Sender as a unit name: realm only for other realms.
local function ShortSender(sender)
	return Ambiguate(sender, "none")
end

--- Sender for printing: no realm.
local function DisplayName(sender)
	return ns.Notes.ShortName(sender)
end

local function IsLeaderOrAssist(unitOrName)
	return UnitIsGroupLeader(unitOrName) or UnitIsGroupAssistant(unitOrName)
end

local function IsMe(sender)
	return ns.Notes.ShortName(ShortSender(sender)) == ns.PlayerName()
end

local function Blocked()
	if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then return true end
	return IsEncounterInProgress()
end

--------------------------------------------------------------------------------
-- Outgoing queue
--

local function Pump(_, elapsed)
	if tokens < BURST then
		sinceToken = sinceToken + elapsed
		if sinceToken >= PACE then
			sinceToken = 0
			tokens = tokens + 1
		end
	end
	if #outbox == 0 then
		if tokens >= BURST then pump:SetScript("OnUpdate", nil) end
		return
	end
	if Blocked() then
		if not waitingNoted then
			waitingNoted = true
			ns.Print("Addon messages are blocked during the encounter. The note will be sent afterwards.")
		end
		return
	end
	waitingNoted = false
	local R = Enum.SendAddonMessageResult
	while tokens > 0 and #outbox > 0 do
		local msg = outbox[1]
		local result = C_ChatInfo.SendAddonMessage(PREFIX, msg.text, msg.channel)
		if result == R.AddonMessageThrottle or result == R.ChannelThrottle or result == R.AddOnMessageLockdown then
			tokens = 0 -- throttled or blocked: keep the message and try again later
			return
		end
		table.remove(outbox, 1)
		tokens = tokens - 1
		if result ~= nil and result ~= R.Success then
			ns.Print("Could not send to the group (error " .. tostring(result) .. ").")
		elseif msg.onSent then
			msg.onSent()
		end
	end
end

local function Queue(channel, text, onSent)
	table.insert(outbox, { channel = channel, text = text, onSent = onSent })
	pump:SetScript("OnUpdate", Pump)
	Pump(nil, 0)
end

--------------------------------------------------------------------------------
-- Sending a note
--

local ReviewMissing

--- Send a note to the group. Unless skipReview, players missing from the group are
--- reported first, with an offer to swap in a replacement; the send follows the answer.
function Comms:SendNote(note, skipReview)
	if not note or note.kind ~= "note" then return end
	local channel = GroupChannel()
	if not channel then
		ns.Print("You are not in a group, so there is nobody to send the note to.")
		return false
	end
	if #note.entries == 0 then
		ns.Print("The note is empty.")
		return false
	end
	if not ns.Notes.IsAuthor(note) then
		ns.Print("Only the authors of \"" .. note.name .. "\" can send it: " .. ns.Notes.AuthorNames(note) .. ".")
		return false
	end
	if not IsLeaderOrAssist("player") then
		ns.Print("Note: others only save notes from the raid leader or an assist.")
	end
	note.author = note.author or ns.PlayerName()
	if not skipReview then
		ReviewMissing({ note }, function() Comms:SendNote(note, true) end)
		return true
	end
	local text = ns.ImportExport.Export(note):gsub("\n", NEWLINE)
	-- Cut into parts without splitting a multi-byte character.
	local parts, pos = {}, 1
	while pos <= #text do
		local last = math.min(pos + PART_SIZE - 1, #text)
		while last < #text and last > pos do
			local nextByte = text:byte(last + 1)
			if nextByte < 0x80 or nextByte >= 0xC0 then break end -- next byte starts a character
			last = last - 1
		end
		table.insert(parts, text:sub(pos, last))
		pos = last + 1
	end
	local count = #parts
	local msgId = tostring(math.random(100000, 999999))
	for i = 1, count do
		local part = parts[i]
		local onSent = (i == count) and function()
			ns.Print(string.format("Sent \"%s\" to the group.", note.name))
		end or nil
		Queue(channel, string.format("N:%s:%d:%d:%s", msgId, i, count, part), onSent)
	end
	ns.Print(string.format("Sending \"%s\" (%d %s)...", note.name, count, count == 1 and "message" or "messages"))
	return true
end

--------------------------------------------------------------------------------
-- Receiving a note
--

local function ReceiveNote(text, sender)
	if IsMe(sender) then return end -- our own echo
	local timeline, err = ns.ImportExport.Import((text:gsub(NEWLINE, "\n")))
	if not timeline then
		if IsLeaderOrAssist(ShortSender(sender)) then
			ns.Print("Could not read a raid note from " .. DisplayName(sender) .. ": " .. tostring(err))
		end
		return
	end
	if timeline.kind ~= "note" then return end
	-- A note we already have is updated only by one of its authors; a note that is new
	-- to us is taken from the raid leader or an assist.
	local have
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == "note" and tl.key == timeline.key then have = tl end
	end
	if have and have.author then
		if not ns.Notes.IsAuthor(have, ShortSender(sender)) then
			ns.Print(string.format("%s sent a raid note \"%s\", but is not one of its authors (%s). Yours is unchanged.",
				DisplayName(sender), have.name, ns.Notes.AuthorNames(have)))
			return
		end
		timeline.author = have.author -- the owner cannot be changed by a send
		timeline.authors = timeline.authors or have.authors -- (an older version sends no list)
	elseif not IsLeaderOrAssist(ShortSender(sender)) then
		return
	end
	local saved, updated = ns.ImportExport.Commit(timeline, true)
	ns.Print(string.format("%s raid note \"%s\" from %s. Your spells for its calls follow Preferences, CD priority in /cr.",
		updated and "Updated" or "Received", saved.name, DisplayName(sender)))
	-- Tell the leader right away if this player cannot do what the note plans (e.g.
	-- after being swapped in), without waiting for the next ready check.
	Comms.ReportProblems({ saved })
end

local function OnNotePart(rest, sender)
	local msgId, part, count, payload = rest:match("^(%d+):(%d+):(%d+):(.*)$")
	part, count = tonumber(part), tonumber(count)
	if not msgId or not part or not count or part < 1 or part > count then return end
	local now = GetTime()
	for k, b in pairs(buffers) do
		if now - b.started > BUFFER_TIMEOUT then buffers[k] = nil end
	end
	local key = sender .. msgId
	local buffer = buffers[key]
	if not buffer then
		buffer = { parts = {}, got = 0, count = count, started = now }
		buffers[key] = buffer
	end
	if count ~= buffer.count then return end
	if not buffer.parts[part] then
		buffer.parts[part] = payload
		buffer.got = buffer.got + 1
	end
	if buffer.got == buffer.count then
		buffers[key] = nil
		ReceiveNote(table.concat(buffer.parts), sender)
	end
end

--------------------------------------------------------------------------------
-- Ready check
--

local function SpellName(spellID)
	return C_Spell.GetSpellName(spellID) or ("spell " .. spellID)
end

--- who = nil means "You".
local function ProblemText(who, spellID, talentID, cd)
	local subject = who and (who .. " doesn't") or "You don't"
	if talentID == 0 then
		return string.format("%s have %s.", subject, SpellName(spellID))
	end
	return string.format("%s have %s talented (%s planned with a %s cooldown).",
		subject, SpellName(talentID), SpellName(spellID), ns.FormatTime(cd))
end

--- Notes to check now: active notes, for the current difficulty when inside a raid.
local function NotesToCheck()
	local _, instanceType, difficultyID = GetInstanceInfo()
	local list = {}
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == "note" and tl.enabled
			and (instanceType ~= "raid" or tl.difficultyID == difficultyID) then
			table.insert(list, tl)
		end
	end
	return list
end

--- Problems for this player: { spellID, talentID (0 = spell), cd, author }.
--- `notes` defaults to the active notes.
function Comms.CheckMyCooldowns(notes)
	local me = ns.PlayerName()
	local problems, seen = {}, {}
	local function Add(spellID, talentID, cd, author)
		local key = spellID .. ":" .. talentID
		if seen[key] then return end
		seen[key] = true
		table.insert(problems, { spellID = spellID, talentID = talentID, cd = cd, author = author })
	end
	for _, note in ipairs(notes or NotesToCheck()) do
		for _, e in ipairs(note.entries) do
			if e.kind == "cd" and ns.Notes.ShortName(e.who) == me then
				local cd = ns.ImportExport.AssumedCooldown(note, e)
				if not IsPlayerSpell(e.spellID) then
					Add(e.spellID, 0, cd, note.author)
				else
					for _, talentID in ipairs(ns.ImportExport.AssumedTalents(note, e)) do
						if not IsPlayerSpell(talentID) then Add(e.spellID, talentID, cd, note.author) end
					end
				end
			end
		end
	end
	return problems
end

--------------------------------------------------------------------------------
-- Players the note assigns who are not in the group
--

--- { { name, items = { { entry, asTarget } } } } in order of first appearance: players the
--- note assigns entries to, or aims an external at. Empty when solo.
function Comms.MissingPlayers(note)
	local members = ns.Roster.GroupMembers()
	if #members == 0 then return {} end
	local present = {}
	for _, m in ipairs(members) do present[ns.Notes.ShortName(m.name)] = true end
	local list, byName = {}, {}
	local function Add(name, entry, asTarget)
		local short = ns.Notes.ShortName(name)
		if not short or present[short] then return end
		if not byName[short] then
			byName[short] = { name = name, items = {} }
			table.insert(list, byName[short])
		end
		table.insert(byName[short].items, { entry = entry, asTarget = asTarget })
	end
	for _, e in ipairs(note.entries) do
		if ns.Notes.IsPlayerTarget(e.who) then Add(e.who, e, false) end
		if e.kind == "cd" and e.target then Add(e.target, e, true) end
	end
	return list
end

--- "Darkness at 3:00, target of Pain Suppression at P2 0:30 +2 more"
local function MissingDetail(note, missing)
	local parts = {}
	for i, item in ipairs(missing.items) do
		if i > 3 then
			parts[#parts] = parts[#parts] .. " +" .. (#missing.items - 3) .. " more"
			break
		end
		local e = item.entry
		local what = "text"
		if e.kind == "cd" then
			what = SpellName(e.spellID)
		elseif e.kind == "event" then
			local event = ns.Notes.GetEvent(e.event)
			what = event and event.label or "call"
		end
		if item.asTarget then what = "target of " .. what end
		table.insert(parts, what .. " at " .. ns.FormatPhaseTime(note, e.phase, e.time))
	end
	return table.concat(parts, ", ")
end

--- Group members who could take over a missing player's entries.
function Comms.SwapCandidates(note, missing)
	local record = ns.Notes.FindPlayer(note, missing.name)
	if not record then return {} end -- class unknown: nothing to match on
	return ns.Notes.SwapCandidates(note, record, ns.Roster.GroupPlayers())
end

local reviewing = false

--- Report missing players of `notes`. Where a replacement is in the group, ask whether
--- to swap (one question at a time). onDone(changed) runs after the last answer with
--- the notes that were changed.
--- Is the player who changed role and took another's place in `note` (note.before) back
--- in the old role in the group, or gone from it? Then the note can go back.
function Comms.BeforeDue(note)
	local before = note.before
	if not before or not IsInGroup() then return false end
	for _, m in ipairs(ns.Roster.GroupMembers()) do
		if ns.Notes.ShortName(m.name) == before.player then
			return m.role == before.was
		end
	end
	return true
end

ReviewMissing = function(notes, onDone)
	local questions, changed, isChanged = {}, {}, {}
	local offer = not reviewing -- one round of questions at a time
	local index = 0
	local Next
	-- First: notes to take back to how they were before a role swap. Then who is missing.
	local restore = {}
	for _, note in ipairs(notes) do
		if offer and Comms.BeforeDue(note) then table.insert(restore, note) end
	end
	local function Missing()
		for _, note in ipairs(notes) do
			for _, missing in ipairs(Comms.MissingPlayers(note)) do
				table.insert(questions, { note = note, missing = missing })
			end
		end
		Next()
	end
	local function NextRestore()
		local note = table.remove(restore, 1)
		if not note then return Missing() end
		local before = note.before
		ns.Roster.AskRestore(note, function(yes)
			if yes and ns.Notes.Restore(note) then
				ns.Print(string.format("\"%s\" is as it was before %s took %s's place.", note.name, before.player, before.missing))
				isChanged[note] = true
				table.insert(changed, note)
				ns:Send("TIMELINES_CHANGED")
			end
			NextRestore()
		end)
	end
	Next = function()
		index = index + 1
		local q = questions[index]
		if not q then
			if offer then reviewing = false end
			if onDone then onDone(changed) end
			return
		end
		local detail = MissingDetail(q.note, q.missing)
		-- Candidates are worked out now: an earlier answer may have used one up.
		local candidates = offer and Comms.SwapCandidates(q.note, q.missing) or {}
		if #candidates == 0 then
			ns.Print(string.format("|cffff6060Raid note:|r %s is not in the group (%s).",
				DisplayName(q.missing.name), detail))
			return Next()
		end
		ns.Roster.AskSwap(q.note, q.missing.name, detail, candidates, function(player)
			if player then
				ns.Notes.SwapPlayer(q.note, q.missing.name, player)
				ns.Print(string.format("%s takes %s's place in \"%s\".", DisplayName(player.name),
					DisplayName(q.missing.name), q.note.name))
				local cannot = 0
				for _, item in ipairs(ns.Notes.Impossible(q.note)) do
					if ns.Notes.ShortName(item.entry.who) == ns.Notes.ShortName(player.name) then cannot = cannot + 1 end
				end
				if cannot > 0 then
					ns.Print(string.format("|cffff6060Raid note:|r %d of %s's earlier entries cannot be cast in the new role. See \"Errors\" in the note.",
						cannot, DisplayName(player.name)))
				end
				if not isChanged[q.note] then
					isChanged[q.note] = true
					table.insert(changed, q.note)
				end
				ns:Send("TIMELINES_CHANGED")
			else
				ns.Print(string.format("|cffff6060Raid note:|r %s is not in the group (%s).",
					DisplayName(q.missing.name), detail))
			end
			Next()
		end)
	end
	if offer then reviewing = true end
	NextRestore()
end

--- A note with a "Use CDs" for this player counts on their automatic tracking, which saves
--- the tracked spells for it. Why that will not happen, per such note:
--- { note, reason }: "off" = tracking is switched off for the note's raid difficulty,
--- "none" = the player tracks no spell at all (one is enough: tracked spells are offensive).
function Comms.CheckMyTracking(notes)
	local me, role = ns.PlayerName(), ns.Notes.MyRole()
	local problems = {}
	for _, note in ipairs(notes or NotesToCheck()) do
		local called = false
		for _, e in ipairs(note.entries) do
			if e.kind == "event" and e.event == "offensive" and ns.Notes.AppliesTo(e, me, role) then called = true end
		end
		if called then
			if not ns.Tracker.IsOn(ns.Tracker.RaidContext(note.difficultyID)) then
				table.insert(problems, { note = note, reason = "off" })
			elseif #ns.Tracker.List() == 0 then
				table.insert(problems, { note = note, reason = "none" })
			end
		end
	end
	return problems
end

--- who = nil means "You".
local function TrackingText(who, reason, noteName)
	local subject = who and (who .. " has") or "You have"
	local what = reason == "off" and "automatic CD tracking switched off for this raid difficulty"
		or "no automatically tracked offensive cooldown"
	return string.format("%s %s. \"%s\" has Use CDs events that count on it.", subject, what, noteName)
end

local function ReportTracking(notes)
	local channel = GroupChannel()
	for _, p in ipairs(Comms.CheckMyTracking(notes)) do
		ns.Print("|cffff6060Raid note:|r " .. TrackingText(nil, p.reason, p.note.name)
			.. " Set it under Preferences > Auto tracking.")
		if channel then
			Queue(channel, string.format("T:%s:%s:%s", p.note.author or "", p.reason, (p.note.name:gsub("[:\r\n]", " "))))
		end
	end
end

--- Print this player's problems with `notes` (default: the active notes) and tell the group.
function Comms.ReportProblems(notes)
	ReportTracking(notes)
	local problems = Comms.CheckMyCooldowns(notes)
	-- The player is told in a box that stays up (a line in chat is easy to miss); a
	-- check that finds nothing takes an older box away.
	if ns.TalentWarning then ns.TalentWarning:Show(problems) end
	if #problems == 0 then return end
	local channel = GroupChannel()
	for _, p in ipairs(problems) do
		ns.Print("|cffff6060Raid note:|r " .. ProblemText(nil, p.spellID, p.talentID, p.cd))
		if channel then
			Queue(channel, string.format("R:%s:%d:%d:%d", p.author or "", p.spellID, p.talentID, p.cd))
		end
	end
end

local function OnReadyCheck()
	Comms.ReportProblems()
	-- The raid leader and each note's author also hear about assigned players who are gone.
	local me, mine = ns.PlayerName(), {}
	for _, note in ipairs(NotesToCheck()) do
		if UnitIsGroupLeader("player") or ns.Notes.ShortName(note.author) == me then
			table.insert(mine, note)
		end
	end
	if #mine > 0 then
		ReviewMissing(mine, function(changed)
			for _, note in ipairs(changed) do Comms:SendNote(note, true) end
		end)
	end
end

local function OnProblem(rest, sender)
	if IsMe(sender) then return end -- already printed locally
	local author, spellID, talentID, cd = rest:match("^([^:]*):(%d+):(%d+):(%d+)$")
	if not spellID then return end
	local me = ns.PlayerName()
	if not UnitIsGroupLeader("player") and ns.Notes.ShortName(author) ~= me then return end
	ns.Print("|cffff6060Ready check:|r "
		.. ProblemText(DisplayName(sender), tonumber(spellID), tonumber(talentID), tonumber(cd)))
end

--- A player whose automatic tracking will not save their cooldowns for the note's Use CDs:
--- told to the raid leader and the note's owner.
local function OnTracking(rest, sender)
	if IsMe(sender) then return end
	local author, reason, noteName = rest:match("^([^:]*):(%a+):(.*)$")
	if not reason then return end
	if not UnitIsGroupLeader("player") and ns.Notes.ShortName(author) ~= ns.PlayerName() then return end
	ns.Print("|cffff6060Ready check:|r " .. TrackingText(DisplayName(sender), reason, noteName))
end

--------------------------------------------------------------------------------
-- Events
--

function Comms.OnMessage(prefix, text, _, sender)
	if prefix ~= PREFIX or not text or not sender then return end
	local kind, rest = text:match("^(%u):(.*)$")
	if kind == "N" then
		OnNotePart(rest, sender)
	elseif kind == "R" then
		OnProblem(rest, sender)
	elseif kind == "T" then
		OnTracking(rest, sender)
	end
end

ns:OnInit(function()
	C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
	ns:On("CHAT_MSG_ADDON", Comms.OnMessage)
	ns:On("READY_CHECK", OnReadyCheck)
	ns:On("GROUP_ROSTER_UPDATE", function()
		if not IsInGroup() then buffers = {} end
	end)
end)
