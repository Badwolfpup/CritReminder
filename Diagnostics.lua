-- Diagnostics: in-game experiments to learn what Midnight allows.
--   /cr spelltest       - log your own casts and whether spell IDs / cooldowns are secret
--   /cr cdtest          - can we tell in combat whether a cooldown is running?
--   /cr deathtest       - in a boss fight: can we see that somebody died, came back to
--                         life, and how many battle resurrections are left?
--   /cr recaptest       - when you die: which parts of the game's death recap can the addon
--                         read while the boss is alive, and which after the pull?
--   /cr seqtest [KEY]   - a clickable /castsequence button built from a timeline,
--                         optionally bound to KEY (e.g. /cr seqtest F)
local _, ns = ...

local Diag = {}
ns.Diagnostics = Diag

local function YesNo(value)
	if value == nil then return "|cff888888unknown|r" end
	return value and "|cffff6060YES|r" or "|cff60ff60no|r"
end

local function Secret(value)
	return issecretvalue(value)
end

--- Yes in green: for answers where yes is the good news.
local function YesNoGood(value)
	return value and "|cff60ff60yes|r" or "|cffff6060NO|r"
end

--------------------------------------------------------------------------------
-- /cr spelltest
--

local castFrame = CreateFrame("Frame")
local stats

-- OnEvent args: frame, event, unit, castGUID, spellID
local function OnCast(_, _, _, _, spellID)
	local inCombat = InCombatLockdown()
	local where = inCombat and "|cffff9900[combat]|r" or "|cff88ccff[outside]|r"
	local bucket = inCombat and stats.combat or stats.idle
	bucket.casts = bucket.casts + 1

	if Secret(spellID) then
		bucket.secretIds = bucket.secretIds + 1
		ns.Print(where .. " cast: spell ID is |cffff6060SECRET|r")
		return
	end

	local name = C_Spell.GetSpellName(spellID) or "?"
	local cooldownInfo = C_Spell.GetSpellCooldown(spellID)
	local cdSecret = cooldownInfo and Secret(cooldownInfo.startTime)
	if cdSecret then bucket.secretCooldowns = bucket.secretCooldowns + 1 end
	ns.Print(string.format("%s %s (%d)  cooldown secret: %s", where, name, spellID, YesNo(cdSecret)))
end

function Diag:ToggleSpellTest()
	if stats then
		castFrame:UnregisterAllEvents()
		local c, i = stats.combat, stats.idle
		ns.Print("Spell test finished.")
		ns.Print(string.format("In combat: %d casts, %d secret spell IDs, %d secret cooldowns",
			c.casts, c.secretIds, c.secretCooldowns))
		ns.Print(string.format("Outside combat: %d casts, %d secret spell IDs, %d secret cooldowns",
			i.casts, i.secretIds, i.secretCooldowns))
		stats = nil
		return
	end
	stats = {
		combat = { casts = 0, secretIds = 0, secretCooldowns = 0 },
		idle = { casts = 0, secretIds = 0, secretCooldowns = 0 },
	}
	castFrame:SetScript("OnEvent", OnCast)
	castFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	ns.Print("Spell test started. Cast a few spells outside combat and then on a target dummy.")
	ns.Print("Type /cr spelltest again to see the summary.")
	ns.Print("Client has secret restrictions: " .. YesNo(C_Secrets.HasSecretRestrictions())
		.. "  Cooldowns secret right now: " .. YesNo(C_Secrets.ShouldCooldownsBeSecret())
		.. "  Own casts secret right now: " .. YesNo(C_Secrets.ShouldUnitSpellCastingBeSecret("player")))
end

--------------------------------------------------------------------------------
-- /cr cdtest
--
-- In combat the game hides how long a cooldown has left. This test finds out whether it
-- still says IF a cooldown is running: the fields isActive and isOnGCD of
-- C_Spell.GetSpellCooldown. Every spell you cast is looked at; those the game reports as
-- on cooldown once the global cooldown is over are watched (the spell data is no use as
-- a filter: it says 0 for some spells that do have a cooldown). The test prints when the
-- game reports the cooldown as started and as ready again, with the measured time.

local CD_SETTLE = 2 -- seconds after a cast: not on cooldown by then = a filler, dropped
local CD_POLL = 0.2
local cdFrame = CreateFrame("Frame")
local cdTest

local function Where()
	local where = InCombatLockdown() and "|cffff9900[combat]|r" or "|cff88ccff[outside]|r"
	-- Seconds since the cooldown test started, so the order of things can be followed.
	if cdTest then where = string.format("%6.1f %s", GetTime() - cdTest.startedAt, where) end
	return where
end

--- A field of a table the game returned: value and whether it could be read at all.
local function Field(tbl, key)
	local ok, value = pcall(function() return tbl[key] end)
	if not ok or Secret(value) then return nil, false end
	return value, true
end

--- Is the spell's own cooldown running (not just the global cooldown)? nil = the game
--- does not say; the second value tells why.
local function ReadRunning(spellID)
	local ok, info = pcall(C_Spell.GetSpellCooldown, spellID)
	if not ok or info == nil or Secret(info) then return nil, "no cooldown info" end
	local onGCD, gcdOk = Field(info, "isOnGCD")
	local active, activeOk = Field(info, "isActive")
	if not activeOk then return nil, "isActive is secret" end
	if not gcdOk then return nil, "isOnGCD is secret" end
	if active == nil then return nil, "isActive does not exist on this client" end
	return (not onGCD) and active and true or false
end

--- Seconds left according to the game's duration object, or nil when hidden.
local function ReadRemaining(spellID)
	local ok, remaining = pcall(function()
		local duration = C_Spell.GetSpellCooldownDuration(spellID)
		if not duration then return nil end
		return duration:GetRemainingDuration()
	end)
	if not ok or type(remaining) ~= "number" or Secret(remaining) then return nil end
	return remaining
end

--- Expected cooldown in seconds from the spell data (talents not included), or nil.
local function BaseCooldown(spellID)
	local ok, ms = pcall(GetSpellBaseCooldown, spellID)
	if not ok or type(ms) ~= "number" or Secret(ms) then return nil end
	return ms / 1000
end

local function Shown(value, readable)
	if not readable then return "|cffff6060hidden|r" end
	return "|cff60ff60" .. tostring(value) .. "|r"
end

--- What the game says about a spell's charges. Each field comes with whether it could
--- be read; nil when the spell has no charge info at all.
local function ReadCharges(spellID)
	local ok, info = pcall(C_Spell.GetSpellCharges, spellID)
	if not ok or info == nil or Secret(info) then return nil end
	local c = {}
	c.max, c.maxOk = Field(info, "maxCharges")
	c.current, c.currentOk = Field(info, "currentCharges")
	c.active, c.activeOk = Field(info, "isActive")
	return c
end

--- Seconds left and total of the running recharge, or nil when hidden or not running.
local function ReadRecharge(spellID)
	local ok, left, total = pcall(function()
		local duration = C_Spell.GetSpellChargeDuration(spellID)
		if not duration then return nil end
		return duration:GetRemainingDuration(), duration:GetTotalDuration()
	end)
	if not ok or type(left) ~= "number" or Secret(left) or Secret(total) then return nil end
	return left, total
end

--- A spell with charges: one line whenever anything the game says about it changes.
--- "own count" is what we would work out ourselves: full when no recharge is running,
--- one less per cast; "?" until we have seen it full once.
local function CdPollCharges(s, inCombat)
	local c = ReadCharges(s.id)
	if not c then return end
	local plain = ReadRunning(s.id)
	local reads = inCombat and s.combat or s.idle
	if c.activeOk then reads.ok = reads.ok + 1 else reads.hidden = reads.hidden + 1 end
	if inCombat then
		s.sawCombat = true
		s.currentHidden = s.currentHidden or not c.currentOk
		s.activeHidden = s.activeHidden or not c.activeOk
	end
	if c.activeOk and c.active == false then s.count = s.maxCharges end
	local left, total = ReadRecharge(s.id)
	local state = table.concat({ tostring(c.current), tostring(c.currentOk), tostring(c.active), tostring(c.activeOk),
		tostring(plain), tostring(s.count), tostring(left ~= nil) }, "/")
	if state == s.chargeState then return end
	s.chargeState = state
	ns.Print(string.format("%s %s charges: left %s, recharging %s, recharge time %s, plain cooldown says %s, own count %s of %d",
		Where(), s.name, Shown(c.current, c.currentOk), Shown(c.active and "yes" or "no", c.activeOk),
		left and string.format("|cff60ff60%.1f of %.1f s|r", left, total) or "|cffff6060hidden|r",
		plain == nil and "|cffff6060hidden|r" or (plain and "on cooldown" or "ready"),
		s.count and tostring(s.count) or "?", s.maxCharges))
end

local function CdPoll()
	local now = GetTime()
	local inCombat = InCombatLockdown()
	for _, s in ipairs(cdTest.order) do
		local reads = inCombat and s.combat or s.idle
		local running, why = ReadRunning(s.id)
		if s.maxCharges then
			CdPollCharges(s, inCombat)
		elseif s.ignored then
			-- A filler until it is cast again.
		elseif running == false and not s.watched then
			if now - s.castAt > CD_SETTLE then s.ignored = true end
		elseif running == nil then
			reads.hidden = reads.hidden + 1
			if not reads.told then
				reads.told = true
				ns.Print(string.format("%s %s: |cffff6060cannot read|r whether it is on cooldown (%s)", Where(), s.name, why))
			end
		else
			reads.ok = reads.ok + 1
			if running and not s.running then
				s.running = true
				s.watched = true
				s.startedAt = s.castAt
				local left = ReadRemaining(s.id)
				if left then reads.remaining = reads.remaining + 1 end
				ns.Print(string.format("%s %s (%d): game says |cffffd040ON COOLDOWN|r  (time left readable: %s)",
					Where(), s.name, s.id, left and string.format("|cff60ff60yes, %.1f s|r", left) or "|cffff6060no|r"))
			elseif not running and s.running then
				s.running = false
				local took = now - s.startedAt
				table.insert(s.measured, took)
				ns.Print(string.format("%s %s: game says |cff60ff60READY|r after %.1f s%s", Where(), s.name, took,
					s.base and string.format("  (spell data says %d s)", s.base) or ""))
			end
		end
	end
end

-- OnEvent args: frame, event, unit, castGUID, spellID
local function CdOnCast(_, _, _, _, spellID)
	if Secret(spellID) then
		ns.Print(Where() .. " cast: spell ID is |cffff6060SECRET|r")
		return
	end
	local s = cdTest.spells[spellID]
	if not s then
		local base = BaseCooldown(spellID)
		s = {
			id = spellID, name = C_Spell.GetSpellName(spellID) or tostring(spellID), base = base and base >= 1 and base or nil,
			casts = 0, measured = {},
			combat = { ok = 0, hidden = 0, remaining = 0 }, idle = { ok = 0, hidden = 0, remaining = 0 },
		}
		cdTest.spells[spellID] = s
		table.insert(cdTest.order, s)
		-- Spells with charges are followed in their own way.
		local c = ReadCharges(spellID)
		if c and c.maxOk and type(c.max) == "number" and c.max > 1 then
			s.maxCharges, s.watched = c.max, true
			ns.Print(string.format("%s %s (%d) has %d charges - following them", Where(), s.name, spellID, c.max))
		elseif c and not c.maxOk then
			ns.Print(string.format("%s %s (%d): |cffff6060cannot read|r how many charges it has", Where(), s.name, spellID))
		end
	end
	if s.maxCharges and s.count then s.count = math.max(0, s.count - 1) end
	s.casts = s.casts + 1
	s.ignored = false
	-- A cast while the cooldown still runs (a charge, a reset) keeps the first start.
	if not s.running then s.castAt = GetTime() end
	if s.watched then
		ns.Print(string.format("%s cast %s%s", Where(), s.name, s.running and " (game still says on cooldown)" or ""))
	end
end

function Diag:ToggleCooldownTest()
	if cdTest then
		cdFrame:UnregisterAllEvents()
		cdFrame:SetScript("OnUpdate", nil)
		ns.Print("Cooldown test finished.")
		local okInCombat, hiddenInCombat = 0, 0
		for _, s in ipairs(cdTest.order) do
			-- Fillers never showed a cooldown: they say nothing either way.
			local counts = s.watched or s.combat.hidden + s.idle.hidden > 0
			if counts then okInCombat, hiddenInCombat = okInCombat + s.combat.ok, hiddenInCombat + s.combat.hidden end
			local times = {}
			for _, t in ipairs(s.measured) do table.insert(times, string.format("%.1f", t)) end
			if s.maxCharges and s.sawCombat then
				ns.Print(string.format("%s (%d): %d charges. In combat - charges left readable: %s, recharging readable: %s",
					s.name, s.id, s.maxCharges, YesNoGood(not s.currentHidden), YesNoGood(not s.activeHidden)))
			end
			if counts then ns.Print(string.format("%s (%d): %d casts. In combat: %d readings ok, %d hidden. Outside: %d ok, %d hidden. Measured: %s s, spell data: %s s",
				s.name, s.id, s.casts, s.combat.ok, s.combat.hidden, s.idle.ok, s.idle.hidden,
				#times > 0 and table.concat(times, ", ") or "-", s.base and tostring(s.base) or "?")) end
		end
		if okInCombat + hiddenInCombat == 0 then
			ns.Print("RESULT: |cff888888nothing was read in combat|r - cast a spell with a cooldown while fighting a target dummy.")
		elseif hiddenInCombat == 0 then
			ns.Print("RESULT: |cff60ff60YES|r - in combat the game says whether a cooldown is running.")
		elseif okInCombat == 0 then
			ns.Print("RESULT: |cffff6060NO|r - in combat the game hides whether a cooldown is running.")
		else
			ns.Print("RESULT: |cffffd040MIXED|r - some spells could be read in combat and some could not; see the lines above.")
		end
		cdTest = nil
		return
	end
	cdTest = { spells = {}, order = {}, startedAt = GetTime() }
	cdFrame:SetScript("OnEvent", CdOnCast)
	cdFrame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	local elapsed = 0
	cdFrame:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < CD_POLL then return end
		elapsed = 0
		CdPoll()
	end)
	ns.Print("Cooldown test started. Cast spells that have a cooldown, in and out of combat.")
	ns.Print("Stay in combat until a line says READY, then type /cr cdtest again for the result.")
end

--------------------------------------------------------------------------------
-- /cr deathtest
--
-- A plan that adapts when a healer dies needs three things from the game during a boss
-- fight: that a group member is dead, that they live again, and how many battle
-- resurrections are left. This test watches all three twice a second and prints every
-- change, marked with where it was seen (boss fight / combat / outside). Each line is
-- also kept in the saved variables (db.deathLog), so the result can be read afterwards.

local REBIRTH = 20484 -- the shared battle resurrection charges are read from Rebirth
local DEATH_POLL = 0.5
local deathFrame = CreateFrame("Frame")
local deathTest

local function DeathWhere()
	if IsEncounterInProgress and IsEncounterInProgress() then return "boss" end
	return InCombatLockdown() and "combat" or "outside"
end

local WHERE_COLOR = { boss = "|cffff6060[boss fight]|r", combat = "|cffff9900[combat]|r", outside = "|cff88ccff[outside]|r" }

local function DeathLog(where, text)
	local line = string.format("%6.1f %s %s", GetTime() - deathTest.startedAt, WHERE_COLOR[where], text)
	ns.Print(line)
	local log = ns.db.deathLog
	if #log < 400 then table.insert(log, date("%H:%M:%S") .. " " .. where .. " " .. text) end
end

--- "dead", "alive" or nil when the game does not say (an error or a secret value).
local function ReadDead(unit)
	local ok, dead = pcall(UnitIsDeadOrGhost, unit)
	if not ok or dead == nil or Secret(dead) then return nil end
	return dead and "dead" or "alive"
end

--- "2/3" (charges left / most), or nil when the game does not say.
local function ReadBattleRes()
	local ok, info = pcall(C_Spell.GetSpellCharges, REBIRTH)
	if not ok or info == nil or Secret(info) then return nil end
	local current, okCurrent = Field(info, "currentCharges")
	local most = Field(info, "maxCharges")
	if not okCurrent or current == nil then return nil end
	return tostring(current) .. "/" .. tostring(most or "?")
end

local function DeathUnits()
	local units = { "player" }
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	elseif IsInGroup() then
		for i = 1, GetNumGroupMembers() - 1 do units[#units + 1] = "party" .. i end
	end
	return units
end

local function DeathPoll()
	local where = DeathWhere()
	local stats = deathTest.stats[where]
	local seen = {}
	for _, unit in ipairs(DeathUnits()) do
		local okName, name = pcall(UnitName, unit)
		if okName and name and not Secret(name) and not seen[name] and UnitExists(unit) then
			seen[name] = true
			local state = ReadDead(unit)
			local before = deathTest.units[name]
			if state == nil then
				stats.unreadable = stats.unreadable + 1
				if before ~= "unreadable" then DeathLog(where, name .. ": the game does not say whether they are dead") end
				deathTest.units[name] = "unreadable"
			else
				stats.readable = stats.readable + 1
				if before == "alive" and state == "dead" then
					stats.deaths = stats.deaths + 1
					DeathLog(where, "|cffff6060DIED|r: " .. name)
				elseif before == "dead" and state == "alive" then
					stats.revived = stats.revived + 1
					DeathLog(where, "|cff60ff60ALIVE AGAIN|r: " .. name)
				elseif before == "unreadable" then
					DeathLog(where, name .. ": readable again (" .. state .. ")")
				end
				deathTest.units[name] = state
			end
		end
	end
	local res = ReadBattleRes()
	if res then stats.resReadable = stats.resReadable + 1 else stats.resHidden = stats.resHidden + 1 end
	local shown = res or "hidden"
	if shown ~= deathTest.res then
		DeathLog(where, "Battle resurrections left: " .. (res or "|cffff6060the game does not say|r"))
		deathTest.res = shown
	end
end

function Diag:ToggleDeathTest()
	if deathTest then
		deathFrame:SetScript("OnUpdate", nil)
		local boss = deathTest.stats.boss
		ns.Print("Death test stopped. In a boss fight:")
		if boss.readable + boss.unreadable == 0 then
			ns.Print("  Nothing was seen in a boss fight. Run the test during one (raid or dungeon boss).")
		else
			ns.Print("  Dead or alive could be read: " .. YesNoGood(boss.readable > 0 and boss.unreadable == 0)
				.. (boss.unreadable > 0 and boss.readable > 0 and " (not every time)" or ""))
			ns.Print("  Deaths seen: " .. boss.deaths .. ", came back to life: " .. boss.revived)
			ns.Print("  Battle resurrections left could be read: " .. YesNoGood(boss.resReadable > 0 and boss.resHidden == 0)
				.. (boss.resReadable > 0 and boss.resHidden > 0 and " (not every time)" or ""))
		end
		ns.Print("The lines are saved; they can be read from the saved variables after you log out or /reload.")
		deathTest = nil
		return
	end
	local function Stats() return { readable = 0, unreadable = 0, deaths = 0, revived = 0, resReadable = 0, resHidden = 0 } end
	deathTest = { startedAt = GetTime(), units = {}, stats = { boss = Stats(), combat = Stats(), outside = Stats() } }
	ns.db.deathLog = {}
	local elapsed = 0
	deathFrame:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < DEATH_POLL then return end
		elapsed = 0
		DeathPoll()
	end)
	DeathPoll()
	ns.Print("Death test started. In a boss fight, let somebody die and be resurrected in combat.")
	ns.Print("Every change is printed. Type /cr deathtest again after the fight for the result.")
end
Diag.DeathPoll = function() if deathTest then DeathPoll() end end

--------------------------------------------------------------------------------
-- /cr recaptest
--
-- Is on until it is typed again, also after /reload and a restart (db.recapTest.on). Every
-- look at the recap is saved in db.recapTest.log; only what is new is printed.

local RECAP_LOOKS = { 0, 0.3, 1, 3, 6 } -- seconds after the death, and after the pull's end
local RECAP_FIELDS = { "event", "spellId", "spellName", "amount", "overkill", "absorbed", "currentHP", "timestamp",
	"sourceName", "hideCaster", "school", "avoidable", "deadly", "environmentalType" }
-- What the death window needs, in words.
local RECAP_NEEDS = { { "spellId", "which spell" }, { "amount", "how much" }, { "currentHP", "your health" },
	{ "timestamp", "when" }, { "avoidable", "the game's avoidable mark" } }

local recapDied = false -- you died in the pull that runs (or just ended)

local function RecapLog(line)
	local log = ns.db.recapTest.log
	if #log < 300 then table.insert(log, date("%H:%M:%S") .. " " .. line) end
end

--- "yes", "hidden" or "missing" for a value.
local function Readable(value)
	if Secret(value) then return "hidden" end
	return value == nil and "missing" or "yes"
end

--- Which of the game's restrictions on addons are on, as a list of names.
local function Restrictions()
	local on = {}
	if C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive and Enum.AddOnRestrictionType then
		for name, value in pairs(Enum.AddOnRestrictionType) do
			local ok, active = pcall(C_RestrictedActions.IsAddOnRestrictionActive, value)
			if ok and not Secret(active) and active then table.insert(on, name) end
		end
	end
	table.sort(on)
	return #on > 0 and table.concat(on, " + ") or "none"
end

--- One look at the recap. Returns { state, count, fields = { [field] = "yes" / ... of the
--- killing blow }, all = every hit's needed fields could be read }.
local function LookAtRecap()
	local look = { fields = {}, count = 0 }
	if not C_DeathRecap then
		look.state = "no such function"
		return look
	end
	local id = ns.Deaths.NewestRecapID()
	look.id = id
	local ok, events = pcall(C_DeathRecap.GetRecapEvents, id)
	if not ok then
		look.state = "error: " .. tostring(events)
	elseif Secret(events) then
		look.state = "the whole list is hidden"
	elseif events == nil then
		look.state = "no recap"
	else
		local read, err = pcall(function()
			look.all = true
			for i, event in ipairs(events) do
				look.count = i
				local values = {}
				for _, field in ipairs(RECAP_FIELDS) do
					local value = event[field]
					local answer = Readable(value)
					if i == 1 then look.fields[field] = answer end
					table.insert(values, field .. "=" .. (answer == "yes" and tostring(value) or answer))
				end
				for _, need in ipairs(RECAP_NEEDS) do
					if Secret(event[need[1]]) then look.all = false end
				end
				look[i] = table.concat(values, " ")
			end
		end)
		look.state = not read and "error: " .. tostring(err) or look.count == 0 and "an empty recap" or "recap"
	end
	local okMax, max = pcall(C_DeathRecap.GetRecapMaxHealth, id)
	look.maxHealth = okMax and Readable(max) or "error"
	if look.maxHealth == "yes" then look.max = max end
	return look
end

local function RecapSummary(look)
	if look.state ~= "recap" then return look.state end
	local parts = {}
	for _, need in ipairs(RECAP_NEEDS) do
		local answer = look.fields[need[1]]
		table.insert(parts, need[2] .. " " .. (answer == "yes" and "|cff60ff60yes|r"
			or answer == "hidden" and "|cffff6060HIDDEN|r" or "|cffff9900missing|r"))
	end
	table.insert(parts, "full health " .. (look.maxHealth == "yes" and "|cff60ff60yes|r" or "|cffff6060" .. look.maxHealth .. "|r"))
	return look.count .. " hits: " .. table.concat(parts, ", ")
end

local function RecapLook(when)
	local test = ns.db.recapTest
	if not (test and test.on) then return end
	local where = DeathWhere()
	local look = LookAtRecap()
	local summary = RecapSummary(look)
	RecapLog(("%s | %s | combat %s | restrictions: %s | recap %s | full health %s"):format(when, where,
		tostring(InCombatLockdown()), Restrictions(), tostring(look.id), tostring(look.max or look.maxHealth)))
	RecapLog("  " .. look.state)
	for i = 1, look.count do RecapLog("  " .. i .. ": " .. tostring(look[i])) end
	if summary ~= test.last or where ~= test.lastWhere then
		ns.Print(WHERE_COLOR[where] .. " " .. when .. ": " .. summary)
		test.last, test.lastWhere = summary, where
	end
	if look.state == "recap" then
		local result = test.result
		if where == "boss" then
			result.boss = result.boss or look.all
			if not look.all and result.boss == nil then result.boss = false end
		else
			result.after = result.after or look.all
		end
	end
end

--- The defensives and the healthstone, as the addon saw them at the death.
local function RecapDefensives(death)
	local parts = {}
	for _, def in ipairs(death.defensives) do
		local _, name = ns.DefDisplay(def.id)
		table.insert(parts, tostring(name) .. " " .. (def.state == "unknown" and "|cffff6060HIDDEN|r" or def.state))
	end
	local line = #parts > 0 and table.concat(parts, ", ") or "none found"
	ns.Print("Your defensives when you died: " .. line)
	RecapLog("defensives: " .. line)
end

--- Can the healthstone and the potions in the bags be read: how many, and their cooldown?
local function RecapItems(when)
	local parts = {}
	for _, id in ipairs(ns.DefensiveItems()) do
		local itemID = ns.DefItem(id)
		local okCount, count = pcall(C_Item.GetItemCount, itemID)
		local okCooldown, start = pcall(C_Container.GetItemCooldown, itemID)
		local _, name = ns.DefDisplay(id)
		table.insert(parts, ("%s: how many %s, cooldown %s"):format(tostring(name), okCount and Readable(count) or "error",
			okCooldown and Readable(start) or "error"))
		if #parts == 3 then break end -- (they all answer alike)
	end
	local line = when .. ": " .. table.concat(parts, "; ")
	ns.Print(line)
	RecapLog(line)
end

--- Does the game's damage meter tell who died when, and the avoidable damage you took?
local function RecapMeter(when)
	local function Session(kind)
		local ok, session = pcall(C_DamageMeter.GetCombatSessionFromType, Enum.DamageMeterSessionType.Current, kind)
		if not ok or Secret(session) or type(session) ~= "table" or Secret(session.combatSources) then return nil end
		return session.combatSources
	end
	if not C_DamageMeter then return end
	local deaths, avoidable = "nothing", "nothing"
	pcall(function()
		local all, read = 0, 0
		for _, source in ipairs(Session(Enum.DamageMeterType.Deaths) or {}) do
			all = all + 1
			if Readable(source.deathTimeSeconds) == "yes" then read = read + 1 end
			RecapLog(("  meter death %d: %s s, you %s, recap %s"):format(all, Readable(source.deathTimeSeconds) == "yes"
				and tostring(source.deathTimeSeconds) or "hidden", tostring(source.isLocalPlayer), tostring(source.deathRecapID)))
		end
		deaths = all .. " deaths, the time of " .. read
	end)
	pcall(function()
		for _, source in ipairs(Session(Enum.DamageMeterType.AvoidableDamageTaken) or {}) do
			if source.isLocalPlayer then
				avoidable = Readable(source.totalAmount) == "yes" and tostring(source.totalAmount) or "hidden"
			end
		end
	end)
	local line = when .. ", the game's damage meter: " .. deaths .. "; avoidable damage you took: " .. avoidable
	ns.Print(line)
	RecapLog(line)
end

local function RecapAnswer(value)
	if value == nil then return "|cff888888not seen yet|r" end
	return YesNoGood(value)
end

local function RecapResult()
	local result = ns.db.recapTest.result
	ns.Print("Death recap test: could every hit be read?")
	ns.Print("  While the boss was alive: " .. RecapAnswer(result.boss))
	ns.Print("  When the fight was over: " .. RecapAnswer(result.after))
end

function Diag:ToggleRecapTest()
	local test = ns.db.recapTest
	if test and test.on then
		test.on = false
		RecapResult()
		ns.Print("Death recap test is off. What it saw is saved when you log out or /reload.")
		return
	end
	ns.db.recapTest = { on = true, log = {}, result = {} }
	ns.Print("Death recap test is on, also after /reload. Die once in a boss fight and stay until the pull is over.")
	ns.Print("What could be read is printed here. Type /cr recaptest again for the result and to turn it off.")
end

ns:OnInit(function()
	local function Looks(when, last)
		for _, seconds in ipairs(RECAP_LOOKS) do
			C_Timer.After(seconds, function()
				RecapLook(("%s +%.1f s"):format(when, seconds))
				if last and seconds == RECAP_LOOKS[#RECAP_LOOKS] then last() end
			end)
		end
	end
	local function On() return ns.db.recapTest and ns.db.recapTest.on end
	ns:Listen("DEATH", function(death)
		if not On() then return end
		recapDied = true
		ns.db.recapTest.last = nil
		RecapLog("--- died: " .. (death.boss or "no boss"))
		RecapDefensives(death)
		RecapItems("At the death")
		Looks("after the death")
	end)
	ns:On("ENCOUNTER_END", function()
		if not (On() and recapDied) then return end
		recapDied = false
		Looks("after the pull", function()
			RecapItems("After the pull")
			RecapMeter("After the pull")
			RecapResult()
		end)
	end)
	ns:On("PLAYER_REGEN_ENABLED", function()
		if On() and recapDied then RecapLook("left combat") end
	end)
	-- What the addon makes of it, to judge the words.
	ns:Listen("DEATH_PULL_OVER", function(death)
		if On() then ns.Deaths.Print(death) end
	end)
end)

--------------------------------------------------------------------------------
-- /cr seqtest
--

local seqButton, seqLabel, seqSteps, seqIndex, seqKey, seqSecret
local seqEvents = CreateFrame("Frame")

local function SourceTimeline()
	local tl = ns.GetTimelineById(ns.db.editor.selected)
	if tl then return tl end
	for _, t in ipairs(ns.db.timelines) do
		if t.kind == "dummy" then return t end
	end
end

--- Spells and items of a timeline, in time order, as castsequence steps.
local function BuildSteps(timeline)
	ns.SortEntries(timeline)
	local steps = {}
	for _, e in ipairs(timeline.entries) do
		if e.kind == "spell" and e.spellID then
			local name = C_Spell.GetSpellName(e.spellID)
			if name then
				table.insert(steps, { token = name, spellID = e.spellID, name = name })
			end
		elseif e.kind == "item" and e.itemID then
			local slot = ns.ItemSlot(e.itemID)
			local itemID = slot and GetInventoryItemID("player", slot) or e.itemID
			-- /castsequence takes an inventory slot number as it is.
			table.insert(steps, { token = slot and tostring(slot) or ("item:" .. e.itemID), itemID = itemID,
				name = select(2, ns.GetEntryDisplay(e)) })
		end
	end
	return steps
end

local function RefreshSeqLabel()
	local parts = {}
	for i, step in ipairs(seqSteps) do
		if i == seqIndex then
			table.insert(parts, "|cff00ff00> " .. step.name .. "|r")
		elseif i < seqIndex then
			table.insert(parts, "|cff666666" .. step.name .. "|r")
		else
			table.insert(parts, step.name)
		end
	end
	if seqSecret then
		table.insert(parts, "|cffff6060(spell ID secret in combat - cannot follow the sequence)|r")
	end
	seqLabel:SetText(table.concat(parts, "\n"))
	local upcoming = seqSteps[seqIndex]
	if upcoming then
		local icon = upcoming.spellID and C_Spell.GetSpellTexture(upcoming.spellID)
			or C_Item.GetItemIconByID(upcoming.itemID)
		seqButton.icon:SetTexture(icon or ns.QUESTION_ICON)
	else
		seqButton.icon:SetTexture(ns.QUESTION_ICON)
	end
end

local function OnSeqEvent(_, event, _, _, spellID)
	if event == "PLAYER_REGEN_ENABLED" then
		-- reset=combat restarts the real sequence when combat ends; mirror that.
		seqIndex = 1
		RefreshSeqLabel()
		return
	end
	if Secret(spellID) then
		if not seqSecret then
			seqSecret = true
			RefreshSeqLabel()
		end
		return
	end
	local step = seqSteps[seqIndex]
	if step and step.spellID == spellID then
		seqIndex = seqIndex + 1
		RefreshSeqLabel()
	end
end

local function CreateSeqButton()
	seqButton = CreateFrame("Button", "CritReminderSeqTest", UIParent, "SecureActionButtonTemplate")
	seqButton:SetSize(48, 48)
	seqButton:SetPoint("CENTER", UIParent, "CENTER", 0, -120)
	seqButton:RegisterForClicks("AnyUp", "AnyDown")
	seqButton:SetMovable(true)
	seqButton:RegisterForDrag("LeftButton")
	seqButton:SetScript("OnDragStart", function(self)
		if IsShiftKeyDown() and not InCombatLockdown() then self:StartMoving() end
	end)
	seqButton:SetScript("OnDragStop", seqButton.StopMovingOrSizing)

	seqButton.icon = seqButton:CreateTexture(nil, "ARTWORK")
	seqButton.icon:SetAllPoints()
	seqButton.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local hl = seqButton:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.2)

	local title = seqButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	title:SetPoint("BOTTOM", seqButton, "TOP", 0, 4)
	title:SetText("Sequence test (shift+drag to move)")
	seqButton.title = title

	seqLabel = seqButton:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	seqLabel:SetPoint("LEFT", seqButton, "RIGHT", 8, 0)
	seqLabel:SetJustifyH("LEFT")
end

function Diag:ToggleSeqTest(key)
	if InCombatLockdown() then
		ns.Print("The sequence test can only be toggled outside combat.")
		return
	end
	if seqButton and seqButton:IsShown() then
		seqButton:Hide()
		ClearOverrideBindings(seqButton)
		seqEvents:UnregisterAllEvents()
		ns.Print("Sequence test turned off.")
		return
	end

	local timeline = SourceTimeline()
	if not timeline then
		ns.Print("First create a timeline with spells in the editor (/cr).")
		return
	end
	seqSteps = BuildSteps(timeline)
	if #seqSteps == 0 then
		ns.Print("Timeline \"" .. timeline.name .. "\" has no spells or items.")
		return
	end
	local tokens = {}
	for _, step in ipairs(seqSteps) do table.insert(tokens, step.token) end
	local macro = "/castsequence reset=combat " .. table.concat(tokens, ", ")
	if #macro > 255 then
		ns.Print("The sequence is too long for a macro (max 255 characters). Remove some steps.")
		return
	end

	if not seqButton then CreateSeqButton() end
	seqButton:SetAttribute("type", "macro")
	seqButton:SetAttribute("macrotext", macro)
	seqIndex = 1
	seqSecret = false
	RefreshSeqLabel()
	seqButton:Show()

	seqEvents:SetScript("OnEvent", OnSeqEvent)
	seqEvents:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	seqEvents:RegisterEvent("PLAYER_REGEN_ENABLED")

	ClearOverrideBindings(seqButton)
	seqKey = key and key:upper() or nil
	if seqKey and seqKey ~= "" then
		SetOverrideBindingClick(seqButton, true, seqKey, "CritReminderSeqTest", "LeftButton")
		seqButton.title:SetText("Sequence test [" .. seqKey .. "] (shift+drag to move)")
	else
		seqButton.title:SetText("Sequence test (shift+drag to move)")
	end

	ns.Print("Sequence test from \"" .. timeline.name .. "\": " .. macro)
	ns.Print("Click the button" .. (seqKey and (" or press " .. seqKey) or "")
		.. " repeatedly on a target dummy. Green arrow = next according to the addon.")
	ns.Print("Turn off with /cr seqtest. The binding is also removed on /reload.")
end

--------------------------------------------------------------------------------
-- /cr grouptest - may an addon move raid members between the raid's groups? (The user,
-- 2026-12-15, before sorting players into groups from a raid note is built.) Moves a few
-- players at random with the game's own SetRaidSubgroup / SwapRaidSubgroup and then
-- reads what the raid looks like. Where one stands inside a group the game has no
-- function for.

local GROUP_MOVES = 6

local function ReadGroups()
	local members, sizes = {}, {}
	for g = 1, 8 do sizes[g] = 0 end
	for i = 1, GetNumGroupMembers() do
		local name, _, subgroup = GetRaidRosterInfo(i)
		if name then
			members[i] = { name = name, group = subgroup }
			sizes[subgroup] = (sizes[subgroup] or 0) + 1
		end
	end
	return members, sizes
end

function Diag:GroupTest()
	if not IsInRaid() then
		ns.Print("Group test: you are not in a raid. Make a raid group first (two players are enough).")
		return
	end
	if not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
		ns.Print("Group test: only the raid leader or an assist can move players.")
		return
	end
	if InCombatLockdown() then
		ns.Print("Group test: not in combat.")
		return
	end
	local members, sizes = ReadGroups()
	local indices = {}
	for i in pairs(members) do table.insert(indices, i) end
	local asked = {} -- name -> the group asked for last
	local moves = math.min(GROUP_MOVES, #indices)
	for _ = 1, moves do
		local i = indices[math.random(#indices)]
		local m = members[i]
		local to = math.random(7)
		if to >= m.group then to = to + 1 end -- any group but their own
		if sizes[to] < 5 then
			ns.Print(("Group test: asking for %s from group %d to group %d."):format(m.name, m.group, to))
			SetRaidSubgroup(i, to)
			sizes[m.group], sizes[to] = sizes[m.group] - 1, sizes[to] + 1
			m.group, asked[m.name] = to, to
		else
			-- A full group: change places with one of its players.
			for _, j in ipairs(indices) do
				local other = members[j]
				if other.group == to then
					ns.Print(("Group test: asking for %s (group %d) and %s (group %d) to change places."):format(m.name, m.group, other.name, other.group))
					SwapRaidSubgroup(i, j)
					m.group, other.group = other.group, m.group
					asked[m.name], asked[other.name] = m.group, other.group
					break
				end
			end
		end
	end
	C_Timer.After(2, function()
		local now, right, wrong = ReadGroups(), 0, 0
		for _, m in pairs(now) do
			local wanted = asked[m.name]
			if wanted then
				if m.group == wanted then
					right = right + 1
				else
					wrong = wrong + 1
					ns.Print(("Group test: %s is in group %d, asked for %d."):format(m.name, m.group, wanted))
				end
			end
		end
		if wrong == 0 and right > 0 then
			ns.Print(("Group test: all %d players are where they were asked to be. An addon can move raid members."):format(right))
		elseif right == 0 then
			ns.Print("Group test: nobody moved. The game does not let the addon do it (look for an \"action blocked\" message).")
		else
			ns.Print(("Group test: %d moved, %d did not. Several moves at once may be too fast for the game."):format(right, wrong))
		end
	end)
end
