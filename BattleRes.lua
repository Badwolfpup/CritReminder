-- Battle res priority (the user's idea, 2026-12-12; first version 2026-12-15, built
-- without the user at hand, so its choices are mine until judged): a raid note has a list
-- of who resurrects in combat, in order (`note.res`, names; sent with the note as a line
-- "res=a,b"). In a fight with that note running, every player's addon watches who in the
-- group is dead (`UnitIsDeadOrGhost`, read twice a second; that it can be read in a boss
-- fight, and the number of battle resurrections left, was tested in a raid on 2026-12-12).
-- The dead are taken in the order they died and the living of the list in the list's
-- order: the first living one gets the first dead, the second the second, for as many as
-- there are resurrections left. The player whose turn it is gets a big line "Res <name>"
-- at once, with a sound and the name read out, so nobody hesitates. Every addon works it
-- out for itself (nothing can be sent during a boss fight), from the same list.
--
-- While the raid is split into groups that cannot reach each other (Groups.lua, a split
-- of the note with `apart`), the same list is used group by group: the dead of a group
-- go to the living of the list who are in that group.
-- Not built: choosing who is worth a resurrection: everyone who dies counts.
local _, ns = ...

local BattleRes = {}
ns.BattleRes = BattleRes

local REBIRTH = 20484 -- the shared battle resurrection charges are read from Rebirth
local POLL = 0.5
local SHOW_FOR = 10
local COLOR = { 1, 0.3, 0.3 }
BattleRes.CLASSES = { DRUID = true, DEATHKNIGHT = true, WARLOCK = true, PALADIN = true }

local frame = CreateFrame("Frame")
local running -- the note whose list is used now
local states = {} -- [short name] = "dead" / "alive"
local dead = {} -- short names in the order they died
local told -- the name this player was last told to resurrect
local line = { id = "battleres", kind = "text", time = 0, noNumber = true, showFor = SHOW_FOR, color = COLOR, hold = true }

local function Secret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

--- The note's list, or an empty one.
function BattleRes.List(note)
	return note and note.res or {}
end

function BattleRes.Add(note, name)
	note.res = note.res or {}
	local short = ns.Notes.ShortName(name)
	for _, other in ipairs(note.res) do
		if ns.Notes.ShortName(other) == short then return false end
	end
	table.insert(note.res, name)
	return true
end

function BattleRes.Remove(note, index)
	if note.res then table.remove(note.res, index) end
	if note.res and #note.res == 0 then note.res = nil end
end

function BattleRes.Move(note, index, by)
	local list = note.res
	local to = index + by
	if not list or not list[index] or not list[to] then return end
	list[index], list[to] = list[to], list[index]
end

--- Who resurrects whom. `order`: the list; `died`: names in the order they died;
--- `charges`: resurrections left, nil when the game does not say (then nobody is held
--- back). Returns { [resurrecter] = dead name }, by short names.
function BattleRes.Assign(order, died, charges)
	local isDead = {}
	for _, name in ipairs(died) do isDead[ns.Notes.ShortName(name)] = true end
	local living = {}
	for _, name in ipairs(order) do
		local short = ns.Notes.ShortName(name)
		if not isDead[short] then table.insert(living, short) end
	end
	local result = {}
	for i, name in ipairs(died) do
		if living[i] and (charges == nil or i <= charges) then result[living[i]] = ns.Notes.ShortName(name) end
	end
	return result
end

--- Resurrections left, or nil when the game does not say.
local function Charges()
	local ok, info = pcall(C_Spell.GetSpellCharges, REBIRTH)
	if not ok or type(info) ~= "table" or Secret(info) then return nil end
	local okField, current = pcall(function() return info.currentCharges end)
	if not okField or type(current) ~= "number" or Secret(current) then return nil end
	return current
end

local function Units()
	local units = { "player" }
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	elseif IsInGroup() then
		for i = 1, GetNumGroupMembers() - 1 do units[#units + 1] = "party" .. i end
	end
	return units
end

local function Tell(name)
	if name == told then return end
	told = name
	ns.Display:RemoveReminder(line)
	if not name then return end
	line.text = "Res " .. name
	local now = GetTime()
	ns.Display:AddReminder(line, now, "countdown")
	ns.Display:FireReminder(line)
	ns.PlaySoundKey("RAID_WARNING")
	ns.Voice.Speak("Res " .. name)
end

function BattleRes.Poll()
	if not running then return end
	local seen = {}
	for _, unit in ipairs(Units()) do
		local okName, name = pcall(UnitName, unit)
		if okName and type(name) == "string" and not Secret(name) and not seen[name] and UnitExists(unit) then
			seen[name] = true
			local ok, isDead = pcall(UnitIsDeadOrGhost, unit)
			if ok and isDead ~= nil and not Secret(isDead) then
				local state = isDead and "dead" or "alive"
				if state ~= states[name] then
					states[name] = state
					for i = #dead, 1, -1 do
						if dead[i] == name then table.remove(dead, i) end
					end
					if state == "dead" then table.insert(dead, name) end
				end
			end
		end
	end
	local me = ns.Notes.ShortName(ns.PlayerName())
	local order, died = BattleRes.List(running), dead
	local split = ns.Groups.Now(running)
	if split and split.apart then
		local mine = ns.Groups.Of(split, me)
		order, died = ns.Groups.Members(split, order, mine), ns.Groups.Members(split, dead, mine)
	end
	Tell(BattleRes.Assign(order, died, Charges())[me])
end

function BattleRes.Start(note)
	running = note
	states, dead = {}, {}
	Tell(nil)
	local since = 0
	frame:SetScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < POLL then return end
		since = 0
		BattleRes.Poll()
	end)
end

function BattleRes.Stop()
	running = nil
	frame:SetScript("OnUpdate", nil)
	Tell(nil)
end

ns:OnInit(function()
	ns:Listen("RUN_STARTED", function(timeline)
		if timeline and timeline.kind == "note" and timeline.res and #timeline.res > 0 then BattleRes.Start(timeline) end
	end)
	ns:Listen("RUN_STOPPED", function(timeline)
		if timeline == running then BattleRes.Stop() end
	end)
end)

--------------------------------------------------------------------------------
-- The window: the note's list, changed by its authors.
--

local win, note
local rows = {}
local ROW_H = 26

local function Changed()
	ns:Send("TIMELINES_CHANGED")
	BattleRes:Refresh()
end

local function Row(index)
	local W = ns.W
	local row = rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, win)
	row:SetSize(380, ROW_H)
	row:SetPoint("TOPLEFT", 16, -96 - (index - 1) * (ROW_H + 2))
	row.number = W.Label(row, index .. ".", "GameFontDisableSmall")
	row.number:SetPoint("LEFT", 0, 0)
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", 24, 0)
	row.name:SetWidth(170)
	row.name:SetWordWrap(false)
	row.up = W.Button(row, "Up", 40, 20, function()
		BattleRes.Move(note, index, -1)
		Changed()
	end)
	row.up:SetPoint("LEFT", 200, 0)
	row.down = W.Button(row, "Down", 50, 20, function()
		BattleRes.Move(note, index, 1)
		Changed()
	end)
	row.down:SetPoint("LEFT", row.up, "RIGHT", 2, 0)
	row.remove = W.Button(row, "x", 22, 20, function()
		BattleRes.Remove(note, index)
		Changed()
	end, "danger")
	row.remove:SetPoint("LEFT", row.down, "RIGHT", 6, 0)
	rows[index] = row
	return row
end

function BattleRes:Refresh()
	if not win or not win:IsShown() or not note then return end
	local author = ns.Notes.IsAuthor(note)
	local list = BattleRes.List(note)
	win.title:SetText("Battle res - " .. note.name)
	for index = 1, math.max(#list, #rows) do
		local row = Row(index)
		local name = list[index]
		row:SetShown(name ~= nil)
		if name then
			local player = ns.Notes.FindPlayer(note, name)
			local short = ns.Notes.ShortName(name)
			row.name:SetText(player and player.class and ns.ClassColored(player.class, short) or short)
			row.up:SetEnabled(author and index > 1)
			row.down:SetEnabled(author and index < #list)
			row.remove:SetEnabled(author)
		end
	end
	win.empty:SetShown(#list == 0)
	win.add:SetShown(author)
	win.add:ClearAllPoints()
	win.add:SetPoint("TOPLEFT", 16, -100 - math.max(#list, 1) * (ROW_H + 2))
	-- While the raid is split into groups that cannot reach each other: who has whom.
	local text = {}
	for _, split in ipairs(ns.Groups.Splits(note)) do
		if split.apart then
			table.insert(text, "Split " .. ns.Groups.When(note, split) .. ":")
			for g = 1, split.count do
				local names = ns.Groups.Members(split, list, g)
				for i, name in ipairs(names) do names[i] = ns.Notes.ShortName(name) end
				table.insert(text, "   Group " .. g .. ": " .. (#names > 0 and table.concat(names, ", ") or "|cffff5555nobody to resurrect|r"))
			end
		end
	end
	win.groups:SetText(table.concat(text, "\n"))
	win.groups:ClearAllPoints()
	win.groups:SetPoint("TOPLEFT", 16, -134 - math.max(#list, 1) * (ROW_H + 2))
end

function BattleRes:Open(forNote)
	local W = ns.W
	note = forNote
	if not win then
		win = W.Window("CritReminderBattleRes", "Battle res", 420, 460)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		win.info = W.Label(win, "Who resurrects in combat, in order. When someone dies in the fight, the first one of this list who is alive is told \"Res <name>\" at once; if two are dead, the second in the list gets the second. Nobody is told when no resurrection is left. The list is sent with the note; only its authors change it.", "GameFontDisableSmall")
		win.info:SetPoint("TOPLEFT", 16, -36)
		win.info:SetWidth(388)
		win.info:SetJustifyH("LEFT")
		win.empty = W.Label(win, "Nobody yet: nobody is told to resurrect.", "GameFontDisableSmall")
		win.empty:SetPoint("TOPLEFT", 16, -100)
		win.add = W.MenuButton(win, 140, function() return "+ Add a player" end, function(_, root)
			local can, others = {}, {}
			for _, player in ipairs(note.players or {}) do
				local listed = false
				for _, name in ipairs(BattleRes.List(note)) do
					if ns.Notes.ShortName(name) == ns.Notes.ShortName(player.name) then listed = true end
				end
				if not listed then table.insert(BattleRes.CLASSES[player.class] and can or others, player) end
			end
			local function Section(title, players)
				if #players > 0 then root:CreateTitle(title) end
				for _, player in ipairs(players) do
					root:CreateButton(ns.ClassColored(player.class, ns.Notes.ShortName(player.name)), function()
						BattleRes.Add(note, player.name)
						Changed()
					end)
				end
			end
			Section("Can resurrect in combat", can)
			Section("Others", others)
			if #can + #others == 0 then root:CreateTitle("No more players in this note (see Players...)") end
		end)
		ns.Editor.Tip(win.add, "Add a player", "The note's players: druids, death knights, warlocks and paladins first, since they can resurrect in combat. Anyone can be added (an engineer, say).")
		win.groups = W.Label(win, "", "GameFontDisableSmall")
		win.groups:SetWidth(388)
		W.Footer(win)
		local close = W.Button(win, "Close", 90, 24, function() win:Hide() end)
		close:SetPoint("BOTTOMRIGHT", -16, 14)
	end
	win:Show()
	BattleRes:Refresh()
end

ns:OnInit(function()
	ns:Listen("TIMELINES_CHANGED", function()
		if win and win:IsShown() and note and not ns.GetTimelineById(note.id) then win:Hide() end
	end)
end)
