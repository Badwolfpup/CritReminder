-- Groups of a raid note (the user, 2026-12-15): where the raid splits into groups for a
-- while, the note says when and who goes where. Until then groups were known on the
-- Generate Note page only, and an imported note had none.
--
-- `note.splits` = { { phase, from, to, count, apart, of = { [short name] = group } } }:
-- from second `from` to second `to` of `phase` the raid is in `count` groups (2 to 4). A
-- note can have several (the raid splits twice in a fight). `apart`: the groups cannot
-- reach each other (the other side of the room, another floor), so a battle res stays
-- inside its group; unticked, the groups only stand in two heaps within range and
-- nothing about battle res changes. A player without a group is in group 1.
-- Sent with the note as lines "split=<phase>:<from>:<to>:<count>:<apart>:<name>=<g>,...".
-- A split whose end is not known (a group is away until it has killed something) is not
-- built: the times are fixed, as on Ula'tek.
local _, ns = ...

local Groups = {}
ns.Groups = Groups

Groups.MAX_SPLITS = 4
Groups.MAX_GROUPS = 4

function Groups.Splits(note)
	return note and note.splits or {}
end

function Groups.Of(split, name)
	return split.of[ns.Notes.ShortName(name)] or 1
end

function Groups.Set(split, name, group)
	split.of[ns.Notes.ShortName(name)] = group ~= 1 and group or nil
end

--- A new split: the boss's usual one where the data has one that the note does not have
--- yet (PlanData, by hand per boss), else the first half minute of the first phase.
function Groups.Add(note)
	note.splits = note.splits or {}
	if #note.splits >= Groups.MAX_SPLITS then return nil end
	local split = { phase = 1, from = 0, to = 30, count = 2, apart = true, of = {} }
	local data = ns.Generate and ns.Generate.Data(note.encounterID, note.difficultyID)
	for _, known in ipairs(data and data.splits or {}) do
		local have = false
		for _, other in ipairs(note.splits) do
			if other.phase == known.phase and other.from == known.from then have = true end
		end
		if not have and known.phase <= #ns.GetPhases(note) then
			split.phase, split.from, split.to, split.count = known.phase, known.from, known.to, math.max(2, known.groups or 2)
			break
		end
	end
	table.insert(note.splits, split)
	return split
end

function Groups.Remove(note, index)
	if note.splits then table.remove(note.splits, index) end
	if note.splits and #note.splits == 0 then note.splits = nil end
end

--- Tanks, healers, melee and ranged dealt out in turn, as on the Generate Note page.
function Groups.SplitEvenly(note, split)
	split.of = {}
	for name, group in pairs(ns.Generate.SplitEvenly(note.players or {}, split.count)) do
		Groups.Set(split, name, group)
	end
end

--- Fewer groups: players of a group that is gone go to the last one left.
function Groups.SetCount(split, count)
	split.count = math.max(2, math.min(Groups.MAX_GROUPS, count))
	for name, group in pairs(split.of) do
		if group > split.count then split.of[name] = split.count end
	end
end

--- The split the raid is in at `seconds` into the fight (phase starts as the plan or the
--- running fight has them), or nil.
function Groups.At(note, seconds, phaseStart)
	for _, split in ipairs(Groups.Splits(note)) do
		local start = phaseStart and phaseStart[split.phase] or ns.PhaseStart(note, split.phase)
		if start and seconds >= start + split.from and seconds < start + split.to then return split end
	end
	return nil
end

--- The split the raid is in right now, while the note runs.
function Groups.Now(note)
	for _, run in ipairs(ns.Engine:GetRuns()) do
		if run.timeline == note then return Groups.At(note, GetTime() - run.start, run.phaseStart) end
	end
	return nil
end

--- The names of one group among `names`, in their order.
function Groups.Members(split, names, group)
	local list = {}
	for _, name in ipairs(names) do
		if Groups.Of(split, name) == group then table.insert(list, name) end
	end
	return list
end

--- When a split is, as shown: a phase on a timer is on the fight's clock.
function Groups.When(note, split)
	local offset = ns.PhaseOffset(note, split.phase)
	local phases = ns.GetPhases(note)
	local text = ns.FormatTime(split.from + offset) .. " to " .. ns.FormatTime(split.to + offset)
	if #phases > 1 and offset == 0 then text = (phases[split.phase] and phases[split.phase].name or "?") .. ", " .. text end
	return text
end

--- A swap of players: the new one takes the old one's groups.
function Groups.Rename(note, oldName, newName)
	local old, new = ns.Notes.ShortName(oldName), ns.Notes.ShortName(newName)
	for _, split in ipairs(Groups.Splits(note)) do
		split.of[new], split.of[old] = split.of[old], nil
	end
end

--------------------------------------------------------------------------------
-- Text (export, import, sending)
--

function Groups.Lines(note)
	local lines = {}
	for _, split in ipairs(Groups.Splits(note)) do
		local names = {}
		for name in pairs(split.of) do table.insert(names, name) end
		table.sort(names)
		for i, name in ipairs(names) do names[i] = name .. "=" .. split.of[name] end
		table.insert(lines, ("split=%d:%d:%d:%d:%d:%s"):format(split.phase, split.from, split.to, split.count,
			split.apart and 1 or 0, table.concat(names, ",")))
	end
	return lines
end

--- Reads the value of one "split=" line into the timeline being imported.
function Groups.Read(timeline, value)
	local phase, from, to, count, apart, rest = value:match("^(%d+):(%d+):(%d+):(%d+):(%d):(.*)$")
	if not phase then return end
	local split = { phase = tonumber(phase), from = tonumber(from), to = tonumber(to), apart = apart == "1", of = {} }
	Groups.SetCount(split, tonumber(count))
	for name, group in rest:gmatch("([^,=]+)=(%d+)") do
		local g = tonumber(group)
		if g >= 2 and g <= split.count then split.of[name] = g end
	end
	timeline.splits = timeline.splits or {}
	if #timeline.splits < Groups.MAX_SPLITS then table.insert(timeline.splits, split) end
end

--------------------------------------------------------------------------------
-- Sorting the raid's own groups by a split (the user, 2026-12-29): the button "Sort raid
-- groups". Never by itself, only on a click by the raid leader or an assist, out of combat.
--
-- A raid group holds five, so with two groups in the note group 1 gets raid groups 1 and 3
-- and group 2 gets 2 and 4; with three, 1 and 4, 2 and 5, 3 and 6; with four, 1 and 5 and so
-- on. Only as many raid groups are used as the players present need, and never more than the
-- difficulty plays with (Mythic 1 to 4, else 1 to 6): what does not fit in raid groups of its
-- own shares the free places of the last ones. Players of the raid who are not in the note
-- stay where they are, and are moved only when their place is needed. The place inside a
-- raid group cannot be chosen: the game has no function for it.
--

local RAID_GROUPS, GROUP_SIZE = 8, 5

--- Where everybody is to be. `raid` = { { name, group }, ... } as the raid is now.
--- Returns { [name] = raid group }, { [note group] = { its raid groups } }, the names that
--- found no room in a raid group of their own, and those in the raid but not in the note.
function Groups.Layout(note, split, raid)
	local wanted, own, shared, outside = {}, {}, {}, {}
	local size, now, members, total = {}, {}, {}, 0
	for r = 1, RAID_GROUPS do size[r] = 0 end
	for g = 1, split.count do own[g], members[g] = {}, {} end
	for _, m in ipairs(raid) do
		now[m.name] = m.group
		if ns.Notes.FindPlayer(note, m.name) then
			table.insert(members[Groups.Of(split, m.name)], m.name)
			total = total + 1
		else
			table.insert(outside, m.name)
		end
	end
	local function Place(name, r)
		wanted[name], size[r] = r, size[r] + 1
	end

	-- The raid groups are dealt out in turn; one that its group does not need goes to the
	-- first group that is still short of room.
	local limit = math.max(note.difficultyID == 16 and 4 or 6, math.ceil(total / GROUP_SIZE))
	local taken = {}
	local function Take(r, g)
		if #members[g] <= #own[g] * GROUP_SIZE then return end
		table.insert(own[g], r)
		taken[r] = true
	end
	for r = 1, limit do Take(r, (r - 1) % split.count + 1) end
	for r = split.count + 1, limit do
		for g = 1, split.count do
			if not taken[r] then Take(r, g) end
		end
	end

	-- Each raid group is filled before the next; those already there first, so that as few
	-- as possible are moved.
	for g = 1, split.count do
		for _, r in ipairs(own[g]) do
			for pass = 1, 2 do
				for _, name in ipairs(members[g]) do
					if not wanted[name] and size[r] < GROUP_SIZE and (pass == 2 or now[name] == r) then Place(name, r) end
				end
			end
		end
	end
	local function Free(name, last)
		if now[name] <= last and size[now[name]] < GROUP_SIZE then return now[name] end
		for r = 1, last do
			if size[r] < GROUP_SIZE then return r end
		end
	end
	for g = 1, split.count do
		for _, name in ipairs(members[g]) do
			if not wanted[name] then
				Place(name, Free(name, limit))
				table.insert(shared, name)
			end
		end
	end
	for _, name in ipairs(outside) do Place(name, Free(name, RAID_GROUPS)) end
	return wanted, own, shared, outside
end

--- The next move towards `wanted`: index of a player, the raid group, and the index of the
--- one to change places with when that group is full. nil = everybody is in place.
function Groups.NextMove(raid, wanted)
	local size = {}
	for r = 1, RAID_GROUPS do size[r] = 0 end
	for _, m in ipairs(raid) do size[m.group] = size[m.group] + 1 end
	for i, m in ipairs(raid) do
		local to = wanted[m.name]
		if to and to ~= m.group then
			if size[to] < GROUP_SIZE then return i, to end
			local other
			for j, o in ipairs(raid) do
				if o.group == to and wanted[o.name] ~= to and (not other or wanted[o.name] == m.group) then other = j end
			end
			if other then return i, to, other end
		end
	end
	return nil
end

local WAIT, TRIES = 1, 3 -- seconds before a move is looked at again; times it is asked for
local job -- the sorting under way: { wanted, own, shared, outside, before, step, tries, name, to }

local function ReadRaid()
	local raid = {}
	for i = 1, GetNumGroupMembers() do
		local name, _, group = GetRaidRosterInfo(i)
		-- (A player who is just joining can lack a name: the index must still be right.)
		raid[i] = { name = name or ("raid" .. i), group = group or 1 }
	end
	return raid
end

--- Why the raid cannot be sorted now, or nil.
local function Hindrance()
	if not IsInRaid() then return "you are not in a raid" end
	if not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then return "only the raid leader and assists can move players" end
	if InCombatLockdown() then return "you are in combat" end
	return nil
end

local function Short(names)
	local list = {}
	for i, name in ipairs(names) do list[i] = ns.Notes.ShortName(name) end
	return table.concat(list, ", ")
end

local function Finish(why)
	local done = job
	job = nil
	Groups:Refresh()
	if why then
		ns.Print("The raid groups are not sorted: " .. why .. ".")
		return
	end
	local parts = {}
	for g, groups in ipairs(done.own) do
		if #groups > 0 then table.insert(parts, ("group %d is in raid group %s"):format(g, table.concat(groups, " and "))) end
	end
	ns.Print("Raid groups sorted: " .. (#parts > 0 and table.concat(parts, ", ") or "nobody in the raid is in the note") .. ".")
	if #done.shared > 0 then
		ns.Print("No room in a raid group of their own, so they share one: " .. Short(done.shared) .. ".")
	end
	local moved = {}
	for _, name in ipairs(done.outside) do
		if done.wanted[name] ~= done.before[name] then table.insert(moved, name) end
	end
	if #moved > 0 then ns.Print("Not in the note, moved to make room: " .. Short(moved) .. ".") end
end

--- One move at a time: the next is asked for when the game has told of the last one, since
--- a move can give the raid's players new indices.
local function Step()
	if not job then return end
	local raid = ReadRaid()
	if job.name then
		for _, m in ipairs(raid) do
			if m.name == job.name and m.group ~= job.to then return end -- not moved yet
		end
		job.name, job.tries = nil, 0
	end
	local why = Hindrance()
	if why then return Finish(why) end
	local i, to, other = Groups.NextMove(raid, job.wanted)
	if not i then return Finish() end
	for _, index in ipairs({ i, other }) do
		if UnitAffectingCombat("raid" .. index) then return Finish(ns.Notes.ShortName(raid[index].name) .. " is in combat") end
	end
	local mine = job
	job.name, job.to, job.step = raid[i].name, to, job.step + 1
	local step = job.step
	if other then SwapRaidSubgroup(i, other) else SetRaidSubgroup(i, to) end
	C_Timer.After(WAIT, function()
		if job ~= mine or job.step ~= step then return end
		Step()
		if job ~= mine or job.step ~= step then return end
		-- Still not there: asked for again, a few times.
		job.tries = job.tries + 1
		if job.tries >= TRIES then return Finish("the game did not move " .. ns.Notes.ShortName(job.name)) end
		job.name = nil
		Step()
	end)
end

--- Sorts the raid's groups by a split of a note.
function Groups:SortRaid(forNote, split)
	if job then return end
	local why = Hindrance()
	if why then
		ns.Print("The raid groups are not sorted: " .. why .. ".")
		return
	end
	local raid = ReadRaid()
	local before = {}
	for _, m in ipairs(raid) do before[m.name] = m.group end
	local wanted, own, shared, outside = Groups.Layout(forNote, split, raid)
	job = { wanted = wanted, own = own, shared = shared, outside = outside, before = before, step = 0, tries = 0 }
	Groups:Refresh()
	Step()
end

--------------------------------------------------------------------------------
-- The window: the note's splits, changed by its authors.
--

local win, note
local selected = 1
local rows = {}
local ROW_H, COLUMN, PER_COLUMN = 22, 270, 15

local function Changed()
	ns:Send("TIMELINES_CHANGED")
	Groups:Refresh()
end

local function Current()
	return Groups.Splits(note)[selected]
end

local function Row(index)
	local W = ns.W
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, win.list)
	row:SetSize(COLUMN - 10, ROW_H)
	row:SetPoint("TOPLEFT", math.floor((index - 1) / PER_COLUMN) * COLUMN, -((index - 1) % PER_COLUMN) * (ROW_H + 2))
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", 0, 0)
	row.name:SetWidth(150)
	row.name:SetWordWrap(false)
	row.group = W.Button(row, "", 84, 20, function()
		local split = Current()
		if not split or not row.player then return end
		Groups.Set(split, row.player, Groups.Of(split, row.player) % split.count + 1)
		Changed()
	end)
	row.group:SetPoint("LEFT", 160, 0)
	rows[index] = row
	return row
end

local function SetTime(field, text)
	local split = Current()
	local seconds = split and ns.ParseTime(text)
	if seconds then
		seconds = math.max(0, seconds - ns.PhaseOffset(note, split.phase))
		split[field] = seconds
		if split.to <= split.from then split.to = split.from + 5 end
	end
	Changed()
end

function Groups:Refresh()
	if not win or not win:IsShown() or not note then return end
	local author = ns.Notes.IsAuthor(note)
	local splits = Groups.Splits(note)
	if selected > #splits then selected = math.max(1, #splits) end
	local split = splits[selected]
	win.title:SetText("Groups - " .. note.name)
	for i, button in ipairs(win.tabs) do
		button:SetShown(splits[i] ~= nil)
		if splits[i] then
			button:SetText(ns.FormatTime(splits[i].from + ns.PhaseOffset(note, splits[i].phase)))
			button:SetSelected(i == selected)
		end
	end
	win.add:SetShown(author and #splits < Groups.MAX_SPLITS)
	win.add:ClearAllPoints()
	win.add:SetPoint("TOPLEFT", 16 + #splits * 64, -80)
	win.empty:SetShown(split == nil)
	win.body:SetShown(split ~= nil)
	if not split then return end
	win.phase:Refresh()
	win.phase:SetEnabled(author and #ns.GetPhases(note) > 1)
	local offset = ns.PhaseOffset(note, split.phase)
	win.from:SetValue(ns.FormatTime(split.from + offset))
	win.to:SetValue(ns.FormatTime(split.to + offset))
	win.from:SetEnabled(author)
	win.to:SetEnabled(author)
	for _, button in ipairs(win.counts) do
		button:SetSelected(button.count == split.count)
		button:SetEnabled(author)
	end
	win.apart:Refresh()
	win.apart:SetEnabled(author)
	win.even:SetEnabled(author)
	win.remove:SetEnabled(author)
	win.sort:SetText(job and "Sorting..." or "Sort raid groups")
	win.sort:SetEnabled(job == nil)
	-- Group by group, and in a group tanks, healers, melee, ranged (the user, 2026-12-15).
	local players = {}
	for _, player in ipairs(note.players or {}) do table.insert(players, player) end
	local KIND = { TANK = 1, HEALER = 2, melee = 3, ranged = 4 }
	local function Key(player)
		return Groups.Of(split, player.name) * 10 + (KIND[ns.Generate.Kind(player)] or 4)
	end
	table.sort(players, function(a, b)
		local ka, kb = Key(a), Key(b)
		if ka ~= kb then return ka < kb end
		return ns.Notes.ShortName(a.name) < ns.Notes.ShortName(b.name)
	end)
	for index = 1, math.max(#players, #rows) do
		local row = Row(index)
		local player = players[index]
		row:SetShown(player ~= nil and index <= PER_COLUMN * 2)
		row.player = player and player.name
		if player then
			local group = Groups.Of(split, player.name)
			row.name:SetText(ns.ClassColored(player.class, ns.Notes.ShortName(player.name)))
			row.group:SetText("Group " .. group)
			row.group:SetSelected(group > 1)
			row.group:SetEnabled(author)
		end
	end
	local sizes = {}
	local names = {}
	for _, player in ipairs(players) do table.insert(names, player.name) end
	for g = 1, split.count do sizes[g] = "Group " .. g .. ": " .. #Groups.Members(split, names, g) end
	win.sizes:SetText(table.concat(sizes, "    ") .. (#players > PER_COLUMN * 2 and ("    (the first " .. PER_COLUMN * 2 .. " players are shown)") or ""))
end

function Groups:Open(forNote)
	local W = ns.W
	note = forNote
	if not win then
		win = W.Window("CritReminderGroups", "Groups", 580, 640)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		win.rows = rows
		win.info = W.Label(win, "Where the raid splits into groups for a while: when, and who goes where. Sent with the note. A fight can have several splits.", "GameFontDisableSmall")
		win.info:SetPoint("TOPLEFT", 16, -36)
		win.info:SetWidth(548)
		win.tabs = {}
		for i = 1, Groups.MAX_SPLITS do
			local tab = W.Button(win, "", 60, 22, function()
				selected = i
				Groups:Refresh()
			end)
			tab:SetPoint("TOPLEFT", 16 + (i - 1) * 64, -80)
			ns.Editor.Tip(tab, "A split", "When this split begins. Click to see and change it.")
			win.tabs[i] = tab
		end
		win.add = W.Button(win, "+ Split", 70, 22, function()
			if Groups.Add(note) then selected = #note.splits end
			Changed()
		end, "primary")
		ns.Editor.Tip(win.add, "+ Split", "A time in the fight when the raid is in groups. Where the boss has a usual one it is filled in; change the times to fit.")
		win.empty = W.Label(win, "No split yet: the raid is one group all through the fight.", "GameFontDisableSmall")
		win.empty:SetPoint("TOPLEFT", 16, -116)

		local body = CreateFrame("Frame", nil, win)
		body:SetPoint("TOPLEFT", 16, -112)
		body:SetSize(548, 480)
		win.body = body
		local phaseLabel = W.Label(body, "Phase:")
		phaseLabel:SetPoint("TOPLEFT", 0, -4)
		win.phase = W.MenuButton(body, 150, function()
			local split = Current()
			local phase = split and ns.GetPhases(note)[split.phase]
			return phase and phase.name or "?"
		end, function(_, root)
			for i, phase in ipairs(ns.GetPhases(note)) do
				root:CreateButton(phase.name, function()
					Current().phase = i
					Changed()
				end)
			end
		end)
		win.phase:SetPoint("LEFT", phaseLabel, "RIGHT", 8, 0)
		local fromLabel = W.Label(body, "From:")
		fromLabel:SetPoint("LEFT", win.phase, "RIGHT", 14, 0)
		win.from = W.EditBox(body, 54, function(text) SetTime("from", text) end)
		win.from:SetPoint("LEFT", fromLabel, "RIGHT", 6, 0)
		local toLabel = W.Label(body, "to:")
		toLabel:SetPoint("LEFT", win.from, "RIGHT", 8, 0)
		win.to = W.EditBox(body, 54, function(text) SetTime("to", text) end)
		win.to:SetPoint("LEFT", toLabel, "RIGHT", 6, 0)
		win.remove = W.Button(body, "Remove split", 100, 22, function()
			Groups.Remove(note, selected)
			Changed()
		end, "danger")
		win.remove:SetPoint("TOPRIGHT", 0, 0)

		local countLabel = W.Label(body, "Groups:")
		countLabel:SetPoint("TOPLEFT", 0, -36)
		win.counts = {}
		local prev = countLabel
		for count = 2, Groups.MAX_GROUPS do
			local b = W.Button(body, tostring(count), 30, 22, function()
				Groups.SetCount(Current(), count)
				Changed()
			end)
			b.count = count
			b:SetPoint("LEFT", prev, "RIGHT", prev == countLabel and 8 or 4, 0)
			win.counts[#win.counts + 1] = b
			prev = b
		end
		win.even = W.Button(body, "Split evenly", 100, 22, function()
			Groups.SplitEvenly(note, Current())
			Changed()
		end)
		win.even:SetPoint("LEFT", prev, "RIGHT", 14, 0)
		ns.Editor.Tip(win.even, "Split evenly", "Deals out tanks, healers, melee and ranged in turn, so the groups are alike. Then click a player's group button to move them.")
		-- For the raid leader and assists, the note's authors or not; a click says why it cannot be done.
		win.sort = W.Button(body, "Sort raid groups", 120, 22, function() Groups:SortRaid(note, Current()) end)
		win.sort:SetPoint("TOPRIGHT", 0, -32)
		ns.Editor.Tip(win.sort, "Sort raid groups", "Moves the players between the raid's own groups as this split has them. A raid group holds five, so with two groups, group 1 goes to raid groups 1 and 3 and group 2 to 2 and 4. Players who are not in the note stay where they are, unless their place is needed. For the raid leader and assists, out of combat.")
		win.apart = W.Checkbox(body, "The groups cannot reach each other", function()
			local split = Current()
			return split and split.apart
		end, function(value)
			Current().apart = value
			Changed()
		end)
		win.apart:SetPoint("TOPLEFT", 0, -66)
		ns.Editor.Tip(win.apart, "The groups cannot reach each other", "Ticked: while the raid is split, a battle res stays inside its group (the note's battle res order, group by group). Untick it where the groups only stand in two heaps within range: then nothing changes for battle res.")
		win.sizes = W.Label(body, "", "GameFontDisableSmall")
		win.sizes:SetPoint("TOPLEFT", 0, -92)
		win.sizes:SetWidth(548)
		win.list = CreateFrame("Frame", nil, body)
		win.list:SetPoint("TOPLEFT", 0, -112)
		win.list:SetSize(548, PER_COLUMN * (ROW_H + 2))

		W.Footer(win)
		local close = W.Button(win, "Close", 90, 24, function() win:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
	end
	win:Show()
	Groups:Refresh()
end

ns:OnInit(function()
	ns:On("GROUP_ROSTER_UPDATE", Step)
	ns:Listen("TIMELINES_CHANGED", function()
		if win and win:IsShown() and note and not ns.GetTimelineById(note.id) then win:Hide() end
	end)
end)
