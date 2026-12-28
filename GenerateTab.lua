-- The "Generate Note" tab: the raid leader chooses a boss and who is in the raid (the
-- current group or a saved raid roster), says who is in which group where the boss splits
-- the raid, and gets a raid note planned from logged kills (Generate.lua). The note is
-- saved like a plan from a raid planner: as a new note or over one of the saved ones.
local _, ns = ...

local Tab = {}
ns.GenerateTab = Tab

local ROW_H = 22
local PER_COLUMN = 15
local COLUMNS = 2
local COLUMN_W = 450
local LEFT_W = 260
local INSPECT_WAIT = 3 -- seconds to wait for the game's answer about one player
local ROLE_ORDER = { TANK = 1, HEALER = 2, DAMAGER = 3 }

local panel, rows = nil, {}
local players = {} -- working copies of the players, as chosen under "Players"
local out = {} -- [name] = true: not in the raid for this note

local function DB()
	ns.db.generate = ns.db.generate or {}
	ns.db.generate.groups = ns.db.generate.groups or {}
	return ns.db.generate
end

local function BossKey(boss) return boss.encounterID .. ":" .. boss.difficultyID end

--- The chosen boss: the saved one, else the first that can be generated.
local function Boss()
	local list = ns.Generate.Bosses()
	for _, boss in ipairs(list) do
		if BossKey(boss) == DB().boss then return boss end
	end
	return list[1]
end

--- Where the chosen boss splits the raid, in the fight's time: { { from, to, groups } }.
local function Splits(boss)
	local list = {}
	local data = boss and ns.Generate.Data(boss.encounterID, boss.difficultyID)
	if not data then return list end
	local starts, total = {}, 0
	for i, curve in ipairs(data.curve) do
		starts[i] = total
		total = total + curve.length
	end
	for _, split in ipairs(data.splits or {}) do
		table.insert(list, { from = starts[split.phase] + split.from, to = starts[split.phase] + split.to, groups = split.groups })
	end
	return list
end

--- The groups of the chosen boss: { count, of = { [name] = group number } }, saved per boss.
local function Groups(boss)
	local key = BossKey(boss)
	local saved = DB().groups[key]
	if not saved then
		local splits = Splits(boss)
		saved = { count = splits[1] and splits[1].groups or 1, of = {} }
		DB().groups[key] = saved
	end
	return saved
end

local function Included()
	local list = {}
	for _, player in ipairs(players) do
		if not out[player.name] then table.insert(list, player) end
	end
	return list
end

--- Every player in the raid has a group: those without one are dealt out evenly.
local function FillGroups(boss)
	local groups = Groups(boss)
	local even
	for _, player in ipairs(Included()) do
		local group = groups.of[player.name]
		if not group or group > groups.count then
			even = even or ns.Generate.SplitEvenly(Included(), groups.count)
			groups.of[player.name] = even[player.name]
		end
	end
end

--------------------------------------------------------------------------------
-- Specs of the group: the game tells a player's spec only when asked, one player at a
-- time and only out of combat (inspect), so they come in over some seconds.
--

local queue, pending = {}, nil

local function NextInspect()
	if pending then return end
	local item = table.remove(queue, 1)
	if not item then return end
	if not InCombatLockdown() and UnitExists(item.unit) and CanInspect(item.unit) then
		pending = item
		item.guid = UnitGUID(item.unit)
		NotifyInspect(item.unit)
		C_Timer.After(INSPECT_WAIT, function()
			if pending == item then
				pending = nil
				NextInspect()
			end
		end)
	else
		NextInspect()
	end
end

ns:On("INSPECT_READY", function(guid)
	if not pending or pending.guid ~= guid then return end
	local item = pending
	pending = nil
	local specID = GetInspectSpecialization(item.unit)
	ClearInspectPlayer()
	if specID and specID > 0 then
		item.player.specID = specID
		local class = ns.GetClassByToken(item.player.class)
		for _, spec in ipairs(class and ns.GetClassSpecs(class.id) or {}) do
			if spec.id == specID then item.player.role = spec.role end
		end
		if panel and panel:IsShown() then Tab:Refresh() end
	end
	C_Timer.After(1, NextInspect)
end)

--- Asks the game for the spec of every group member whose spec is not known.
local function ReadSpecs()
	queue = {}
	local units = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			local name = GetRaidRosterInfo(i)
			if name then units[name] = "raid" .. i end
		end
	else
		for i = 1, 4 do
			local unit = "party" .. i
			if UnitExists(unit) then
				local name, realm = UnitName(unit)
				if realm and realm ~= "" then name = name .. "-" .. realm end
				units[name] = unit
			end
		end
	end
	local me = ns.PlayerName()
	for _, player in ipairs(players) do
		if player.name == me or ns.Notes.ShortName(player.name) == ns.Notes.ShortName(me) then
			player.specID = ns.GetSpecID() or player.specID
		elseif not player.specID and units[player.name] then
			table.insert(queue, { player = player, unit = units[player.name] })
		end
	end
	NextInspect()
end

--------------------------------------------------------------------------------
-- Players
--

--- Reads the players again from what is chosen under "Players".
function Tab.Load()
	local source = DB().source or "group"
	local list
	if source ~= "group" then
		for _, roster in ipairs(ns.db.rosters) do
			if roster.name == source then list = roster.players end
		end
	end
	if not list then
		source = "group"
		list = ns.Roster.GroupPlayers()
	end
	DB().source = source
	players = ns.Notes.CopyPlayers(list)
	table.sort(players, function(a, b)
		local ra, rb = ROLE_ORDER[a.role] or 9, ROLE_ORDER[b.role] or 9
		if ra ~= rb then return ra < rb end
		return a.name < b.name
	end)
	out = {}
	if source == "group" then ReadSpecs() end
end

--- Healers whose spec is not known: their cooldowns cannot be planned.
local function WithoutSpec()
	local names = {}
	for _, player in ipairs(Included()) do
		if player.role == "HEALER" and not player.specID then
			table.insert(names, ns.Notes.ShortName(player.name))
		end
	end
	return names
end

function Tab.Generate()
	local boss = Boss()
	if not boss then return nil, "No boss has been analysed yet." end
	local list = Included()
	if #list == 0 then return nil, "No players. Join a group or choose a raid roster." end
	local missing = WithoutSpec()
	if #missing > 0 then return nil, "Choose a spec first for: " .. table.concat(missing, ", ") end
	local groups = Groups(boss)
	local split = #Splits(boss) > 0 and groups.count > 1
	if split then FillGroups(boss) end
	return ns.Generate.Note(boss.encounterID, boss.difficultyID, list, split and groups.of or nil, split and groups.count or 1)
end

--------------------------------------------------------------------------------
-- UI
--

local function GetRow(index)
	local row = rows[index]
	if row then return row end
	local W = ns.W
	row = CreateFrame("Frame", nil, panel)
	row:SetSize(COLUMN_W, ROW_H)
	local column = math.floor((index - 1) / PER_COLUMN)
	row:SetPoint("TOPLEFT", LEFT_W + 20 + column * (COLUMN_W + 10), -30 - ((index - 1) % PER_COLUMN) * (ROW_H + 2))
	row.check = W.Checkbox(row, "", function() return row.player ~= nil and not out[row.player.name] end, function(on)
		out[row.player.name] = not on or nil
		Tab:Refresh()
	end)
	row.check:SetPoint("LEFT", 2, 0)
	ns.Editor.Tip(row.check, "In the raid", "Untick a player who is not in the raid for this boss (the bench). They get nothing in the note.")
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", row.check, "RIGHT", 8, 0)
	row.name:SetWidth(130)
	row.name:SetWordWrap(false)
	row.spec = W.MenuButton(row, 110, function()
		if not row.player then return "" end
		return row.player.specID and ns.GetSpecName(row.player.specID) or "Spec?"
	end, function(_, root)
		local class = ns.GetClassByToken(row.player.class)
		for _, spec in ipairs(class and ns.GetClassSpecs(class.id) or {}) do
			root:CreateRadio(spec.name, function(id) return row.player.specID == id end, function()
				row.player.specID, row.player.role = spec.id, spec.role
				Tab:Refresh()
			end, spec.id)
		end
	end)
	row.spec:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
	row.cds = W.Button(row, "Talents...", 80, 22, function(self)
		MenuUtil.CreateContextMenu(self, function(_, root) ns.Roster.CooldownMenu(row.player, root) end)
	end)
	row.cds:SetPoint("LEFT", row.spec, "RIGHT", 4, 0)
	ns.Editor.Tip(row.cds, "Talents", "The cooldowns this player has and how long they are. Tick the talents they have taken that shorten a cooldown: the plan uses the cooldown again that much sooner.")
	row.group = W.Button(row, "", 70, 22, function()
		local groups = Groups(Boss())
		groups.of[row.player.name] = (groups.of[row.player.name] or 0) % groups.count + 1
		Tab:Refresh()
	end)
	row.group:SetPoint("LEFT", row.cds, "RIGHT", 4, 0)
	ns.Editor.Tip(row.group, "Group", "The group this player is in while the raid is split. Click to move them to the next group.")
	rows[index] = row
	return row
end

function Tab:Build(parent)
	local W = ns.W
	panel = CreateFrame("Frame", nil, parent)
	local Tip = ns.Editor.Tip

	local header = W.Label(panel, "Generate a raid note", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	local help = W.Label(panel, "A first draft of a raid note, planned from how ordinary raids that killed the boss place their healing and raid cooldowns. It becomes a raid note that you adjust and send as usual.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(LEFT_W - 10)
	help:SetJustifyH("LEFT")

	local bossCaption = W.Caption(panel, "BOSS")
	bossCaption:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -16)
	panel.boss = W.MenuButton(panel, LEFT_W - 20, function()
		local boss = Boss()
		return boss and boss.name or "No boss analysed"
	end, function(_, root)
		for _, boss in ipairs(ns.Generate.Bosses()) do
			root:CreateRadio(boss.name, function(key) return DB().boss == key end, function(key)
				DB().boss = key
				Tab:Refresh()
			end, BossKey(boss))
		end
	end)
	panel.boss:SetPoint("TOPLEFT", bossCaption, "BOTTOMLEFT", 0, -4)
	Tip(panel.boss, "Boss", "Only bosses whose kills have been analysed can be chosen. More are added as they are analysed.")
	panel.data = W.Label(panel, "", "GameFontDisableSmall")
	panel.data:SetPoint("TOPLEFT", panel.boss, "BOTTOMLEFT", 0, -4)
	panel.data:SetWidth(LEFT_W - 10)
	panel.data:SetJustifyH("LEFT")

	local playersCaption = W.Caption(panel, "PLAYERS")
	playersCaption:SetPoint("TOPLEFT", panel.data, "BOTTOMLEFT", 0, -14)
	panel.source = W.MenuButton(panel, LEFT_W - 20, function()
		local source = DB().source or "group"
		return source == "group" and "My raid group" or ("Roster: " .. source)
	end, function(_, root)
		local function Choose(source)
			DB().source = source
			Tab.Load()
			Tab:Refresh()
		end
		root:CreateRadio("My raid group", function(key) return (DB().source or "group") == key end, Choose, "group")
		for _, roster in ipairs(ns.db.rosters) do
			root:CreateRadio("Roster: " .. roster.name .. " (" .. #roster.players .. ")",
				function(key) return DB().source == key end, Choose, roster.name)
		end
	end)
	panel.source:SetPoint("TOPLEFT", playersCaption, "BOTTOMLEFT", 0, -4)
	Tip(panel.source, "Players", "Who is in the raid: the group you are in now, or one of your saved raid rosters. In a group, each player's spec is read from the game over a few seconds; set it by hand where it stays \"Spec?\".")
	panel.reload = W.Button(panel, "Read the players again", LEFT_W - 20, 22, function()
		Tab.Load()
		Tab:Refresh()
	end)
	panel.reload:SetPoint("TOPLEFT", panel.source, "BOTTOMLEFT", 0, -4)
	Tip(panel.reload, "Read the players again", "Reads the group or the roster again, for when someone joined or left. Specs and talents set here by hand are read again too.")
	panel.count = W.Label(panel, "", "GameFontDisableSmall")
	panel.count:SetPoint("TOPLEFT", panel.reload, "BOTTOMLEFT", 0, -4)
	panel.count:SetWidth(LEFT_W - 10)
	panel.count:SetJustifyH("LEFT")

	local groupsCaption = W.Caption(panel, "GROUPS")
	groupsCaption:SetPoint("TOPLEFT", panel.count, "BOTTOMLEFT", 0, -14)
	panel.split = W.Label(panel, "", "GameFontDisableSmall")
	panel.split:SetPoint("TOPLEFT", groupsCaption, "BOTTOMLEFT", 0, -4)
	panel.split:SetWidth(LEFT_W - 10)
	panel.split:SetJustifyH("LEFT")
	panel.groups = W.MenuButton(panel, 110, function()
		local boss = Boss()
		local count = boss and Groups(boss).count or 1
		return count == 1 and "Not split" or (count .. " groups")
	end, function(_, root)
		for count = 1, ns.Generate.MAX_GROUPS do
			root:CreateRadio(count == 1 and "Not split" or (count .. " groups"), function(n) return Groups(Boss()).count == n end, function(n)
				local groups = Groups(Boss())
				groups.count = n
				groups.of = ns.Generate.SplitEvenly(Included(), n)
				Tab:Refresh()
			end, count)
		end
	end)
	panel.groups:SetPoint("TOPLEFT", panel.split, "BOTTOMLEFT", 0, -6)
	Tip(panel.groups, "Groups", "How many groups the raid splits into. While it is split, a healing or raid cooldown helps its own group only, so every group gets cooldowns of its own.")
	panel.even = W.Button(panel, "Split evenly", 120, 22, function()
		local groups = Groups(Boss())
		groups.of = ns.Generate.SplitEvenly(Included(), groups.count)
		Tab:Refresh()
	end)
	panel.even:SetPoint("LEFT", panel.groups, "RIGHT", 6, 0)
	Tip(panel.even, "Split evenly", "Deals the players out again: a tank in each group where there are enough, the healers shared evenly, and melee and ranged damage dealers shared evenly. Change single players with their group button.")

	panel.generate = W.Button(panel, "Generate", LEFT_W - 20, 26, function()
		local note, uses = Tab.Generate()
		if note then
			panel.status:SetText("")
			local groups = Groups(Boss())
			ns.GeneratePreview.Show(note, uses, #Splits(Boss()) > 0 and groups.count or 1)
		else
			panel.status:SetText(type(uses) == "string" and uses or "")
		end
	end, "primary")
	panel.generate:SetPoint("TOPLEFT", panel.groups, "BOTTOMLEFT", 0, -18)
	Tip(panel.generate, "Generate", "Plans the note and shows it on a timeline. From there you save it as a raid note or export it as text. Change something here and press Generate again for a new plan. Nothing is sent to anyone.")
	panel.status = W.Label(panel, "", "GameFontRedSmall")
	panel.status:SetPoint("TOPLEFT", panel.generate, "BOTTOMLEFT", 0, -6)
	panel.status:SetWidth(LEFT_W - 10)
	panel.status:SetJustifyH("LEFT")

	panel.listHead = W.Caption(panel, "IN THE RAID")
	panel.listHead:SetPoint("TOPLEFT", LEFT_W + 20, -10)
	panel.more = W.Label(panel, "", "GameFontDisableSmall")
	panel.more:SetPoint("TOPLEFT", LEFT_W + 20, -34 - PER_COLUMN * (ROW_H + 2))
	panel.more:SetWidth(COLUMNS * COLUMN_W)
	panel.more:SetJustifyH("LEFT")
	return panel
end

function Tab:Refresh()
	if not panel then return end
	if not Tab.loaded then
		Tab.loaded = true
		Tab.Load()
	end
	local boss = Boss()
	if boss then DB().boss = BossKey(boss) end
	local data = boss and ns.Generate.Data(boss.encounterID, boss.difficultyID)
	local splits = Splits(boss)
	local groups = boss and Groups(boss)
	local split = #splits > 0
	if boss and split and groups.count > 1 then FillGroups(boss) end

	panel.boss:Refresh()
	panel.source:Refresh()
	panel.data:SetText(data and string.format("From %d ordinary kills on Warcraft Logs, read %s.", data.placing, ns.PlanData.date or "?") or "")
	local included = Included()
	local healers, kit = 0, data and ns.Generate.Kit(data, included) or {}
	for _, player in ipairs(included) do
		if player.role == "HEALER" then healers = healers + 1 end
	end
	if #players == 0 then
		panel.count:SetText((DB().source or "group") == "group" and "You are not in a group." or "This roster has no players.")
	else
		panel.count:SetText(string.format("%d players, %d healers, %d cooldowns to plan with.", #included, healers, #kit))
	end
	if split then
		local parts = {}
		for _, s in ipairs(splits) do table.insert(parts, ns.FormatTime(s.from) .. " to " .. ns.FormatTime(s.to)) end
		panel.split:SetText("On this boss the raid splits up from " .. table.concat(parts, " and ") .. ".")
	else
		panel.split:SetText(boss and "The raid stays together on this boss." or "")
	end
	panel.groups:SetShown(split)
	panel.even:SetShown(split and groups.count > 1)
	if split then panel.groups:Refresh() end

	local owners = {}
	for _, item in ipairs(kit) do owners[item.name] = true end
	local shown = math.min(#players, PER_COLUMN * COLUMNS)
	for i = 1, math.max(shown, #rows) do
		local row = GetRow(i)
		local player = players[i]
		row.player = i <= shown and player or nil
		row:SetShown(row.player ~= nil)
		if row.player then
			local left = out[player.name]
			row.name:SetText(left and ns.Notes.ShortName(player.name) or ns.ClassColored(player.class, ns.Notes.ShortName(player.name)))
			row.name:SetAlpha(left and 0.4 or 1)
			row.check:Refresh()
			row.spec:Refresh()
			row.cds:SetShown(not left and #ns.Notes.PlayerCooldowns(player) > 0)
			local grouped = split and groups.count > 1 and not left
			row.group:SetShown(grouped)
			if grouped then
				row.group:SetText("Group " .. (groups.of[player.name] or "?"))
				-- A player whose cooldowns the plan uses stands out from the rest.
				row.group:SetSelected(owners[player.name] == true)
			end
		end
	end
	panel.more:SetText(#players > shown and ("and " .. (#players - shown) .. " more players, not listed (they are in the raid)") or "")
end
