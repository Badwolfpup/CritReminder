-- Generates a raid note for a boss from what logged kills show (PlanData.lua, written by
-- tools/gen_plan_data.py): where the raid takes far more than usual, how many healing
-- cooldowns healers in ordinary kills use there and which, and where raids use their raid
-- cooldowns. No UI here (GenerateTab.lua). The same rules as tools/gen_note_compare.py:
--   1. The windows first, the one with the most damage first; each gets no more healing
--      cooldowns than healers in ordinary kills use there, the ones they most often use there.
--   2. A raid cooldown of a non-healer (Darkness, Anti-Magic Zone) only where raids use it.
--   3. Healing cooldowns that are back are spread out between the windows.
-- Where the raid splits into groups (data.splits, and the leader says who is in which
-- group) every group is planned for itself: a cooldown helps its own group only.
local _, ns = ...

local Generate = {}
ns.Generate = Generate

local PREP = 3 -- the first cooldown of a window goes this long before the damage rises
local SPACING = 4 -- seconds between the cooldowns of one window
local APART = 30 -- between the windows cooldowns are kept this far apart where the gap allows
local END_MARGIN = 10 -- nothing new in the last seconds of the fight
local RAID_SHARE = 0.4 -- a raid cooldown is planned only where this share of the kills use it
local UNMEASURED = 1.0 -- the value of a cooldown the kills do not show
local STEP = 5 -- seconds per step of data.curve
local EVENT = { extreme = "big", large = "defensive" }
Generate.MAX_GROUPS = 4

--- Melee damage dealers by spec; a class listed here is melee whatever the spec.
local MELEE_SPEC = { [103] = true, [255] = true, [263] = true, [269] = true, [70] = true }
local MELEE_CLASS = { WARRIOR = true, ROGUE = true, DEATHKNIGHT = true, DEMONHUNTER = true }

function Generate.Data(encounterID, difficultyID)
	local data = ns.PlanData and ns.PlanData[encounterID]
	return data and data[difficultyID]
end

--- The bosses a note can be generated for: { { encounterID, difficultyID, name } }.
function Generate.Bosses()
	local list = {}
	for encounterID, byDifficulty in pairs(ns.PlanData or {}) do
		if type(byDifficulty) == "table" then
			for difficultyID in pairs(byDifficulty) do
				local boss = ns.GetBoss(encounterID)
				table.insert(list, { encounterID = encounterID, difficultyID = difficultyID,
					name = (boss and boss.name or ("Boss " .. encounterID)) .. " " .. ns.GetDifficulty(difficultyID).name })
			end
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

--- "melee", "ranged", "TANK" or "HEALER": what a player counts as when groups are made.
function Generate.Kind(player)
	if player.role == "TANK" or player.role == "HEALER" then return player.role end
	if MELEE_CLASS[player.class] or (player.specID and MELEE_SPEC[player.specID]) then return "melee" end
	if player.class == "MONK" or player.class == "PALADIN" then return "melee" end
	return "ranged"
end

--- Splits the players evenly into `count` groups: tanks, healers, melee and ranged each dealt
--- out in turn, so every group gets its share of each. Returns { [name] = group number }.
function Generate.SplitEvenly(players, count)
	local groups, last = {}, {}
	for _, kind in ipairs({ "TANK", "HEALER", "melee", "ranged" }) do
		-- Each kind starts where the one before stopped, so the groups stay the same size.
		for _, player in ipairs(players) do
			if Generate.Kind(player) == kind then
				local turn = (last[kind] or last.all or 0) % count + 1
				groups[player.name] = turn
				last[kind] = turn
			end
		end
		last.all = last[kind] or last.all
	end
	return groups
end

--- The cooldowns the plan can use: { { player, name, spellID, cd, value, raid } }, healing
--- cooldowns of healers and raid cooldowns of anyone.
function Generate.Kit(data, players)
	local kit = {}
	for _, player in ipairs(players) do
		for _, spellID in ipairs(ns.Notes.PlayerCooldowns(player)) do
			local cooldown = ns.GameData.cooldowns[spellID]
			local healing = cooldown.kind == "healing" and player.role == "HEALER"
			if healing or cooldown.kind == "raid" then
				table.insert(kit, { player = player, name = player.name, spellID = spellID,
					cd = ns.Notes.CooldownLength(player, spellID), raid = cooldown.kind == "raid",
					value = math.max(0.2, data.values[spellID] or UNMEASURED) })
			end
		end
	end
	table.sort(kit, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return a.spellID < b.spellID
	end)
	return kit
end

--- The split a window falls in, if the raid is in more than one group then.
local function SplitAt(data, phase, from, to, groupCount)
	if (groupCount or 1) < 2 then return nil end
	for _, split in ipairs(data.splits or {}) do
		if split.phase == phase and from < split.to and to > split.from then return split end
	end
end

--- Plans the boss. players: note players ({ name, class, role, specID, cds }); groups:
--- { [name] = group number } and groupCount, used only where the boss has a split.
--- Returns uses = { { name, spellID, phase, time, at (fight time), group, between } },
--- events = { { phase, time, event } }, sorted by time; nil, nil, error without data.
function Generate.Plan(encounterID, difficultyID, players, groups, groupCount)
	local data = Generate.Data(encounterID, difficultyID)
	if not data then return nil, nil, "No data for this boss." end
	local kit = Generate.Kit(data, players)
	local starts, total = {}, 0
	for i, curve in ipairs(data.curve) do
		starts[i] = total
		total = total + curve.length
	end
	groups = groups or {}

	-- One target per window, or one per group where the raid is split.
	local targets, events = {}, {}
	for _, w in ipairs(data.windows) do
		local split = SplitAt(data, w.phase, w.start, w.stop, groupCount)
		local parts = split and groupCount or 1
		for group = 1, parts do
			table.insert(targets, { window = w, a = starts[w.phase] + w.start, b = starts[w.phase] + w.stop,
				left = w.load, heals = 0, placed = 0, who = {}, group = split and group or nil,
				most = math.max(1, math.floor(w.count / parts + 0.5)) })
		end
		table.insert(events, { phase = w.phase, time = math.max(0, w.start - ns.Notes.CALL_LEAD), event = EVENT[w.level] or "defensive" })
	end

	local uses = {}
	local function Ready(item, at)
		for _, use in ipairs(uses) do
			if use.item == item and math.abs(use.at - at) < item.cd then return false end
		end
		return true
	end
	local function Add(item, at, target, between)
		table.insert(uses, { item = item, name = item.name, spellID = item.spellID, at = at,
			group = target and target.group, between = between or nil })
	end

	while true do
		table.sort(targets, function(x, y)
			if x.left ~= y.left then return x.left > y.left end
			if x.a ~= y.a then return x.a < y.a end
			return (x.group or 0) < (y.group or 0)
		end)
		local placed = false
		for _, target in ipairs(targets) do
			if not target.done then
				local at = math.max(0, math.min(target.a - PREP + target.placed * SPACING, target.b - 2))
				local best, bestScore
				for _, item in ipairs(kit) do
					local share = target.window.spells[item.spellID] or 0
					local fits = not target.group or groups[item.name] == target.group
					local wanted
					if item.raid then
						wanted = share >= RAID_SHARE
					else
						wanted = target.heals < target.most
					end
					if fits and wanted and Ready(item, at) then
						-- A healer who has nothing in the window yet first, then the cooldown
						-- healers in ordinary kills most often use here, then what adds most.
						local score = (target.who[item.name] and 0 or 1000) + math.floor(share * 10 + 0.5) * 10 + item.value
						if not best or score > bestScore then best, bestScore = item, score end
					end
				end
				if best then
					Add(best, at, target)
					target.left = target.left - best.value * 3
					target.placed = target.placed + 1
					target.who[best.name] = true
					if not best.raid then target.heals = target.heals + 1 end
					placed = true
					break
				end
				target.done = true
			end
		end
		if not placed then break end
	end

	-- Between the windows: a healing cooldown that is back, and back again before its next
	-- planned use, is used there too, as far from every other cooldown as the gap allows.
	local function Damage(at)
		for i = #starts, 1, -1 do
			if at >= starts[i] then
				return data.curve[i][math.floor((at - starts[i]) / STEP) + 1] or 0, i
			end
		end
		return 0, 1
	end
	while true do
		local best, bestAt, bestScore
		for _, item in ipairs(kit) do
			if not item.raid then
				for at = 0, total - END_MARGIN, STEP do
					if Ready(item, at) then
						local apart = APART
						for _, use in ipairs(uses) do
							apart = math.min(apart, math.abs(use.at - at))
						end
						local score = math.floor(apart / 5) * 100 + (Damage(at))
						if not best or score > bestScore then best, bestAt, bestScore = item, at, score end
					end
				end
			end
		end
		if not best then break end
		Add(best, bestAt, nil, true)
	end

	for _, use in ipairs(uses) do
		local _, phase = Damage(use.at)
		use.phase, use.time, use.item = phase, use.at - starts[phase], nil
	end
	table.sort(uses, function(x, y)
		if x.at ~= y.at then return x.at < y.at end
		if x.name ~= y.name then return x.name < y.name end
		return x.spellID < y.spellID
	end)
	return uses, events
end

--- The plan as a raid note that is not saved yet (ns.ImportExport.CommitPlanner saves it).
function Generate.Note(encounterID, difficultyID, players, groups, groupCount)
	local uses, events, err = Generate.Plan(encounterID, difficultyID, players, groups, groupCount)
	if not uses or not events then return nil, err end
	if #uses == 0 then return nil, "None of these players has a healing or raid cooldown to plan." end
	local data = Generate.Data(encounterID, difficultyID)
	local boss = ns.GetBoss(encounterID)
	local phases = ns.DefaultPhases(encounterID, difficultyID)
	local timeline = {
		kind = "note",
		name = (boss and boss.name or "Boss") .. " " .. ns.GetDifficulty(difficultyID).name .. " (generated)",
		encounterID = encounterID, difficultyID = difficultyID,
		phases = phases, entries = {}, players = ns.Notes.CopyPlayers(players), length = 300,
		author = ns.PlayerName(), fromPlanner = true,
	}
	-- The groups chosen on the page go with the note (Groups.lua).
	if groups and (groupCount or 1) > 1 then
		for _, known in ipairs(data.splits or {}) do
			local split = { phase = known.phase, from = known.from, to = known.to, apart = true, of = {} }
			ns.Groups.SetCount(split, groupCount)
			for name, group in pairs(groups) do
				if group <= split.count then ns.Groups.Set(split, name, group) end
			end
			timeline.splits = timeline.splits or {}
			table.insert(timeline.splits, split)
		end
	end
	timeline.key = (timeline.author or "?") .. "-generated-" .. encounterID .. "-" .. difficultyID .. "-" .. ns.NewId()
	-- The phases as the kills have them; a note whose phases differ keeps one phase.
	local same = #phases == #data.curve
	local offset = {}
	local sum = 0
	for i, curve in ipairs(data.curve) do
		offset[i] = sum
		sum = sum + curve.length
		if same and not phases[i].fixed and not (phases[i + 1] and phases[i + 1].fixed) then
			phases[i].length = curve.length
		end
	end
	local function Place(entry, phase, time)
		if not same then
			phase, time = 1, offset[phase] + time
		end
		entry.time, entry.phase = math.floor(time + 0.5), phase > 1 and phase or nil
		table.insert(timeline.entries, entry)
		if entry.time > phases[phase].length then phases[phase].length = entry.time end
	end
	for _, use in ipairs(uses) do
		Place({ kind = "cd", spellID = use.spellID, who = use.name, talents = {} }, use.phase, use.time)
	end
	for _, event in ipairs(events) do
		Place({ kind = "event", event = event.event, who = "all" }, event.phase, event.time)
	end
	ns.SyncLength(timeline)
	return timeline, uses
end
