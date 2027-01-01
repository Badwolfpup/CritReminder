-- Your deaths: what killed you, whether it could be avoided and which defensives you had
-- left. This file reads and judges; DeathWindow.lua draws.
--
-- The hits come from the game's own death recap (C_DeathRecap: the last ten hits, no
-- healing). In game (2026-12-27, a Heroic boss) all of it could be read at once, the boss
-- alive. Should the game hide some of it, the death is read again when the pull is over.
-- The defensives are looked at while you fight, since nothing tells afterwards what was
-- ready.
--
-- Messages: DEATH(death) when you die, DEATH_UPDATED(death) when more of it could be read,
-- DEATH_PULL_OVER(death) once, when the pull you died in is over.
local _, ns = ...

local Deaths = {}
ns.Deaths = Deaths

local KEEP = 20 -- deaths kept per character
local POLL = 0.25 -- seconds between two looks at the defensives in combat
local RETRIES = { 0.3, 1, 3 } -- the recap can come a moment after the death
local STALE = 60 -- seconds: a recap this much older than the death is of another death

local BIG_HIT = 0.4 -- of your full health: one big hit
local BIG_WITHIN = 3 -- seconds: a big hit this close before the death is what killed you
local NEAR_FULL = 0.9
local LOW = 0.5 -- of your full health: from here on you were bleeding out

-- How long a defensive could have been used for it to be fair to say so (seconds).
Deaths.ENOUGH = 2 -- "you had ... seconds to use"
Deaths.QUICK = 1 -- "if you had been really quick"; less than this: no time to react

local HEALTHSTONE = -5512
local HEALTHSTONE_SPELL = 6262
-- The spells of the health potions (12.1.7, from the game's spell table): only these
-- potions are a way to stay alive.
local HEALTH_POTIONS = {
	[1230866] = true, [1234768] = true, -- Silvermoon Health Potion
	[1289744] = true, [1295247] = true, -- Concentrated Silvermoon Health Potion
	[1262857] = true, -- Potent Healing Potion
	[1238009] = true, [1238010] = true, -- Invigorating Healing Potion
	[1251230] = true, -- Healing Potion
}

local NEW_EVENING = 6 * 3600 -- seconds without a pull of the boss: the pulls are counted from 1
local JUST_ENDED = 3 -- seconds: a death this soon after the pull's end belongs to it

local character -- key of the saved deaths; nil until the game says who you are
local deadAtEntry = false -- logged in (or came through a loading screen) dead
local inBoss = false
local endedAt = -math.huge -- when the latest pull ended
local lookedAt = -math.huge -- the last look at the defensives
local unread = {} -- deaths of this session whose hits are not all read, oldest first
local since = {} -- [defensive] = GetTime() from which it has been ready (0 = since before the fight)
local watched -- the defensives looked at: listed anew when a fight begins, and at a death
local atStart = {} -- [defensive] = its state when the fight began
local states = {} -- [defensive] = "ready" / "cooldown" / "unknown" at the last look

--------------------------------------------------------------------------------
-- Reading the game
--

--- The value when it can be read and is of the kind, or nil.
local function Plain(value, kind)
	if issecretvalue(value) or type(value) ~= kind then return nil end
	return value
end

--- What the game answers, or nil (an error, no such function, or a hidden value).
local function Ask(kind, fn, ...)
	if not fn then return nil end
	local ok, value = pcall(fn, ...)
	return ok and Plain(value, kind) or nil
end
Deaths.Plain, Deaths.Ask = Plain, Ask

--- The game's number for your latest death, out of its damage meter; nil when unknown.
--- (It is the only thing of the meter that can be read in combat.)
function Deaths.NewestRecapID()
	if not (C_DamageMeter and C_DamageMeter.GetCombatSessionFromType) then return nil end
	local newest
	pcall(function()
		for _, kind in ipairs({ Enum.DamageMeterSessionType.Current, Enum.DamageMeterSessionType.Overall }) do
			local session = Ask("table", C_DamageMeter.GetCombatSessionFromType, kind, Enum.DamageMeterType.Deaths)
			for _, source in ipairs(session and Plain(session.combatSources, "table") or {}) do
				local id = Plain(source.deathRecapID, "number")
				if Plain(source.isLocalPlayer, "boolean") and id and id > (newest or 0) then newest = id end
			end
		end
	end)
	return newest
end

--- What to call the hit: true / false from the user's list, else the game's own mark.
--- Returns "list", "game" or nil.
local function AvoidableMark(spellID, marked)
	local decided = spellID and ns.AvoidableData[spellID]
	if decided ~= nil then return decided and "list" or nil end
	return marked and "game" or nil
end

--- One hit, and whether nothing the judgement needs was hidden.
local function ReadHit(event)
	local whole = true
	local function Need(key, kind)
		if issecretvalue(event[key]) then whole = false end
		return Plain(event[key], kind)
	end
	local kind = Need("event", "string")
	local hit = {
		at = Need("timestamp", "number"),
		amount = Need("amount", "number"),
		overkill = Need("overkill", "number"),
		absorbed = Plain(event.absorbed, "number"),
		hp = Need("currentHP", "number"), -- (before the hit; seen in game)
		name = Plain(event.spellName, "string"),
		spellID = Need("spellId", "number"),
	}
	if kind == "ENVIRONMENTAL_DAMAGE" then
		hit.environment = (Plain(event.environmentalType, "string") or "UNKNOWN"):upper()
		hit.spellID = nil
	elseif kind == "SWING_DAMAGE" then
		hit.melee, hit.spellID = true, nil
	end
	if not Plain(event.hideCaster, "boolean") then hit.source = Plain(event.sourceName, "string") end
	hit.avoidable = AvoidableMark(hit.spellID, Need("avoidable", "boolean"))
	return hit, whole
end

--- The recap: hits (newest first, `ago` = seconds before the death), your full health, and
--- "full" / "partial" (some of it hidden) / "hidden" / "none" (no recap).
function Deaths.ReadRecap(recapID)
	local events = C_DeathRecap and Ask("table", C_DeathRecap.GetRecapEvents, recapID)
	if not events then
		return {}, nil, C_DeathRecap and Ask("boolean", C_DeathRecap.HasRecapEvents, recapID) and "hidden" or "none"
	end
	local hits, whole = {}, 0
	local ok = pcall(function()
		for _, event in ipairs(events) do
			local hit, all = ReadHit(event)
			table.insert(hits, hit)
			if all then whole = whole + 1 end
		end
	end)
	if not ok then return {}, nil, "hidden" end
	if #hits == 0 then return hits, nil, "none" end
	local maxHealth = Ask("number", C_DeathRecap.GetRecapMaxHealth, recapID)
	if maxHealth and maxHealth <= 0 then maxHealth = nil end
	local died = hits[1].at
	for _, hit in ipairs(hits) do
		if died and hit.at then hit.ago = math.max(0, died - hit.at) end
	end
	local state = "partial"
	if whole == #hits then
		state = "full"
	elseif not (hits[1].amount or hits[1].name or hits[1].spellID or hits[1].environment) then
		state = "hidden"
	end
	return hits, maxHealth, state
end

--- "ready", "cooldown", "unknown", or nil for something you do not have.
local function DefensiveState(id)
	local itemID = ns.DefItem(id)
	if itemID then
		local state = ns.ItemState(itemID)
		if state ~= "none" then return state end
		return atStart[id] and "cooldown" or nil -- (the last one was used in this fight)
	end
	if not IsPlayerSpell(id) then return nil end
	local running = ns.Tracker.IsOnCooldown(id)
	if running == nil then return "unknown" end
	return running and "cooldown" or "ready"
end

--- The health potion in your bags (one of them: they share their cooldown), or nil.
local function HealthPotion()
	local found
	pcall(function()
		for _, id in ipairs(ns.DefensiveItems()) do
			local _, spellID = C_Item.GetItemSpell(ns.DefItem(id))
			if not found and HEALTH_POTIONS[spellID] then found = id end
		end
	end)
	return found
end

--- Your defensives (the lists on the Cooldowns tab, big ones first), the healthstone and
--- a health potion. A tank's lists start empty: with no spell on them it is every defensive
--- the character has, or the window would say that there was nothing left to use.
local function DefensiveIDs()
	local ids, seen, potion = {}, {}, false
	local function Add(id)
		if id and not seen[id] then
			seen[id] = true
			table.insert(ids, id)
			local item = ns.DefItem(id)
			potion = potion or (item ~= nil and not ns.HEALTHSTONES[item])
		end
	end
	local spells = false
	for _, category in ipairs(ns.DEF_CATEGORIES) do
		for _, id in ipairs(ns.DefPriority(category)) do
			Add(id)
			spells = spells or not ns.DefItem(id)
		end
	end
	if not spells and ns.IsTankSpec() then
		local all = ns.SortedDefensives()
		for _, category in ipairs(ns.DEF_CATEGORIES) do
			for _, id in ipairs(all[category]) do Add(id) end
		end
	end
	Add(HEALTHSTONE)
	if not potion then Add(HealthPotion()) end
	return ids
end

--- Look at every defensive. `first`: the fight begins, so what is ready has been so for long.
local function Look(first)
	local now = GetTime()
	if first or not watched then watched = DefensiveIDs() end
	for _, id in ipairs(watched) do
		local state = DefensiveState(id)
		if state ~= "ready" then
			since[id] = nil
		elseif not since[id] then
			since[id] = first and 0 or now
		end
		states[id] = state
		if first then atStart[id] = state end
	end
	lookedAt = now
end

--- Seconds until a defensive on cooldown is back, or nil when the game does not say.
local function BackIn(id)
	local item = ns.DefItem(id)
	local ok, left = pcall(function()
		local start, duration
		if item then
			start, duration = C_Container.GetItemCooldown(item)
		else
			local info = C_Spell.GetSpellCooldown(id)
			start, duration = info.startTime, info.duration
		end
		start, duration = Plain(start, "number"), Plain(duration, "number")
		if start and duration and start > 0 and duration > 1.5 then return start + duration - GetTime() end
		local timer = not item and C_Spell.GetSpellCooldownDuration(id)
		return timer and Plain(timer:GetRemainingDuration(), "number") or nil
	end)
	if ok and left and left > 0 then return left end
	local length, cast = not item and ns.Tracker.Length(id), ns.Tracker.LastCast(id)
	return length and cast and cast + length > GetTime() and cast + length - GetTime() or nil
end

--- The defensives at this moment: { id, state, readyFor = seconds, usedAgo = seconds,
--- used = it was ready when the fight began and is not now, backIn = seconds }.
local function Defensives()
	if GetTime() - lookedAt > JUST_ENDED then -- (nothing was looked at since the last fight)
		wipe(since)
		wipe(atStart)
	end
	Look(next(since) == nil)
	local list, now = {}, GetTime()
	for _, id in ipairs(watched) do
		if states[id] then
			local cast = not ns.DefItem(id) and ns.Tracker.LastCast(id) or nil
			table.insert(list, {
				id = id, state = states[id],
				readyFor = since[id] and now - since[id] or nil,
				usedAgo = cast and now - cast or nil,
				used = states[id] == "cooldown" and atStart[id] == "ready" or nil,
				backIn = states[id] == "cooldown" and BackIn(id) or nil,
			})
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- What kind of death it was
--

local function Percent(part, whole)
	return math.floor(part / whole * 100 + 0.5)
end

--- Health lost to a hit: what went beyond your last health is not counted.
local function Lost(hit)
	return math.max(0, (hit.amount or 0) - math.max(0, hit.overkill or 0))
end

--- Seconds before the death from which your health never again was above `level`: how long
--- you had been in danger, and the hit that began it. Hits from `from` (1 = the killing one) and older. nil when your
--- health was above it right up to that hit.
local function InDangerSince(hits, from, level)
	local danger, first
	for i = from, #hits do
		local hit = hits[i]
		if not hit.hp or not hit.ago or hit.hp > level then break end -- (hp: before the hit)
		local older = hits[i + 1]
		if not (older and older.hp and older.ago) then break end
		if older.hp - Lost(older) > level then break end
		danger, first = older.ago, older
	end
	return danger, first
end

--- The hit that killed you, when it was one big one: the killing blow, or one right before
--- it that took more than everything around it.
local function BigHit(hits, maxHealth)
	local best, total = nil, 0
	for i, hit in ipairs(hits) do
		if hit.ago and hit.ago <= BIG_WITHIN then
			total = total + (hit.amount or 0)
			if hit.amount and hit.amount >= BIG_HIT * maxHealth and (not best or hit.amount > hits[best].amount) then best = i end
		end
	end
	return best and hits[best].amount >= total / 2 and best or nil
end

--- Judge a death. Returns { kind, hit, by, avoidable, danger, ready, hand, enough, count }:
---   kind    "hidden" (the game keeps the hits until the pull is over), "unknown" (it never
---           said), "environment", "avoidable", "big", "slow", or "plain" (the hit is known,
---           but too little of the rest to say more)
---   hit     the hit to name
---   by      avoidable: "list" (the user's own list) or "game" (the game's mark)
---   times, lost  avoidable: how often that ability hit you, and the health it took in all
---   avoidable  { hit = the worst, lost, by = "list" / "game" / "both" } of
---           the avoidable damage from other abilities, if any
---   danger  seconds you had to act in: before the hit (big), while bleeding out (slow), or
---           from the first hit of the ability to the last (avoidable)
---   longer  slow: it had gone on for longer than that, further back than the hits go
---   from    big: the hit those seconds are counted from
---   less    big: how much less damage (percent) you would have lived through
---   ready   the defensives that were ready: { id, hand = seconds it could have been used }
---   hand    the most seconds one of them could have been used, nil when nothing can be said
---   enough  "time" / "quick" / "none" for that one; count = how many had as much
function Deaths.Judge(death)
	local hits, maxHealth = death.hits or {}, death.maxHealth
	local result = { ready = {} }
	local kill, whole = hits[1], death.state == "full"
	local before = 0 -- the hit's own seconds before the death: a defensive had to come earlier

	if not kill or death.state == "hidden" then
		result.kind = death.over and "unknown" or "hidden"
	elseif kill.environment then
		result.kind, result.hit = "environment", kill
	else
		local big = whole and maxHealth and BigHit(hits, maxHealth)
		if kill.avoidable then
			result.kind, result.hit, result.by = "avoidable", kill, kill.avoidable
		elseif big then
			result.kind, result.hit = "big", hits[big]
			before = hits[big].ago
			-- What killed you, from the big hit on: below that, it was enough to kill you.
			local deadly = 0
			for i = 1, big do deadly = deadly + (hits[i].amount or 0) end
			-- (What kills from full health too gave no warning by your health.)
			if deadly < NEAR_FULL * maxHealth then
				local danger, from = InDangerSince(hits, big, deadly)
				result.danger, result.from = danger and danger - before or nil, from
			end
			if big == 1 and (kill.overkill or 0) > 0 then result.less = math.ceil(kill.overkill / kill.amount * 100) end
		elseif whole and maxHealth and kill.amount then
			result.kind, result.hit = "slow", kill
			local danger, first = InDangerSince(hits, 1, LOW * maxHealth)
			result.danger = danger or 0
			-- Below half already before the oldest hit there is: it had gone on for longer.
			result.longer = danger ~= nil and first == hits[#hits] and first.hp <= LOW * maxHealth
		else
			result.kind, result.hit = "plain", kill
		end
		for _, hit in ipairs(hits) do
			if result.kind == "avoidable" and hit.spellID == kill.spellID then
				-- The same ability again (a pool one stands in): told as one.
				result.times, result.lost = (result.times or 0) + 1, (result.lost or 0) + Lost(hit)
				if result.times > 1 then result.danger = hit.ago end
			elseif hit.avoidable and hit ~= result.hit and Lost(hit) > 0 then
				local other = result.avoidable or { lost = 0, by = hit.avoidable }
				result.avoidable = other
				if not other.hit or Lost(hit) > Lost(other.hit) then other.hit = hit end
				if hit.spellID ~= other.hit.spellID then other.many = true end
				if hit.avoidable ~= other.by then other.by = "both" end
				other.lost = other.lost + Lost(hit)
			end
		end
	end

	for _, def in ipairs(death.defensives or {}) do
		local readyFor = def.readyFor and def.readyFor - before
		if def.state == "ready" and (not readyFor or readyFor > 0) then
			local hand = result.danger
			if hand and readyFor then hand = math.min(hand, readyFor) end
			table.insert(result.ready, { id = def.id, hand = hand })
			if hand then result.hand = math.max(result.hand or 0, hand) end
		end
	end
	if result.hand then
		local limit = result.hand >= Deaths.ENOUGH and Deaths.ENOUGH or result.hand >= Deaths.QUICK and Deaths.QUICK or 0
		result.enough = limit == Deaths.ENOUGH and "time" or limit == Deaths.QUICK and "quick" or "none"
		result.count = 0
		for _, def in ipairs(result.ready) do
			if def.hand and def.hand >= limit then result.count = result.count + 1 end
		end
	end
	return result
end

--------------------------------------------------------------------------------
-- The words
--
-- Another player's death (death.player = the name) is told without "you", and without he
-- or she: {name} is the player. Without the addon the player's defensives are not known
-- (death.defensives = nil), and nothing is said of them.

--- The sentence said to you, or the one about another player.
local function Say(death, yours, theirs)
	if not death.player then return yours end
	return (theirs:gsub("{name}", function() return death.player end))
end

local ENVIRONMENT = {
	FALLING = "died from falling",
	DROWNING = "drowned",
	FATIGUE = "died from fatigue",
	FIRE = "burned to death",
	LAVA = "died in lava",
	SLIME = "died in slime",
}

-- Who says that it is avoidable (the user, 2026-12-27: always say whether it is the
-- addon's own list or the game).
local AVOIDABLE_BY = {
	list = "It is on Crit Reminder's own list of avoidable damage.",
	game = "The game marks it as avoidable.",
	both = "It is on Crit Reminder's own list, or marked by the game.",
}

--- What to call a hit: "Caustic Waves", "a melee hit from Ula'tek".
function Deaths.HitName(hit)
	if hit.melee then return hit.source and "a melee hit from " .. hit.source or "a melee hit" end
	return hit.name or (hit.spellID and C_Spell.GetSpellName(hit.spellID)) or "an unknown hit"
end

--- 812345 -> "812K", 1234567 -> "1.2M".
function Deaths.Short(amount)
	if amount >= 999500 then return string.format("%.1fM", amount / 1000000) end
	return amount >= 1000 and string.format("%.0fK", amount / 1000) or string.format("%.0f", amount)
end

local function Count(count)
	return count == 1 and "1 defensive" or count .. " defensives"
end

--- "Ice Block", "Ice Block and Alter Time", "Ice Block, Alter Time and Mirror Image".
local function Names(list)
	local names = {}
	for i, id in ipairs(list) do
		local _, name = ns.DefDisplay(id)
		names[i] = tostring(name)
	end
	local last = table.remove(names)
	return #names > 0 and table.concat(names, ", ") .. " and " .. last or last
end

--- What follows the seconds: enough of them, only just, or too few.
local function Reaction(seconds, time, quick)
	if seconds >= Deaths.ENOUGH then return time end
	return seconds >= Deaths.QUICK and quick or "Too short to react to."
end

--- When the defensives are not known: hidden from you, or another player's who does not
--- have the addon.
local function Unread(death)
	return death.player and "" or "Your defensives could not be read."
end

--- What a big hit left you time for.
local function BigSay(death, v, left)
	local hit = v.hit
	local less = v.less and v.less .. "% less damage would have saved " .. Say(death, "you", "{name}") or nil
	if not v.danger then
		local say = left
		if #v.ready > 0 and hit.hp and hit.hp >= LOW * death.maxHealth then
			say = Say(death, "You were at ", "At ") .. Percent(hit.hp, death.maxHealth) .. "% health, so a defensive had to be up before the hit. "
				.. Say(death, "You had " .. #v.ready .. " ready.", #v.ready .. (#v.ready == 1 and " was" or " were") .. " ready.")
		end
		return say and (less and say .. " " .. less .. "." or say) or less and less .. "."
	end
	local again = v.from.spellID and v.from.spellID == hit.spellID
	local say = again and "between the two hits of " .. Deaths.HitName(hit) .. ". "
		or Say(death, "from when your health was low enough for this hit to kill you. ", "from when health was low enough for this hit to kill {name}. ")
	if #v.ready == 0 then
		return say .. (left or Unread(death)) .. (less and " " .. less .. "." or "")
	end
	if v.enough == "none" and v.danger >= Deaths.QUICK then
		return say .. Say(death, "Your", "The") .. " defensives came back too late to be used."
	end
	return say .. Reaction(v.hand, Say(death, "You had", "There was") .. " time to use a defensive" .. (less and ", and " .. less or "") .. ".",
		Say(death, "If you had been really quick, you could have used a defensive.", "Only just enough time to use a defensive."))
end

--- The defensives while you bled out.
local function SlowSay(death, v, left)
	local under = v.danger > 0 and (v.longer and "or more below half health. " or "below half health. ") 
		or Say(death, "Your health", "Health") .. " was above half until the last hits. "
	if #v.ready == 0 then return under .. (left or Unread(death)) end
	if v.enough == "none" then
		return under .. (v.danger >= Deaths.QUICK and Say(death, "Your", "The") .. " defensives came back too late to be used." or "Too short to react to.")
	end
	local limit, ids = v.enough == "time" and Deaths.ENOUGH or Deaths.QUICK, {}
	for _, def in ipairs(v.ready) do
		if def.hand and def.hand >= limit then table.insert(ids, def.id) end
	end
	local alive = " would have kept " .. Say(death, "you", "{name}") .. " alive a little longer."
	local which = #ids <= 3 and Names(ids) or Count(#ids)
	if v.enough == "quick" then
		return under .. Say(death, "If you had been really quick, ", "With a really quick reaction, ") .. which .. alive
	end
	return under .. which .. (#ids == 1 and " was" or " were") .. " ready and" .. alive
end

--- The death in words: { head, sub, source, also, seconds, say }, each but `head` may be nil:
---   sub      what happened
---   source   avoidable: whose word that is
---   also     avoidable damage beside the hit that is named
---   seconds  the time you had, which `say` goes on from ("4.0 s" "between the two ...")
---   say      what could have been done
--- `verdict` = Deaths.Judge(death).
function Deaths.Words(death, verdict)
	local v = verdict or Deaths.Judge(death)
	local hit, ready, w = v.hit, #v.ready, {}
	local maxHealth = death.maxHealth
	local who, whom = death.player or "You", death.player or "you"
	local function Size(amount) return Deaths.Short(amount) .. ", " .. Percent(amount, maxHealth) .. "% of " .. Say(death, "your", "full") .. " health." end

	-- What there is to say about the defensives, whatever the kind of death.
	local all, unknown = 0, false
	for _, def in ipairs(death.defensives or {}) do
		if def.state == "unknown" then unknown = true end
		all = all + 1
	end
	local left = ready > 0 and Say(death, "You had " .. Count(ready) .. " ready.", Count(ready) .. (ready == 1 and " was" or " were") .. " ready.")
		or all > 0 and not unknown and Say(death, "You had no defensive left.", "No defensive was left.") or nil

	if v.kind == "hidden" then
		w.head, w.sub, w.say = who .. " died", "The game hides the hits while the pull is going. They come here when it is over.", left
	elseif v.kind == "unknown" then
		w.head, w.sub, w.say = who .. " died", "The game did not say what killed " .. whom .. ".", left
	elseif v.kind == "environment" then
		w.head = who .. " " .. (ENVIRONMENT[hit.environment] or "died")
		if hit.amount and maxHealth then w.sub = Say(death, "It hit you for ", "It hit for ") .. Size(hit.amount) end
	elseif v.kind == "avoidable" then
		local name = Deaths.HitName(hit)
		w.head, w.source, w.say = who .. " died from avoidable damage", AVOIDABLE_BY[v.by], left
		if not (hit.amount and maxHealth) then
			w.sub = name .. " killed " .. whom .. "."
		elseif v.times > 1 then
			w.sub = ("%s hit " .. Say(death, "you ", "") .. "%d times: %s"):format(name, v.times, Size(v.lost))
			if v.danger then
				w.seconds = v.danger
				w.say = (v.times == 2 and "between the two hits of " .. name .. ". " or "from the first " .. name .. " to the last. ")
					.. Reaction(v.danger, Say(death, "You had", "There was") .. " time to move away from it.", Say(death, "If you had been really quick, you could have moved away from it.", "Only just enough time to move away from it."))
			end
		else
			w.sub = name .. Say(death, " hit you for ", " hit for ") .. Size(hit.amount)
		end
	elseif v.kind == "big" then
		w.head, w.sub = "One big hit killed " .. whom, Deaths.HitName(hit) .. " hit for " .. Size(hit.amount)
		w.seconds, w.say = v.danger, BigSay(death, v, left)
	elseif v.kind == "slow" then
		local worst, oldest = 0, 0
		for _, h in ipairs(death.hits) do worst, oldest = math.max(worst, h.amount or 0), math.max(oldest, h.ago or 0) end
		w.head = who .. " bled out"
		w.sub = ("%s in %s, none of them above %d%% of " .. Say(death, "your", "full") .. " health."):format(#death.hits == 1 and "1 hit" or #death.hits .. " hits",
			oldest < 1.5 and "a second" or string.format("%.0f seconds", oldest), Percent(worst, maxHealth))
		w.seconds, w.say = v.danger > 0 and v.danger or nil, SlowSay(death, v, left)
	else -- plain
		w.head, w.sub, w.say = who .. " died", Deaths.HitName(hit) .. " killed " .. whom .. ".", left
	end
	if w.sub then w.sub = w.sub:sub(1, 1):upper() .. w.sub:sub(2) end
	local also = v.avoidable
	if also then
		w.also = (v.kind == "avoidable" and "Other avoidable damage: " or v.kind == "slow" and "Some of it was avoidable: "
				or "Avoidable damage before it: ")
			.. (also.many and "mostly " or "") .. Deaths.HitName(also.hit) .. ", " .. Deaths.Short(also.lost) .. ". " .. AVOIDABLE_BY[also.by]
	end
	if w.say then w.say = w.say:gsub("  +", " "):match("^(.-) ?$") end
	return w
end

--- How much of your full health a healthstone gives (0.25), read out of the spell's own
--- text; nil when it cannot be read.
local stoneHeals
local function HealthstoneHeals()
	if not stoneHeals then
		local text = Ask("string", C_Spell.GetSpellDescription, HEALTHSTONE_SPELL)
		local percent = text and tonumber(text:match("(%d+)%s*%%"))
		stoneHeals = percent and percent > 0 and percent <= 100 and percent / 100 or nil
	end
	return stoneHeals
end

--- Would the healthstone have saved you? true / false, nil when that cannot be said: not
--- when you bled out (it only buys time), and not in a pool that ticks on.
local function StoneSaves(death, v, hand)
	local kill = death.hits[1]
	local heals = HealthstoneHeals()
	if not (heals and hand and hand >= Deaths.ENOUGH and death.maxHealth and v.hit == kill) then return nil end
	if not (kill.hp and kill.amount and (kill.overkill or 0) > 0) then return nil end
	if v.kind == "avoidable" and v.times > 1 then
		for i = 2, #death.hits do
			if death.hits[i].spellID == kill.spellID and death.hits[i].ago < Deaths.ENOUGH then return nil end
		end
	elseif v.kind ~= "big" then
		return nil
	end
	return math.min(death.maxHealth, kill.hp + heals * death.maxHealth) > kill.amount
end

--- One defensive in words: its line, and its look: "ready", "saved" (it would have saved
--- you), "cooldown" or "unknown".
function Deaths.DefensiveWords(death, verdict, def)
	if def.state == "unknown" then return "The game does not say", "unknown" end
	if def.state == "ready" then
		if def.id == HEALTHSTONE then
			local hand
			for _, ready in ipairs(verdict.ready) do
				if ready.id == def.id then hand = ready.hand end
			end
			-- (Avoidable: the seconds are those you had to move, as long as it was ready so long.)
			local saves = StoneSaves(death, verdict, hand)
			if saves then return Say(death, "Would have saved you", "Would have saved them"), "saved" end
			if saves == false then return "Ready, not enough alone", "ready" end
		end
		return "Ready", "ready"
	end
	if def.usedAgo and def.usedAgo < 10 then return string.format("Used %.0f s before", def.usedAgo), "cooldown" end
	if def.used and ns.DefItem(def.id) then return "Used this pull", "cooldown" end
	if def.backIn then return "Back in " .. ns.FormatTime(def.backIn), "cooldown" end
	return "On cooldown", "cooldown"
end

--- "1.2M avoidable damage taken. Nobody died before you." or nil.
function Deaths.PullWords(death)
	local meter = death.meter
	if not meter then return nil end
	local parts = {}
	if meter.avoidable then
		table.insert(parts, (meter.avoidable > 0 and Deaths.Short(meter.avoidable) or "No") .. " avoidable damage taken.")
	end
	if meter.before then
		table.insert(parts, (meter.before == 0 and "Nobody" or meter.before == 1 and "1 player" or meter.before .. " players") .. Say(death, " died before you.", " died before {name}."))
	end
	return #parts > 0 and table.concat(parts, " ") or nil
end

--------------------------------------------------------------------------------
-- The saved deaths
--

--- This character's { log = deaths (newest first), pull = the latest pull, everyone = the
--- latest boss pull with everybody's deaths (PullDeaths.lua) }.
local function Saved()
	local key = character or "?"
	local all = ns.db.deaths.characters
	all[key] = all[key] or { log = {} }
	return all[key]
end

function Deaths.Log()
	return Saved().log
end
Deaths.Saved = Saved

--- Another death than one already saved? (Its recap can still be there after a /reload,
--- and for a moment when the game has not made the new one yet.)
local function Fresh(death, hits)
	local at = hits[1] and hits[1].at
	if not at then return true end
	for _, other in ipairs(Deaths.Log()) do
		if other ~= death and other.hits and other.hits[1] and other.hits[1].at == at then return false end
	end
	-- The recap's clock may be the computer's or the realm's.
	return math.min(math.abs(at - death.clock), math.abs(at - death.time)) < STALE
end

--- What the game's damage meter tells of the pull once it is over: the avoidable damage you
--- took, and how many died before you. True when it could be read.
local function ReadMeter(death)
	if not (C_DamageMeter and C_DamageMeter.GetCombatSessionFromType and death.recapID) then return false end
	local function Sources(kind)
		local session = Ask("table", C_DamageMeter.GetCombatSessionFromType, Enum.DamageMeterSessionType.Current, kind)
		return session and Plain(session.combatSources, "table") or {}
	end
	local before, avoidable
	pcall(function()
		local mine, times = nil, {}
		for _, source in ipairs(Sources(Enum.DamageMeterType.Deaths)) do
			local at = Plain(source.deathTimeSeconds, "number")
			if not at then return end
			table.insert(times, at)
			if source.deathRecapID == death.recapID then mine = at end
		end
		if not mine then return end -- (another fight's list)
		before = 0
		for _, at in ipairs(times) do if at < mine then before = before + 1 end end
	end)
	if not before then return false end
	pcall(function()
		local taken = 0 -- (nobody in the list took any)
		for _, source in ipairs(Sources(Enum.DamageMeterType.AvoidableDamageTaken)) do
			if source.isLocalPlayer then taken = Plain(source.totalAmount, "number") end
		end
		avoidable = taken
	end)
	death.meter = { before = before, avoidable = avoidable }
	return avoidable ~= nil
end

--- Read what can be read of a death now. True when that is more than before.
local RANK = { none = 0, hidden = 1, partial = 2, full = 3 }
local function Read(death)
	local newest = death == Deaths.Log()[1]
	if not death.recapID and newest then
		local id = Deaths.NewestRecapID()
		local other = Deaths.Log()[2]
		if id and not (other and other.recapID == id and other.session == death.session) then death.recapID = id end
	end
	if not death.recapID and not newest then return false end -- (without a number the game gives the latest)
	local hits, maxHealth, state = Deaths.ReadRecap(death.recapID)
	if RANK[state] <= RANK[death.state] or not Fresh(death, hits) then return false end
	death.hits, death.maxHealth, death.state = hits, maxHealth, state
	return true
end

--- Read the deaths that are not read in full once more (at a restriction's end, and so on).
local function ReadAgain()
	for i = #unread, 1, -1 do
		local death = unread[i]
		if Read(death) then ns:Send("DEATH_UPDATED", death) end
		if death.state == "full" then table.remove(unread, i) end
	end
end

--- The pull is over: tell when its hits could be read, at the latest within some seconds.
local function TellOver(death)
	local told = false
	local function Try(last)
		if told then return end
		ReadAgain()
		local read = ReadMeter(death)
		if last or (read and death.state == "full") then
			told = true
			ns:Send("DEATH_PULL_OVER", death)
		end
	end
	Try()
	C_Timer.After(RETRIES[2], function() Try() end)
	C_Timer.After(RETRIES[3], function() Try(true) end)
end

local session = {} -- (only its identity: the game's death numbers start over at a login)
local function OnDeath()
	if deadAtEntry then return end -- that death is saved already
	local saved = Saved()
	local pull = saved.pull
	local over = pull and not pull.running and GetTime() - endedAt < JUST_ENDED -- (the last to die ends the pull)
	if not (pull and (pull.running or over)) then
		-- Outside a boss fight a pull is only one to remember when you die in it.
		pull = { id = ns.NewId(), running = true }
		saved.pull = pull
	end
	local death = {
		time = GetServerTime(), clock = time(), pull = pull.id, encounterID = pull.encounterID, boss = pull.boss,
		number = pull.number, difficultyID = pull.difficultyID, into = pull.startedAt and GetTime() - pull.startedAt or nil,
		defensives = Defensives(), hits = {}, state = "none", session = tostring(session),
		over = over or nil,
	}
	table.insert(saved.log, 1, death)
	while #saved.log > KEEP do table.remove(saved.log) end
	table.insert(unread, death)
	Read(death)
	if death.state == "full" then table.remove(unread) end
	ns:Send("DEATH", death)
	local died = GetTime()
	for _, seconds in ipairs(RETRIES) do
		C_Timer.After(seconds, function()
			ReadAgain()
			-- When a defensive is back may be told a moment later than the death.
			local filled = false
			for _, def in ipairs(death.defensives) do
				if def.state == "cooldown" and not def.backIn then
					local left = BackIn(def.id)
					def.backIn = left and left + GetTime() - died or nil
					filled = filled or left ~= nil
				end
			end
			if filled then ns:Send("DEATH_UPDATED", death) end
		end)
	end
	if over then TellOver(death) end
end

local function PullOver()
	local saved = Saved()
	local pull = saved.pull
	if not (pull and pull.running) then return end
	pull.running, endedAt = nil, GetTime()
	local death = saved.log[1]
	if not (death and death.pull == pull.id) then return end
	for _, other in ipairs(saved.log) do
		if other.pull == pull.id then other.over = true end
	end
	TellOver(death)
end

--- The death to open: the latest pull's, or nil when you did not die in it (or never).
--- Also the latest death at all, to go back to.
function Deaths.Latest()
	local saved = Saved()
	local death = saved.log[1]
	if death and saved.pull and death.pull ~= saved.pull.id then return nil, death end
	return death, death
end

--------------------------------------------------------------------------------
-- Opening it: /cr death and the macro
--

--- "Ula'tek, pull 7, 1:23"; nil for a death outside a boss fight. `short`: without the boss.
function Deaths.Where(death, short)
	if not death.boss then return nil end
	local parts = {}
	if not short then parts[1] = death.boss end
	if death.number then table.insert(parts, "pull " .. death.number) end
	if death.into then table.insert(parts, ns.FormatTime(death.into)) end
	return table.concat(parts, ", ")
end

--- /cr death: the latest pull's death, or "You didn't die". `back`: the latest death,
--- whichever pull.
function Deaths.Open(back)
	local death, latest = Deaths.Latest()
	if back then death = latest end
	if death then ns.DeathWindow:Show(death) else ns.DeathWindow:ShowNone(latest) end
end

local MACRO = "CR Death"
local MACRO_TEXT = "/critreminder death" -- (the long name: no other addon has it)

function Deaths.HasMacro()
	return GetMacroIndexByName(MACRO) > 0
end

--- Put the macro on the cursor, to drop on an action bar.
function Deaths.PickupMacro()
	local index = GetMacroIndexByName(MACRO)
	if index > 0 and not InCombatLockdown() then PickupMacro(index) end
end

--- Make the macro, unless it is there. True when it is there now.
function Deaths.CreateMacro()
	if InCombatLockdown() then
		ns.Print("The macro cannot be made in combat. Try again after the fight.")
		return false
	end
	if not Deaths.HasMacro() then
		if GetNumMacros() >= Constants.MacroConsts.MAX_ACCOUNT_MACROS then
			ns.Print("There is no room for another macro. Delete a general macro and try again.")
			return false
		end
		CreateMacro(MACRO, "Ability_Rogue_FeignDeath", MACRO_TEXT, nil)
	end
	if Deaths.HasMacro() then return true end
	ns.Print("The game did not let the macro be made.")
	return false
end

--- A made-up death to look at (Preferences, "Show an example"), with your own defensives.
function Deaths.Example()
	local function Hit(ago, spellID, amount, hp, overkill)
		return { ago = ago, spellID = spellID, amount = amount, hp = hp, overkill = overkill or -1, avoidable = AvoidableMark(spellID) }
	end
	local STING, CRY, WAVES = 1303414, 1305650, 1292403
	local death = {
		example = true, boss = "Ula'tek", number = 7, into = 219, over = true, state = "full", maxHealth = 1020000,
		hits = { Hit(0, STING, 604000, 463000, 141000), Hit(4, STING, 497000, 867000), Hit(5.9, WAVES, 108000, 975000), Hit(8.2, CRY, 45000, 1020000) },
		defensives = Defensives(), meter = { avoidable = 214000, before = 2 },
	}
	return death
end

--------------------------------------------------------------------------------

ns:OnInit(function()
	local frame = CreateFrame("Frame")
	local elapsed = 0
	local function OnUpdate(_, dt)
		elapsed = elapsed + dt
		if elapsed < POLL then return end
		elapsed = 0
		Look()
	end
	local function StartLooking()
		if frame.looking then return end
		frame.looking = true
		wipe(since)
		wipe(states)
		wipe(atStart)
		Look(true)
		frame:SetScript("OnUpdate", OnUpdate)
	end
	local function StopLooking()
		frame.looking = false
		frame:SetScript("OnUpdate", nil)
	end

	ns:On("PLAYER_ENTERING_WORLD", function()
		character = Ask("string", UnitGUID, "player") or character
		deadAtEntry = Ask("boolean", UnitIsDeadOrGhost, "player") or false
		inBoss = IsEncounterInProgress() and true or false
		-- A pull that was running when you logged out is not the one you die in now.
		local pull = Saved().pull
		if pull and not inBoss and not InCombatLockdown() then pull.running = nil end
	end)
	local function Alive()
		if Ask("boolean", UnitIsDeadOrGhost, "player") then return end
		deadAtEntry = false
		if inBoss then StartLooking() end -- resurrected in the fight
	end
	ns:On("PLAYER_ALIVE", Alive)
	ns:On("PLAYER_UNGHOST", Alive)
	ns:On("ENCOUNTER_START", function(encounterID, name, difficultyID)
		inBoss = true
		local boss = ns.GetBoss(encounterID)
		-- The pull's number, counted anew for a boss not pulled for some hours.
		local counts, key, now = Saved().counts or {}, encounterID .. ":" .. difficultyID, GetServerTime()
		Saved().counts = counts
		local count = counts[key]
		count = { n = count and now - count.at < NEW_EVENING and count.n + 1 or 1, at = now }
		counts[key] = count
		Saved().pull = {
			number = count.n,
			id = ns.NewId(), running = true, startedAt = GetTime(),
			encounterID = encounterID, difficultyID = difficultyID, boss = boss and boss.name or Plain(name, "string"),
		}
		StartLooking()
	end)
	ns:On("ENCOUNTER_END", function()
		inBoss = false
		StopLooking()
		PullOver()
	end)
	ns:On("PLAYER_REGEN_DISABLED", StartLooking)
	ns:On("PLAYER_REGEN_ENABLED", function()
		StopLooking()
		-- (Dead in a boss fight you may leave combat while the others fight on.)
		if inBoss then ReadAgain() else PullOver() end
	end)
	ns:On("PLAYER_DEAD", function()
		OnDeath()
		StopLooking()
	end)
	ns:On("ADDON_RESTRICTION_STATE_CHANGED", ReadAgain)
end)
