-- Everybody's deaths in the latest boss pull, for looking through after it. This file reads;
-- the judgement and the words are those of your own deaths (Deaths.lua).
--
-- When the pull is over the game's damage meter tells who died, when, and the number of
-- each death's recap, which gives the hits. All of it is read right after the pull and
-- kept: the next fight takes the meter's place.
--
-- What the game does not tell is which defensives another player had left. So each player's
-- addon sends its own after the pull, for every death (addon messages are blocked during
-- it). A player without the addon has none to show.
--
-- Message to the addon: PULL_DEATHS(pull) when more of the latest pull has been read.
-- Message to the group: D:<encounterID>:<which of your deaths in the pull>:<defensives>
local _, ns = ...

local PullDeaths = {}
ns.PullDeaths = PullDeaths

local TRIES = { 0.3, 1, 3, 8 } -- seconds after the pull: all may not be there at once
local SEND_AFTER = 1 -- seconds: when a defensive is back is told a moment after the death
local SEND_WITHIN = 60 -- seconds: later than this nobody looks at the pull any more
local LONGEST = 220 -- characters of defensives in a message
local MOST = 40 -- defensives taken from a message
local ARRIVED = 5 -- seconds after the pull: what has not come by then is not waited for

local reading -- the pull that is being read; nil when all is read, or a new fight has begun
local sent = {} -- [my death] = true
local received = {} -- [player] = { [which death] = defensives } of the pull `receivedFor`
local receivedFor -- its encounterID
local heard = {} -- [player] = true: has the addon (a message from it has come)
local endedAt = -math.huge -- when the latest pull ended

local STATES = { ready = "r", cooldown = "c", unknown = "u" }
local LETTERS = { r = "ready", c = "cooldown", u = "unknown" }

--------------------------------------------------------------------------------
-- The defensives, sent and received
--

local function Number(value)
	return value < 10 and string.format("%.1f", value) or string.format("%.0f", math.min(value, 999))
end

--- The defensives as text: "45438r12,-5512cb30a4": the spell (an item is negative) and its
--- state, for how long it had been ready; or b = seconds until it was back, a = seconds
--- since it was used, x = used in this fight.
function PullDeaths.Encode(defensives)
	local parts, length = {}, 0
	for _, def in ipairs(defensives) do
		local text = def.id .. STATES[def.state] .. (def.state == "ready" and def.readyFor and Number(def.readyFor) or "")
		if def.state == "cooldown" then
			text = text .. (def.backIn and "b" .. Number(def.backIn) or "") .. (def.usedAgo and "a" .. Number(def.usedAgo) or "")
				.. (def.used and "x" or "")
		end
		length = length + #text + 1
		if length > LONGEST then break end
		table.insert(parts, text)
	end
	return table.concat(parts, ",")
end

--- The other way round. What makes no sense is left out.
function PullDeaths.Decode(text)
	local list = {}
	for part in text:gmatch("[^,]+") do
		local id, letter, rest = part:match("^(%-?%d+)([rcu])([%d%.bax]*)$")
		id = tonumber(id)
		if id and id ~= 0 and id ~= -1 and math.abs(id) < 2 ^ 31 and #list < MOST then
			table.insert(list, {
				id = id, state = LETTERS[letter],
				readyFor = letter == "r" and tonumber(rest:match("^[%d%.]+")) or nil,
				backIn = tonumber(rest:match("b([%d%.]+)")), usedAgo = tonumber(rest:match("a([%d%.]+)")),
				used = rest:find("x", 1, true) and true or nil,
			})
		end
	end
	return list
end

--- What a player is known by here: the game's id for them, else the name.
local function Key(name)
	return ns.Deaths.Ask("string", UnitGUID, name) or Ambiguate(name, "none")
end

--- Your own deaths in a pull, the first one first.
local function MyDeaths(pullID)
	local mine = {}
	for _, death in ipairs(ns.Deaths.Log()) do
		if death.pull == pullID then table.insert(mine, 1, death) end
	end
	return mine
end

--- Tell the group which defensives you had, for each of your deaths in the pull.
local function SendMine(pullID)
	for i, death in ipairs(MyDeaths(pullID)) do
		if death.encounterID and not sent[death] then
			sent[death] = true
			ns.Comms.Tell(("D:%d:%d:%s"):format(death.encounterID, i, PullDeaths.Encode(death.defensives)), SEND_WITHIN)
		end
	end
end

--- Give the deaths of the latest pull the defensives that have come. True when any did.
local function Fill(pull)
	local new, count = false, {}
	for _, death in ipairs(pull.deaths) do
		local key = death.guid or death.name
		count[key] = (count[key] or 0) + 1
		local lists = receivedFor == pull.encounterID and (received[death.guid] or received[death.name])
		local list = lists and lists[count[key]]
		if list and not death.me and death.defensives ~= list then death.defensives, new = list, true end
	end
	return new
end

--- Any message from another player's addon: that player has it.
function PullDeaths.Heard(sender)
	heard[Key(Ambiguate(sender, "none"))] = true
end

--- Are the defensives of this death on their way? Only when the player is known to have the
--- addon, and in the first seconds after the pull.
function PullDeaths.OnTheWay(death)
	return not death.me and not death.defensives and GetTime() - endedAt < ARRIVED
		and (heard[death.guid] or heard[death.name]) and death.pull ~= nil and death.pull == (PullDeaths.Latest() or {}).id or false
end

--- A defensives message from another player's addon (Comms.lua).
function PullDeaths.OnReport(rest, sender)
	local encounterID, which, text = rest:match("^(%d+):(%d+):(.*)$")
	encounterID, which = tonumber(encounterID), tonumber(which)
	if not encounterID or which < 1 or which > 20 then return end
	local latest = ns.Deaths.Saved().pull
	if not latest or latest.encounterID ~= encounterID then return end
	if receivedFor ~= encounterID then received, receivedFor = {}, encounterID end
	local key = Key(Ambiguate(sender, "none"))
	received[key] = received[key] or {}
	received[key][which] = PullDeaths.Decode(text)
	local pull = PullDeaths.Latest()
	if pull and Fill(pull) then ns:Send("PULL_DEATHS", pull) end
end

--------------------------------------------------------------------------------
-- Reading the pull
--

--- The rows of the meter's list, or nil when it cannot be read.
local function Rows(kind)
	local D = ns.Deaths
	local session = C_DamageMeter and D.Ask("table", C_DamageMeter.GetCombatSessionFromType, Enum.DamageMeterSessionType.Current, kind)
	return session and D.Plain(session.combatSources, "table") or nil
end

--- A hunter who feigned death can be in the list: the last hit left them alive.
local function Feigned(death)
	local last = death.hits[1]
	return death.class == "HUNTER" and death.state == "full" and last ~= nil and last.hp ~= nil and last.amount ~= nil
		and (last.overkill or 0) <= 0 and last.hp > last.amount
end

--- Everybody's deaths, the first one first, and whether nothing is missing; nil when the
--- list or a name in it cannot be read. `known` = [number] deaths read in full before.
local function ReadDeaths(pull, known)
	local D = ns.Deaths
	local rows = Rows(Enum.DamageMeterType.Deaths)
	if not rows then return nil end
	local deaths, whole = {}, true
	for _, row in ipairs(rows) do
		local id = D.Plain(row.deathRecapID, "number")
		if id and id > 0 and row.sourceCreatureID == nil then
			local name = D.Plain(row.name, "string")
			local at = D.Plain(row.deathTimeSeconds, "number")
			if not name or not at then return nil end
			local death = known[id]
			if not death then
				local me = D.Plain(row.isLocalPlayer, "boolean") or false
				name = Ambiguate(name, "none")
				death = {
					name = name, player = not me and ns.Notes.ShortName(name) or nil, me = me or nil,
					guid = D.Plain(row.sourceGUID, "string"), class = D.Plain(row.classFilename, "string"),
					recapID = id, pull = pull.id, into = at >= 0 and at or nil, over = true, state = "none", hits = {},
					boss = pull.boss, number = pull.number, difficultyID = pull.difficultyID,
				}
			end
			if death.state ~= "full" then
				death.hits, death.maxHealth, death.state = D.ReadRecap(id)
				whole = whole and death.state == "full"
			end
			if not Feigned(death) then table.insert(deaths, death) end
		end
	end
	-- (The numbers go up with each death.)
	table.sort(deaths, function(a, b) return a.recapID < b.recapID end)
	return deaths, whole
end

--- [player] = the avoidable damage taken in the pull, by id and by name; nil when it cannot
--- be read. Whoever is not in the list took none.
local function ReadAvoidable()
	local D = ns.Deaths
	local rows = Rows(Enum.DamageMeterType.AvoidableDamageTaken)
	if not rows then return nil end
	local taken = {}
	for _, row in ipairs(rows) do
		local amount, name = D.Plain(row.totalAmount, "number"), D.Plain(row.name, "string")
		if not amount then return nil end
		local guid = D.Plain(row.sourceGUID, "string")
		if guid then taken[guid] = amount end
		if name then taken[Ambiguate(name, "none")] = amount end
		if row.isLocalPlayer then taken.me = amount end
	end
	return taken
end

--- Read what can be read of the pull that has ended. `last`: the last look, when all of it
--- is there by then. (Until then somebody may still fall with the boss.)
local function Read(last)
	local pull = reading
	if not pull then return end
	local before = pull.looks
	local known = {}
	for _, death in ipairs(pull.deaths) do known[death.recapID] = death end
	local ok, deaths, whole = pcall(ReadDeaths, pull, known)
	if not (ok and deaths) then return end
	pull.deaths, pull.read = deaths, true
	local okTaken, taken = pcall(ReadAvoidable)
	taken = okTaken and taken or nil
	local mine = {}
	for _, death in ipairs(MyDeaths(pull.id)) do
		if death.recapID then mine[death.recapID] = death end
	end
	for i, death in ipairs(deaths) do
		local avoidable = taken and (death.me and taken.me or taken[death.guid or 0] or taken[death.name] or 0)
		death.meter = { before = i - 1, avoidable = avoidable or nil }
		if death.me and mine[death.recapID] then death.defensives = mine[death.recapID].defensives end
	end
	local new = Fill(pull)
	ns.Deaths.Saved().everyone = pull
	if last and whole and taken then reading = nil end
	pull.looks = #deaths .. (taken and "t" or "") -- (what this look gave, to tell only of news)
	for _, death in ipairs(deaths) do pull.looks = pull.looks .. " " .. death.state end
	if new or pull.looks ~= before then ns:Send("PULL_DEATHS", pull) end
end

--- The latest boss pull whose deaths could be read: { boss, number, encounterID,
--- difficultyID, length = seconds, killed = true for a kill, at = when it ended, deaths = the first one first }, or
--- nil. A death is as in Deaths.lua, with name, class, me = true for your own, and player =
--- the name in the words for somebody else's; defensives = nil when they are not known.
function PullDeaths.Latest()
	return ns.Deaths.Saved().everyone
end

--- A made-up pull to look at (Preferences, "Show an example"): one player without the addon,
--- and your own death as in the other example.
function PullDeaths.Example()
	local STING, CRY, WAVES, FULL = 1303414, 1305650, 1292403, 1020000
	local STONE, READY = -5512, 100
	local function Hit(ago, spellID, amount, hp, overkill)
		return { ago = ago, spellID = spellID, amount = amount, hp = hp, overkill = overkill or -1, avoidable = spellID == WAVES and "list" or nil }
	end
	local function Ready(id, seconds) return { id = id, state = "ready", readyFor = seconds or READY } end
	local function Back(id, seconds) return { id = id, state = "cooldown", backIn = seconds } end
	local bled = {}
	for i = 1, 8 do bled[i] = Hit((i - 1) * 1.1, CRY, 125000, 98000 + (i - 1) * 125000, i == 1 and 27000 or nil) end
	local mine = ns.Deaths.Example()
	mine.me, mine.name = true, ns.PlayerName()
	mine.class = select(2, UnitClass("player"))
	local deaths = {
		{ name = "Quillon", class = "ROGUE", into = 42, taken = 1200000,
			hits = { Hit(0, WAVES, 406000, 262000, 144000), Hit(2.4, WAVES, 406000, 668000), Hit(3.9, CRY, 352000, FULL) },
			defensives = { Back(31224, 48), Ready(5277), { id = 1966, state = "cooldown", usedAgo = 4 }, Ready(STONE) } },
		{ name = "Thornwick", class = "HUNTER", into = 117, taken = 840000,
			hits = { Hit(0, WAVES, 210000, 176000, 34000), Hit(2, WAVES, 210000, 386000), Hit(4.1, WAVES, 210000, 596000), Hit(6.2, WAVES, 210000, 806000) } },
		{ name = "Hexley", class = "WARLOCK", into = 151, taken = 0, hits = bled,
			defensives = { Ready(108416), Ready(104773), { id = STONE, state = "cooldown", used = true } } },
		mine,
		{ name = "Nyxandra", class = "PRIEST", into = 242, taken = 0,
			hits = { Hit(0, STING, 604000, 463000, 141000), Hit(0.7, STING, 497000, 960000), Hit(3, CRY, 60000, FULL) },
			defensives = { Ready(19236), Back(47585, 72), Ready(STONE) } },
	}
	for i, death in ipairs(deaths) do
		if death ~= mine then
			death.player, death.boss, death.number, death.over, death.state, death.maxHealth = death.name, mine.boss, mine.number, true, "full", FULL
		end
		death.meter = { before = i - 1, avoidable = death.taken or mine.meter.avoidable }
	end
	return { example = true, boss = mine.boss, number = mine.number, length = 348, killed = true, deaths = deaths }
end

--------------------------------------------------------------------------------

ns:OnInit(function()
	ns:On("ENCOUNTER_START", function()
		reading = nil
		received, receivedFor = {}, nil
	end)
	-- Another fight: the meter is about that one now.
	ns:On("PLAYER_REGEN_DISABLED", function() reading = nil end)
	ns:On("ENCOUNTER_END", function(_, _, _, _, success)
		endedAt = GetTime()
		local pull = ns.Deaths.Saved().pull
		if not (pull and pull.encounterID) then return end
		reading = {
			id = pull.id, boss = pull.boss, number = pull.number, encounterID = pull.encounterID, difficultyID = pull.difficultyID,
			length = pull.startedAt and GetTime() - pull.startedAt or nil, at = GetServerTime(), deaths = {},
			killed = success == 1 or nil,
		}
		local this = reading
		Read()
		C_Timer.After(ARRIVED + 0.1, function()
			if PullDeaths.Latest() == this then ns:Send("PULL_DEATHS", this) end -- (waited long enough)
		end)
		for _, seconds in ipairs(TRIES) do
			C_Timer.After(seconds, function() if reading == this then Read(seconds == TRIES[#TRIES]) end end)
		end
	end)
	ns:On("PLAYER_REGEN_ENABLED", function() Read() end)
	ns:On("ADDON_RESTRICTION_STATE_CHANGED", function() Read() end)
	ns:Listen("DEATH_PULL_OVER", function(death)
		C_Timer.After(SEND_AFTER, function() SendMine(death.pull) end)
	end)
end)
