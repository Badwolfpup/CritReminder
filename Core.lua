-- Core: namespace, saved variables, event dispatch, shared helpers, slash command.
local ADDON, ns = ...

ns.name = ADDON
_G.CritReminder = ns -- exposed for other addons (ns.commands below) and /dump

--------------------------------------------------------------------------------
-- Defaults
--

local DEFAULTS = {
	dbVersion = 1,
	nextId = 1,
	timelines = {},
	-- Raid rosters: the note builder's library of players to add to notes. Never sent.
	-- { name, players = { { name, class, role, specID, cds = { [spellID] = { talents = {}, cd } } } } }
	rosters = {},
	activeRoster = 1,
	choices = {}, -- [noteKey][entryId] = spellID chosen for a raid-note event
	moves = {}, -- [noteKey][entryId] = { time, from }: the player's own time for a row of a note (Notes.OwnTime)
	movesIgnored = {}, -- [noteKey][entryId .. ":" .. player] = the time an author chose to ignore
	choiceDefaults = {}, -- [classToken][category] = spellID
	hiddenSpells = {}, -- [classToken][spellID] = true: hidden from the spell picker by the player
	hiddenItems = {}, -- [itemID] = true: hidden from the utility picker by the player
	display = {
		point = { "CENTER", "CENTER", 0, 180 },
		locked = true,
		queuePoint = { "CENTER", "CENTER", 0, 60 },
		queueCount = 3, -- 0..3 upcoming entries shown as small icons
		queueIconSize = 32,
		scale = 1,
		spacing = 4,
		growUp = false,
		font = "Fonts\\FRIZQT__.TTF",
		fontSize = 18,
		fontOutline = "OUTLINE",
		fontColor = { 1, 1, 1 },
		countdownSize = 20,
		countdownColor = { 1, 0.82, 0 },
		warnTime = 10, -- default countdown (entry.warn == nil)
		nowDuration = 2,
		nowText = "NOW!",
		flashOnNow = true,
		showIcon = true, -- spell/item icon in front of the text line
		targetGlow = true, -- the raid frame of an external's target lights up for its caster (TargetGlow.lua)
	},
	sound = {
		atZero = "RAID_WARNING",
		atWarn = "NONE",
		atHold = "RAID_WARNING", -- a tracked spell is ready but saved for a planned use
	},
	voice = {
		mode = "recorded", -- numbers: "recorded" | "bigwigs" | "tts" | "off"
		names = "recorded", -- names and heads-ups: "recorded" | "tts" | "off"
		recVoice = "ara", -- recorded voice (VoiceData.voices)
		recLevel = "loud", -- loudness of the recorded voice (VoiceData.levels)
		phrase = "auto", -- before a name: "auto" (Cast for spells, Use for items) | "cast" | "use" | "name"
		order = "before", -- "before": the name, then the countdown, then "Cast" / "Use" | "after": the countdown, then "Cast <name>"
		bigwigsVoice = "English: Amy",
		ttsVoice = nil, -- voiceID; nil = first available
		ttsRate = 0, -- -10..10
		ttsVolume = 100, -- 0..100; 100 is as loud as text-to-speech gets
		ttsLead = 0.4, -- seconds: speech is sent this early, since synthesis takes a moment to start
		from = 5,
	},
	control = {
		shown = true,
		point = { "CENTER", "CENTER", 0, -220 },
		selected = nil,
	},
	editor = {
		point = nil,
	},
	skin = "midnight", -- colours of the windows, see W.SKINS
	-- Minimap button, in the form LibDBIcon wants: hide, and the angle around the minimap.
	minimap = {
		hide = false,
		minimapPos = 215,
	},
	-- Your deaths (Deaths.lua): [character] = { log = newest first, pull = the latest pull,
	-- everyone = the latest boss pull with everybody's deaths (PullDeaths.lua) }.
	-- reopen: open the window again when the pull is over, with the whole pull counted.
	-- point: where you dragged the window.
	-- button: the button to everybody's deaths after a pull (DeathList.lua); buttonPoint: where
	-- you dragged it; first: how many deaths the list shows (0 = all).
	deaths = { reopen = true, button = false, first = 5, characters = {} },
	-- Cooldown lengths the tracker measured itself: [specID][spellID] = { length, samples }.
	learned = {},
}

local function MergeDefaults(target, defaults)
	for key, value in pairs(defaults) do
		if type(value) == "table" then
			if type(target[key]) ~= "table" then
				target[key] = {}
			end
			-- Array-like defaults (points, colors) are copied whole only when missing.
			if #value > 0 then
				if #target[key] == 0 then
					for i, v in ipairs(value) do target[key][i] = v end
				end
			else
				MergeDefaults(target[key], value)
			end
		elseif target[key] == nil then
			target[key] = value
		end
	end
end

--------------------------------------------------------------------------------
-- Events and internal messages
--

local eventFrame = CreateFrame("Frame")
local eventHandlers = {}
local messageHandlers = {}

eventFrame:SetScript("OnEvent", function(_, event, ...)
	local list = eventHandlers[event]
	if not list then return end
	for i = 1, #list do
		list[i](...)
	end
end)

--- Register a handler for a game event. Several modules may listen to the same event.
function ns:On(event, handler)
	if not eventHandlers[event] then
		eventHandlers[event] = {}
		eventFrame:RegisterEvent(event)
	end
	table.insert(eventHandlers[event], handler)
end

--- Listen to an internal addon message (e.g. "RUN_STARTED").
function ns:Listen(message, handler)
	messageHandlers[message] = messageHandlers[message] or {}
	table.insert(messageHandlers[message], handler)
end

function ns:Send(message, ...)
	local list = messageHandlers[message]
	if not list then return end
	for i = 1, #list do
		list[i](...)
	end
end

--- Modules register an init function; all run after saved variables are loaded.
local initQueue = {}
function ns:OnInit(fn)
	table.insert(initQueue, fn)
end

ns:On("ADDON_LOADED", function(name)
	if name ~= ADDON then return end
	-- The addon used to be called Mage Reminder. Its saved data is adopted once if
	-- MageReminder.lua was copied to CritReminder.lua in WTF\...\SavedVariables.
	if CritReminderDB == nil and type(MageReminderDB) == "table" then
		CritReminderDB = MageReminderDB
	end
	MageReminderDB = nil
	CritReminderDB = CritReminderDB or {}
	MergeDefaults(CritReminderDB, DEFAULTS)
	ns.db = CritReminderDB
	ns.W.ApplySkin(ns.db.skin) -- before any window is built
	-- Settings from before the recorded voices: "read the name aloud" was a checkbox, and
	-- the recorded voice becomes the source (it can be changed on the Audio tab).
	local voice = ns.db.voice
	if voice.sayName ~= nil then
		voice.names = voice.sayName and "recorded" or "off"
		if voice.mode ~= "off" then voice.mode = "recorded" end
		voice.sayName = nil
	end
	if ns.db.display.nowText == "NU!" then ns.db.display.nowText = "NOW!" end
	-- ONE-TIME MIGRATION (remove once the user's saved data is converted): the single
	-- roster becomes the named roster "My roster", and existing notes get their own
	-- player list from the players their entries name.
	local oldRoster = rawget(ns.db, "roster")
	if type(oldRoster) == "table" then
		ns.db.roster = nil
		if #oldRoster > 0 then
			table.insert(ns.db.rosters, 1, { name = "My roster", players = oldRoster })
			ns.db.activeRoster = 1
		end
		for _, tl in ipairs(ns.db.timelines) do
			if tl.kind == "note" and not tl.players then
				tl.players = {}
				for _, e in ipairs(tl.entries) do
					local player = ns.Notes.IsPlayerTarget(e.who) and ns.Notes.FindIn(oldRoster, e.who)
					if player then ns.Notes.AddPlayer(tl, player) end
				end
			end
		end
	end
	-- Tracked cooldowns were first a plain list of spell IDs; they are entries now.
	for _, tl in ipairs(ns.db.timelines) do
		if tl.tracked then
			tl.autos = tl.autos or {}
			for _, spellID in ipairs(tl.tracked) do
				table.insert(tl.autos, { id = ns.NewId(), kind = "spell", spellID = spellID, time = 0, auto = true })
			end
			tl.tracked = nil
		end
	end
	-- One failing module must not stop the others from initialising.
	for _, fn in ipairs(initQueue) do
		local ok, err = pcall(fn)
		if not ok then
			geterrorhandler()(err)
		end
	end
end)

--------------------------------------------------------------------------------
-- Helpers
--

function ns.Print(msg)
	print("|cff69ccf0Crit Reminder|r: " .. tostring(msg))
end

--- 85 -> "1:25"
function ns.FormatTime(seconds)
	seconds = math.max(0, math.floor((seconds or 0) + 0.5))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

--- "1:25" or "85" -> 85. Returns nil for invalid input.
function ns.ParseTime(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("%s", "")
	local m, s = text:match("^(%d+):(%d%d?)$")
	if m then
		return tonumber(m) * 60 + tonumber(s)
	end
	local n = tonumber(text)
	if n and n >= 0 then
		return math.floor(n + 0.5)
	end
	return nil
end

function ns.Clamp(value, low, high)
	if value < low then return low end
	if value > high then return high end
	return value
end

function ns.NewId()
	local id = ns.db.nextId
	ns.db.nextId = id + 1
	return id
end

--- Current specialization ID (62 Arcane, 63 Fire, 64 Frost), or nil.
function ns.GetSpecID()
	local index = C_SpecializationInfo.GetSpecialization()
	if not index then return nil end
	local specID = C_SpecializationInfo.GetSpecializationInfo(index)
	return specID
end

ns.QUESTION_ICON = 134400 -- INV_Misc_QuestionMark

-- An item entry can name a trinket slot instead of an item: itemID -13 or -14 means
-- "whatever is equipped in that slot", so the entry survives swapping trinkets.
ns.TRINKET_SLOTS = { 13, 14 }

--- The inventory slot an item entry's itemID stands for, or nil for a real item.
function ns.ItemSlot(itemID)
	if itemID and itemID < 0 then return -itemID end
	return nil
end

--- "Trinket 1" / "Trinket 2" for a trinket slot.
function ns.SlotName(slot)
	return "Trinket " .. (slot - 12)
end

--- Resolve what to show for an entry: icon (fileID or nil) and label text.
--------------------------------------------------------------------------------
-- Defensives
--
-- A defensive entry of an own timeline (kind "spell", role "def") is a moment to use a
-- defensive, not one spell: it holds up to MAX_DEFENSIVES spells in order of preference
-- (entry.spellID first, then entry.alts). In a fight the first one that is ready is
-- shown, and that choice follows the cooldowns until the entry's time.
-- A place in the list can also hold an item (healthstone, healing potion): a negative
-- number, minus the item ID (ns.DefItem). The same numbers are a player's choice for a
-- raid note's Defensive / Big defensive.

ns.MAX_DEFENSIVES = 3
ns.DEFENSIVE_ICON = "Interface\\Icons\\Ability_Defend"
ns.NO_DEFENSIVE_TEXT = "No defensive ready"
--- Choice made by the running fight: entry -> spell ID, or false when none is ready.
ns.picked = setmetatable({}, { __mode = "k" })

ns.HEALTHSTONES = { [5512] = true, [224464] = true }

--- The item ID a place in a defensive's list stands for, or nil when it is a spell.
function ns.DefItem(id)
	if id and id < -1 then return -id end -- (-1 is "text only" among a raid note's choices)
	return nil
end

--- Icon and name of a spell or item of a defensive's list.
function ns.DefDisplay(id)
	local itemID = ns.DefItem(id)
	if itemID then return ns.GetEntryDisplay({ kind = "item", itemID = itemID }) end
	return ns.GetEntryDisplay({ kind = "spell", spellID = id })
end

--- An item to use: "ready", "cooldown", "none" (not in the bags) or "unknown" (the game
--- does not say, hidden in combat). Any healthstone will do for a healthstone.
function ns.ItemState(itemID)
	local ids = { itemID }
	if ns.HEALTHSTONES[itemID] then
		ids = {}
		for id in pairs(ns.HEALTHSTONES) do table.insert(ids, id) end
	end
	local ok, state = pcall(function()
		local worst = "none"
		for _, id in ipairs(ids) do
			local count = C_Item.GetItemCount(id)
			if count == nil or issecretvalue(count) then
				worst = "unknown"
			elseif count > 0 then
				local start, duration = C_Container.GetItemCooldown(id)
				if start == nil or issecretvalue(start) or issecretvalue(duration) then
					worst = "unknown"
				elseif not (start > 0 and (duration or 0) > 1.5) then
					return "ready"
				elseif worst == "none" then
					worst = "cooldown"
				end
			end
		end
		return worst
	end)
	return ok and state or "unknown"
end

--- Can the item be used now? What the game does not say counts as ready.
function ns.ItemReady(itemID)
	local state = ns.ItemState(itemID)
	return state == "ready" or state == "unknown"
end

--- The healthstone and the potions in the bags, as numbers for a defensive's list.
function ns.DefensiveItems()
	local list, seen = { -5512 }, { [5512] = true }
	for _, group in ipairs(ns.Pickers.ItemGroups()) do
		if group.potions then
			for _, id in ipairs(group.ids) do
				if not seen[id] then
					seen[id] = true
					table.insert(list, -id)
				end
			end
		end
	end
	return list
end

function ns.IsDefensive(entry)
	return entry.kind == "spell" and entry.role == "def" and not entry.auto
end

--- The spells of a defensive entry, most preferred first. (`defList`: the whole order,
--- for a raid note's Defensive / Big defensive as this player sees it.)
function ns.Defensives(entry)
	if entry.defList then return entry.defList end
	local list = {}
	if entry.spellID then list[1] = entry.spellID end
	for _, id in ipairs(entry.alts or {}) do
		if #list < ns.MAX_DEFENSIVES then list[#list + 1] = id end
	end
	return list
end

function ns.SetDefensives(entry, list)
	entry.spellID = list[1]
	entry.alts = list[2] and { list[2], list[3] } or nil
end

--- The first spell of the list that is not on cooldown; false when all are, nil when
--- the list is empty. A spell the game says nothing about counts as ready.
--- A moment without spells of its own uses the player's order for Defensive
--- (Preferences > Defensive priority). A spell the player does not have is passed over.
--- `saved(id)`: true for a spell that must be kept for a planned use (Engine.Saved).
function ns.PickDefensive(entry, saved)
	local list = ns.Defensives(entry)
	if #list == 0 then list = ns.DefOrder("defensive") end
	if #list == 0 then return nil end
	for _, id in ipairs(list) do
		local itemID = ns.DefItem(id)
		if itemID then
			if ns.ItemReady(itemID) then return id end
		elseif IsPlayerSpell(id) and ns.Tracker.IsOnCooldown(id) ~= true and not (saved and saved(id)) then
			return id
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- CD priority (Preferences > CD priority, DefPriority.lua): the player's own order of
-- big defensives, of defensives and of the offensive cooldowns for "Use CDs", per spec,
-- set once. A raid note's Big defensive / Defensive / Use CDs and an own Defensive moment
-- without spells show the first one of the order that is ready. A defensive is in one of
-- the two defensive lists only. Those start with the spells sorted as big / small on the
-- spell roles page; the player may put any defensive in either (they need not agree with
-- the sorting). The offensive list starts empty: "Use CDs" is then a text. In a tank spec
-- every list starts empty (the user, 2027-01-01).

ns.DEF_CATEGORIES = { "big", "defensive" }

--- Is the player in a tank spec? (The spec, not the role given in the group.)
function ns.IsTankSpec()
	local index = C_SpecializationInfo.GetSpecialization()
	return index ~= nil and select(5, C_SpecializationInfo.GetSpecializationInfo(index)) == "TANK"
end

--- The defensives the character has, sorted as the spell roles page says.
function ns.SortedDefensives()
	local lists = { big = {}, defensive = {} }
	for _, group in ipairs(ns.Pickers.SpellGroups({ role = "d" })) do
		for _, id in ipairs(group.ids) do
			if ns.Pickers.HasRole(id, "b") then
				table.insert(lists.big, id)
			elseif ns.Pickers.HasRole(id, "s") then
				table.insert(lists.defensive, id)
			end
		end
	end
	return lists
end

local function SameList(a, b)
	if #a ~= #b then return false end
	for i, id in ipairs(a) do
		if id ~= b[i] then return false end
	end
	return true
end

--- A tank's lists were filled too until 2027-01-01. Those the player never changed are
--- emptied, once per spec; lists with anything of the player's own in them are left alone.
--- (Waits while the spellbook gives nothing, as at login.)
local function EmptyTankLists(specID, saved)
	ns.db.tankLists = ns.db.tankLists or {}
	if ns.db.tankLists[specID] then return end
	local filled = ns.SortedDefensives()
	if #filled.big + #filled.defensive == 0 then return end
	if SameList(saved.big, filled.big) and SameList(saved.defensive, filled.defensive) then
		wipe(saved.big)
		wipe(saved.defensive)
	end
	ns.db.tankLists[specID] = true
end

--- The player's lists for the current spec: { big = { ids }, defensive = { ids },
--- offensive = { ids } }.
--- Until the player has any, they are what the spell roles page says (not saved while
--- the spellbook gives nothing, as at login); a tank's are empty.
function ns.DefLists()
	ns.db.defPriority = ns.db.defPriority or {}
	local specID = ns.GetSpecID() or 0
	local saved = ns.db.defPriority[specID]
	if saved then
		saved.big, saved.defensive = saved.big or {}, saved.defensive or {}
		saved.offensive = nil -- (a list of its own for Use CDs, gone 2026-12-15: the tracked spells are it)
		if ns.IsTankSpec() then EmptyTankLists(specID, saved) end
		return saved
	end
	if ns.IsTankSpec() then
		ns.db.tankLists = ns.db.tankLists or {}
		ns.db.tankLists[specID] = true -- (what is in them from now on is the player's own)
		ns.db.defPriority[specID] = { big = {}, defensive = {} }
		return ns.db.defPriority[specID]
	end
	local fresh = ns.SortedDefensives()
	if #fresh.big + #fresh.defensive > 0 then ns.db.defPriority[specID] = fresh end
	return fresh
end

function ns.DefPriority(category)
	return ns.DefLists()[category == "big" and "big" or "defensive"]
end

--- Which list a spell or item is in ("big" / "defensive"), or nil.
function ns.DefListOf(id)
	local lists = ns.DefLists()
	for _, category in ipairs(ns.DEF_CATEGORIES) do
		for index, other in ipairs(lists[category]) do
			if other == id then return category, index end
		end
	end
end

--- Put a spell or item in a list (at `index`, default last). A defensive leaves the
--- other defensive list; the offensive list is apart from them.
function ns.DefAdd(category, id, index)
	local lists = ns.DefLists()
	ns.db.defPriority[ns.GetSpecID() or 0] = lists -- the player's own from now on
	ns.DefRemove(id, category)
	local list = ns.DefPriority(category)
	table.insert(list, ns.Clamp(index or #list + 1, 1, #list + 1), id)
end

function ns.DefRemove(id, category)
	local lists = ns.DefLists()
	ns.db.defPriority[ns.GetSpecID() or 0] = lists
	local was, at = ns.DefListOf(id)
	if was then table.remove(lists[was], at) end
end

--- The whole order for a call: Big defensive = the big ones in order, then the others
--- in order; Defensive = the defensives in order, then the big ones from the last (the
--- weakest of them) to the first; Use CDs ("offensive") = the offensive list.
function ns.DefOrder(category)
	local big, small = ns.DefPriority("big"), ns.DefPriority("defensive")
	local order = {}
	if category == "offensive" then
		-- Use CDs: the spells the player tracks, in their order (the user, 2026-12-15: a
		-- list of its own for it was the same spells once more).
		for _, entry in ipairs(ns.Tracker.List()) do table.insert(order, entry.spellID) end
	elseif category == "big" then
		for _, id in ipairs(big) do table.insert(order, id) end
		for _, id in ipairs(small) do table.insert(order, id) end
	else
		for _, id in ipairs(small) do table.insert(order, id) end
		for i = #big, 1, -1 do table.insert(order, big[i]) end
	end
	return order
end

function ns.GetEntryDisplay(entry)
	local icon, name
	local spellID = entry.spellID
	local defensive = ns.IsDefensive(entry)
	if defensive then
		local pick = ns.picked[entry]
		if pick == false then return ns.DEFENSIVE_ICON, entry.noneText or ns.NO_DEFENSIVE_TEXT end
		spellID = pick or spellID
		if ns.DefItem(spellID) then return ns.DefDisplay(spellID) end
	end
	if entry.kind == "spell" and spellID then
		local info = C_Spell.GetSpellInfo(spellID)
		if info then
			icon, name = info.iconID, info.name
		else
			icon, name = ns.QUESTION_ICON, "Spell " .. spellID
		end
	elseif defensive then
		icon, name = ns.DEFENSIVE_ICON, "Defensive" -- no spell chosen yet
	elseif entry.kind == "item" and entry.itemID then
		local itemID = entry.itemID
		local slot = ns.ItemSlot(itemID)
		if slot then itemID = GetInventoryItemID("player", slot) end
		if itemID then
			icon = C_Item.GetItemIconByID(itemID) or ns.QUESTION_ICON
			name = C_Item.GetItemNameByID(itemID)
			if not name then
				C_Item.RequestLoadItemDataByID(itemID)
				name = slot and ns.SlotName(slot) or ("Item " .. itemID)
			end
		else
			icon, name = ns.QUESTION_ICON, ns.SlotName(slot) -- nothing equipped in the slot
		end
	elseif entry.kind == "text" then
		icon = entry.icon -- (an external on you has its spell's; other texts have none)
		name = entry.text or ""
	elseif entry.kind == "cd" or entry.kind == "event" then
		return ns.Notes.EntryDisplay(entry)
	end
	-- A defensive names the spell to use, so it has no display text of its own.
	if entry.label and entry.label ~= "" and not defensive then
		name = entry.label
	end
	return icon, name or "?"
end

--------------------------------------------------------------------------------
-- Warnings
--
-- Each entry has up to two warnings before its time:
--   early - optional heads-up ("Combustion in 10"); entry.early, nil/0 = off
--   warn  - countdown with spoken numbers; entry.warn, nil = the global default
--           (display.warnTime), 0 = off
-- Phases in order: "queued" (only in the queue) -> "early" -> "countdown" -> "now".

ns.MAX_WARN = 60
ns.MAX_EARLY = 120

--------------------------------------------------------------------------------
-- How a cooldown is shown and read out: its "look" (the Cooldowns tab; the user's design,
-- 2026-12-15). One default, and a look of its own per spell or item where the player set
-- one (per spec, `ns.db.looks[specID][id]`; an item is minus its ID, as in the defensive
-- lists). It holds wherever the spell is shown: tracked automatically, in an own timeline
-- or from a raid note. What an entry has set for itself (`entry.warn`, `entry.voice`,
-- `entry.phrase`, `entry.sound`) still comes first.
--   sound  = "voice" (read out), "effect" (a sound effect instead of the voice, when the
--            text first shows and at its time) or "none"
--   voice  = a recorded voice or "tts" (nil: the default of the Audio tab)
--   effect = a sound key (ns.GetSounds)
--   prefix = { on, word = "auto" / "cast" / "use", say }: a word before the name
--   name   = { say }: the name is always shown; `say` = also read out
--   count  = { on, seconds, say }: the countdown, and how long
--   suffix = { on, word = "auto" / "cast" / "use" / "zero", say }: a word at its time
-- `say` on a part: "Text + sound" (true) or "Text" (false).

ns.LOOK_EFFECT = "RAID_WARNING"

local function FreshLook()
	return {
		sound = "voice",
		prefix = { on = false, word = "auto", say = true },
		name = { say = true },
		count = { on = true, seconds = 5, say = true },
		suffix = { on = true, word = "auto", say = true },
	}
end

local function CopyLook(look)
	local copy = {}
	for key, value in pairs(look) do
		if type(value) == "table" then
			copy[key] = {}
			for k, v in pairs(value) do copy[key][k] = v end
		else
			copy[key] = value
		end
	end
	return copy
end

local function FillLook(look)
	local fresh = FreshLook()
	look.sound = look.sound or fresh.sound
	for _, part in ipairs({ "prefix", "name", "count", "suffix" }) do
		look[part] = look[part] or fresh[part]
		local own, usual = look[part], fresh[part]
		if type(own) == "table" and type(usual) == "table" then
			for key, value in pairs(usual) do
				if own[key] == nil then own[key] = value end
			end
		end
	end
	return look
end

--- The look a spell gets when it has none of its own (the "Default" row).
function ns.DefaultLook()
	if not ns.db.look then
		ns.db.look = FreshLook() -- (countdown 5 s: the user, 2026-12-15)
	end
	return FillLook(ns.db.look)
end

-- Externals cast on a tank (the user, 2027-01-01) have one look together, kept under this
-- word in place of a spell ID. Whether they are announced: `ns.db.tankExternals` (nil = yes).
ns.EXTERNALS = "externals"

function ns.AnnouncesExternals()
	return ns.IsTankSpec() and ns.db.tankExternals ~= false
end

--- What an entry is, for its look: a spell ID, minus an item ID, or nil (texts).
function ns.LookID(entry)
	if entry.external then return ns.EXTERNALS end
	if entry.kind == "spell" then
		if ns.IsDefensive(entry) then
			local pick = ns.picked[entry]
			return (pick ~= false and pick) or entry.spellID
		end
		return entry.spellID
	elseif entry.kind == "item" and entry.itemID then
		return -entry.itemID
	end
end

--- The look the player set for a spell or item of the current spec, or nil.
function ns.OwnLook(id)
	local looks = ns.db.looks and ns.db.looks[ns.GetSpecID() or 0]
	local look = looks and id and looks[id]
	return look and FillLook(look) or nil
end

function ns.LookOf(id)
	return ns.OwnLook(id) or ns.DefaultLook()
end

function ns.Look(entry)
	return ns.LookOf(ns.LookID(entry))
end

--- The spell's own look, made from the default the first time (to change it).
function ns.EditLook(id)
	local own = ns.OwnLook(id)
	if own then return own end
	ns.db.looks = ns.db.looks or {}
	local specID = ns.GetSpecID() or 0
	ns.db.looks[specID] = ns.db.looks[specID] or {}
	own = FillLook(CopyLook(ns.DefaultLook()))
	ns.db.looks[specID][id] = own
	return own
end

--- Back to the default.
function ns.ClearLook(id)
	local looks = ns.db.looks and ns.db.looks[ns.GetSpecID() or 0]
	if looks then looks[id] = nil end
end

--- "Cast", "Use" or "0": the word of a part ("prefix" / "suffix") of the entry's look as
--- text, or nil when the part is off.
ns.LOOK_WORDS = { cast = "Cast", use = "Use", zero = "0" }

function ns.LookWord(entry, part)
	if entry.kind ~= "spell" and entry.kind ~= "item" then return nil end
	-- (No word before the name any more: the name is followed by "in 5"; the user, 2026-12-15.)
	if part == "prefix" then return nil end
	local p = ns.Look(entry)[part]
	if not p.on then return nil end
	local word = p.word
	if word == "auto" then
		local id = ns.LookID(entry)
		word = (entry.kind == "item" or (id and id < 0)) and "use" or "cast"
	end
	return ns.LOOK_WORDS[word] and word or nil
end

--- The sound effect of an entry's look at one of its two moments: "name" (the text first
--- shows) or "suffix" (its time). Nothing with the voice, and nothing with "none".
function ns.PlayLookSound(entry, part)
	local look = ns.Look(entry)
	if look.sound ~= "effect" or not look[part].say then return end
	if part == "suffix" and not look.suffix.on then return end
	ns.PlaySoundKey(look.effect or ns.LOOK_EFFECT)
end

function ns.WarnSeconds(entry)
	if entry.warn ~= nil then return entry.warn end
	local count = ns.Look(entry).count
	return count.on and count.seconds or 0
end

function ns.EarlySeconds(entry)
	return entry.early or 0
end

--- Phase of `entry` with `remaining` seconds left until its time.
function ns.EntryPhase(entry, remaining)
	if remaining <= 0 then return "now" end
	local warn = ns.WarnSeconds(entry)
	if warn > 0 and remaining <= warn then return "countdown" end
	local early = ns.EarlySeconds(entry)
	if early > 0 and remaining <= early then return "early" end
	return "queued"
end

--------------------------------------------------------------------------------
-- Timelines
--

ns.KIND_LABELS = {
	dummy = "Target dummy",
	custom = "Custom",
	raid = "Raid timeline",
	note = "Raid note",
}

-- Raid difficulties a timeline or note can be made for (one per timeline).
ns.DIFFICULTIES = {
	{ id = 17, name = "LFR", short = "LFR" },
	{ id = 14, name = "Normal", short = "N" },
	{ id = 15, name = "Heroic", short = "H" },
	{ id = 16, name = "Mythic", short = "M" },
}

function ns.GetDifficulty(id)
	for _, d in ipairs(ns.DIFFICULTIES) do
		if d.id == id then return d end
	end
	return { id = id, name = tostring(id), short = "?" }
end

--- Boss of the current raid by ENCOUNTER_START id (from GameData.lua).
function ns.GetBoss(encounterID)
	for _, boss in ipairs(ns.GameData.raid.bosses) do
		if boss.encounterID == encounterID then return boss end
	end
end

-- The dungeon journal's text of a boss ability for one difficulty (the user, 2026-12-15:
-- the game's spell tooltip has not the Mythic figures outside the raid, and a plan is made
-- outside it). The journal gives the text of the difficulty it is set to, anywhere: it is
-- set for a moment, read, and set back. Kept for the session per boss and difficulty.
local journalTexts = {}

local function ReadJournal(journalID, difficultyID)
	if not (EJ_GetEncounterInfo and EJ_SetDifficulty and C_EncounterJournal and C_EncounterJournal.GetSectionInfo) then return nil end
	local texts = { spells = {}, names = {}, count = 0 }
	local before = EJ_GetDifficulty and EJ_GetDifficulty() or nil
	local ok = pcall(function()
		local _, _, _, root, _, instanceID = EJ_GetEncounterInfo(journalID)
		-- A difficulty is taken only for the instance the journal has selected.
		if instanceID and EJ_SelectInstance then EJ_SelectInstance(instanceID) end
		EJ_SetDifficulty(difficultyID)
		local pending, seen = { root }, 0
		while #pending > 0 and seen < 400 do
			local id = table.remove(pending)
			local info = id and C_EncounterJournal.GetSectionInfo(id)
			seen = seen + 1
			if info then
				if info.siblingSectionID then table.insert(pending, info.siblingSectionID) end
				if not info.filteredByDifficulty then
					if info.firstChildSectionID then table.insert(pending, info.firstChildSectionID) end
					local text = info.description
					if text and text ~= "" then
						text = text:gsub("%$bullet;", "- ")
						if info.spellID and info.spellID > 0 then texts.spells[info.spellID] = text end
						if info.title then texts.names[info.title:lower()] = text end
						texts.count = texts.count + 1
					end
				end
			end
		end
	end)
	if before and before ~= difficultyID then pcall(EJ_SetDifficulty, before) end
	return ok and texts.count > 0 and texts or nil
end

--- The journal's description of `spellID` (or of the ability called `name`) on this boss
--- and difficulty, or nil when the journal has none (then the game's spell tooltip is shown).
function ns.JournalText(encounterID, difficultyID, spellID, name)
	local boss = ns.GetBoss(encounterID)
	if not boss or not boss.journalID or not difficultyID then return nil end
	local key = boss.journalID .. ":" .. difficultyID
	if journalTexts[key] == nil then
		journalTexts[key] = ReadJournal(boss.journalID, difficultyID) or false
		-- (Nothing read: the journal's data may not be loaded yet. Try again next time.)
		if not journalTexts[key] then
			journalTexts[key] = nil
			return nil
		end
	end
	local texts = journalTexts[key]
	return texts and (texts.spells[spellID] or (name and texts.names[name:lower()])) or nil
end

function ns.PlayerName()
	return (UnitName("player"))
end

--- Create and store a timeline. Raid timelines and notes need a boss and difficulty.
function ns.CreateTimeline(kind, encounterID, difficultyID)
	local count = 0
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == kind then count = count + 1 end
	end
	local timeline = {
		id = ns.NewId(),
		kind = kind,
		name = ns.KIND_LABELS[kind] .. " " .. (count + 1),
		enabled = (kind ~= "custom") and count == 0,
		specID = nil,
		length = 300,
		entries = {},
	}
	if kind == "raid" or kind == "note" then
		local boss = ns.GetBoss(encounterID)
		timeline.encounterID = encounterID
		timeline.difficultyID = difficultyID or 15
		timeline.phases = ns.DefaultPhases(encounterID, timeline.difficultyID)
		ns.SyncLength(timeline)
		timeline.name = (boss and boss.name or "Boss") .. " " .. ns.GetDifficulty(timeline.difficultyID).name
		if kind == "note" then
			timeline.name = timeline.name .. " note"
			-- Identity that survives sending: an updated note replaces the old one.
			timeline.key = (ns.PlayerName() or "?") .. "-" .. timeline.id .. "-" .. math.floor(GetServerTime())
			timeline.author = ns.PlayerName()
			-- A new note starts with everyone in the active raid roster; add and remove from there.
			timeline.players = ns.Roster and ns.Notes.CopyPlayers(ns.Roster.Players()) or {}
		end
		-- Only one active timeline (and one active note) per boss and difficulty.
		timeline.enabled = ns.FindActive(kind, encounterID, timeline.difficultyID) == nil
	end
	table.insert(ns.db.timelines, timeline)
	return timeline
end

--------------------------------------------------------------------------------
-- Phases
--
-- Raid timelines and notes are split into phases. Entry times count from the start
-- of their phase (entry.phase, 1 when missing). Each phase has an expected length;
-- in a fight the boss mod's stage changes start the next phase for real.

ns.MAX_PHASES = 9
local STAGE_LENGTH, INTERMISSION_LENGTH, SINGLE_LENGTH = 180, 45, 420

function ns.IsPhased(timeline)
	return timeline.kind == "raid" or timeline.kind == "note"
end

--- Suggested phases for a boss, from the dungeon journal's stage headers. Where logged
--- kills (BossData.lua) show that a phase of this boss and difficulty starts on a timer,
--- it is marked `fixed` and the phase before it gets the real length: such a phase starts
--- where the earlier ones end, and its times are shown on the fight's clock.
function ns.DefaultPhases(encounterID, difficultyID)
	local boss = ns.GetBoss(encounterID)
	local list = {}
	for _, p in ipairs(boss and boss.phases or {}) do
		local length = p.name == "Intermission" and INTERMISSION_LENGTH or STAGE_LENGTH
		table.insert(list, { name = p.name, length = length })
	end
	if #list == 0 then list[1] = { name = "Fight", length = SINGLE_LENGTH } end
	local data = ns.BossData and ns.BossData[encounterID]
	data = data and difficultyID and data[difficultyID]
	if data and #data.phases == #list then
		for i = 2, #list do
			if data.phases[i].fixed and data.phases[i - 1].fixed then
				list[i].fixed = true
				list[i - 1].length = math.max(5, data.phases[i].start - data.phases[i - 1].start)
			end
		end
	end
	return list
end

--- Boss abilities the player has hidden on the track, per boss and difficulty (theirs
--- alone, never sent): { spells = { [spellID] = true }, casts = { [ability.key] = true } }.
local function BossHiddenSet(timeline, create)
	local e, d = timeline.encounterID, timeline.difficultyID
	if not e or not d then return nil end
	local all = ns.db.bossHidden
	if not all then
		if not create then return nil end
		all = {}
		ns.db.bossHidden = all
	end
	if not all[e] and create then all[e] = {} end
	local byBoss = all[e]
	if not byBoss then return nil end
	if not byBoss[d] and create then byBoss[d] = { spells = {}, casts = {} } end
	return byBoss[d]
end

--- "spell" when every cast of the ability is hidden, "cast" when only this one, else nil.
function ns.BossAbilityHidden(timeline, ability)
	local set = BossHiddenSet(timeline)
	if not set then return nil end
	if set.spells[ability.spellID] then return "spell" end
	if set.casts[ability.key] then return "cast" end
	return nil
end

--- Hide an ability: every cast of it (scope "spell") or this cast only ("cast").
function ns.HideBossAbility(timeline, ability, scope)
	local set = BossHiddenSet(timeline, true)
	if not set then return end
	if scope == "cast" then set.casts[ability.key] = true else set.spells[ability.spellID] = true end
end

--- Show an ability again, however it was hidden.
function ns.ShowBossAbility(timeline, ability)
	local set = BossHiddenSet(timeline)
	if not set then return end
	set.spells[ability.spellID] = nil
	set.casts[ability.key] = nil
end

--- The boss's own abilities during one phase of a raid timeline or note, in time order:
--- { time, spellID, name, source, approx }. They come from BossData.lua (worked out from
--- logged kills) and exist only for some bosses and difficulties. When the timeline has
--- the boss's phases, the times count from the start of the phase. When it is one long
--- fight, they count from the pull, and `approx` marks those after a phase change that
--- is not on a timer. (Times are from the phase start; the editor adds ns.PhaseOffset.) A timeline with phases of its own making gets none.
function ns.BossAbilities(timeline, phaseIndex)
	local data = ns.BossData and timeline.encounterID and ns.BossData[timeline.encounterID]
	data = data and data[timeline.difficultyID]
	local list = {}
	if not data then return list end
	local phases = ns.GetPhases(timeline)
	if #phases == #data.phases then
		for _, a in ipairs(data.abilities) do
			if a.phase == (phaseIndex or 1) then
				table.insert(list, { time = a.time, spellID = a.spellID, name = a.name, source = a.source,
					key = a.phase .. ":" .. a.time .. ":" .. a.spellID })
			end
		end
	elseif #phases == 1 then
		local approx, loose = {}, false
		for i, p in ipairs(data.phases) do
			loose = loose or not p.fixed
			approx[i] = loose
		end
		for _, a in ipairs(data.abilities) do
			table.insert(list, { time = data.phases[a.phase].start + a.time, spellID = a.spellID, name = a.name,
				source = a.source, approx = approx[a.phase] or nil, key = a.phase .. ":" .. a.time .. ":" .. a.spellID })
		end
	end
	table.sort(list, function(a, b)
		if a.time ~= b.time then return a.time < b.time end
		return a.spellID < b.spellID
	end)
	return list
end

--- The windows where the raid takes the most damage during one phase of a raid timeline
--- or note, in time order: { time, stop, level ("extreme" / "large"), bars, abilities =
--- { names of what the boss casts then }, approx }. From PlanData.lua (measured in
--- logged kills), so only for the bosses and difficulties that are analysed. Placed like
--- ns.BossAbilities: per phase where the timeline has the boss's phases, from the pull
--- where it is one long fight, none where the phases are of the leader's own making.
function ns.DamageWindows(timeline, phaseIndex)
	local plan = ns.PlanData and timeline.encounterID and ns.PlanData[timeline.encounterID]
	plan = plan and plan[timeline.difficultyID]
	local list = {}
	if not plan then return list end
	local boss = ns.BossData and ns.BossData[timeline.encounterID]
	boss = boss and boss[timeline.difficultyID]
	local phases = ns.GetPhases(timeline)
	local perPhase = #phases == #plan.curve
	if not perPhase and #phases ~= 1 then return list end
	local starts, total, loose = {}, 0, false
	for i, curve in ipairs(plan.curve) do
		local fixed = not boss or not boss.phases[i] or boss.phases[i].fixed
		loose = loose or not fixed
		starts[i] = { at = total, approx = loose }
		total = total + curve.length
	end
	for _, w in ipairs(plan.windows) do
		if not perPhase or w.phase == (phaseIndex or 1) then
			local names, seen = {}, {}
			-- What does the damage (the logs say which abilities), else what is cast there.
			for _, spellID in ipairs(w.causes or {}) do
				local name = C_Spell.GetSpellName(spellID)
				if name and not seen[name] then
					seen[name] = true
					table.insert(names, name)
				end
			end
			local caused = #names > 0
			for _, a in ipairs(not caused and boss and boss.abilities or {}) do
				-- What is cast in the window, or up to 3 s before it (the cast that causes it).
				if a.phase == w.phase and a.time >= w.start - 3 and a.time <= w.stop and not seen[a.name] then
					seen[a.name] = true
					table.insert(names, a.name)
				end
			end
			local offset = perPhase and 0 or starts[w.phase].at
			table.insert(list, { time = offset + w.start, stop = offset + w.stop, level = w.level, bars = w.bars, raw = w.raw,
				abilities = names, caused = caused, approx = (not perPhase and starts[w.phase].approx) or nil, phase = w.phase })
		end
	end
	table.sort(list, function(a, b) return a.time < b.time end)
	return list
end

--- The phases of a timeline. Timelines without phases have one phase, the whole fight.
function ns.GetPhases(timeline)
	if not timeline.phases then
		if not ns.IsPhased(timeline) then
			return { { name = "Fight", length = timeline.length } }
		end
		timeline.phases = { { name = "Fight", length = timeline.length } } -- older saved data
	end
	return timeline.phases
end

function ns.SyncLength(timeline)
	if not timeline.phases then return end
	local total = 0
	for _, p in ipairs(timeline.phases) do total = total + p.length end
	timeline.length = total
end

function ns.PhaseLength(timeline, index)
	local phase = ns.GetPhases(timeline)[index or 1]
	return phase and phase.length or timeline.length
end

--- Expected start of a phase, in seconds from the pull.
function ns.PhaseStart(timeline, index)
	local start = 0
	local phases = ns.GetPhases(timeline)
	for i = 1, math.min((index or 1) - 1, #phases) do start = start + phases[i].length end
	return start
end

--- Expected time of an entry from the pull.
function ns.AbsoluteTime(timeline, entry)
	return ns.PhaseStart(timeline, entry.phase) + entry.time
end

--- What is added to an entry's time when it is shown: a phase on a timer (`fixed`) shows
--- the fight's clock, so the seconds from the pull to its start; other phases show their
--- own clock from 0:00. Stored times always count from the start of the phase.
function ns.PhaseOffset(timeline, index)
	local phase = timeline.phases and timeline.phases[index or 1]
	return phase and phase.fixed and ns.PhaseStart(timeline, index) or 0
end

--- Is this phase shown on the fight's clock? (A phase on a timer, or the first phase
--- when the second is one.)
function ns.OnFightClock(timeline, index)
	local phases = timeline.phases
	if not phases then return false end
	index = index or 1
	if phases[index] and phases[index].fixed then return true end
	return index == 1 and phases[2] ~= nil and phases[2].fixed == true
end

--- "1:10", or "P2 1:10" when the timeline has more than one phase. A phase on the
--- fight's clock needs no phase in front of it.
function ns.FormatPhaseTime(timeline, phase, t)
	if ns.OnFightClock(timeline, phase) then
		return ns.FormatTime(t + ns.PhaseOffset(timeline, phase))
	end
	if #ns.GetPhases(timeline) > 1 then
		return "P" .. (phase or 1) .. " " .. ns.FormatTime(t)
	end
	return ns.FormatTime(t)
end

--- Phase index and time in it for a time from the pull (expected phase lengths).
function ns.SplitTime(timeline, absolute)
	local phases = ns.GetPhases(timeline)
	local start = 0
	for i, p in ipairs(phases) do
		if absolute < start + p.length or i == #phases then return i, absolute - start end
		start = start + p.length
	end
	return 1, absolute
end

--- Add a phase after `index`; returns its index.
function ns.AddPhase(timeline, index)
	local phases = ns.GetPhases(timeline)
	if #phases >= ns.MAX_PHASES then return nil end
	index = (index or #phases) + 1
	table.insert(phases, index, { name = "Phase " .. index, length = STAGE_LENGTH })
	for _, e in ipairs(timeline.entries) do
		if (e.phase or 1) >= index then e.phase = (e.phase or 1) + 1 end
	end
	ns.SyncLength(timeline)
	return index
end

--- Remove a phase and its entries. The last phase cannot be removed.
function ns.RemovePhase(timeline, index)
	local phases = ns.GetPhases(timeline)
	if #phases <= 1 then return false end
	table.remove(phases, index)
	for i = #timeline.entries, 1, -1 do
		local e = timeline.entries[i]
		local p = e.phase or 1
		if p == index then
			table.remove(timeline.entries, i)
		elseif p > index then
			e.phase = p - 1
		end
	end
	ns.SyncLength(timeline)
	return true
end

--- The enabled timeline of `kind` for a boss and difficulty, if any.
function ns.FindActive(kind, encounterID, difficultyID)
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == kind and tl.enabled and tl.encounterID == encounterID and tl.difficultyID == difficultyID then
			return tl
		end
	end
end

--- Enable `timeline` and disable others of the same kind for the same boss and difficulty.
function ns.SetActive(timeline, enabled)
	if enabled and (timeline.kind == "raid" or timeline.kind == "note") then
		for _, tl in ipairs(ns.db.timelines) do
			if tl ~= timeline and tl.kind == timeline.kind and tl.encounterID == timeline.encounterID
				and tl.difficultyID == timeline.difficultyID then
				tl.enabled = false
			end
		end
	end
	timeline.enabled = enabled
end

function ns.DeleteTimeline(timeline)
	if ns.Engine:IsTimelineRunning(timeline) then
		ns.Engine:Stop("deleted")
	end
	for i, tl in ipairs(ns.db.timelines) do
		if tl == timeline then
			table.remove(ns.db.timelines, i)
			break
		end
	end
	if ns.db.control.selected == timeline.id then
		ns.db.control.selected = nil
	end
	ns:Send("TIMELINES_CHANGED")
end

function ns.GetTimelineById(id)
	for _, tl in ipairs(ns.db.timelines) do
		if tl.id == id then return tl end
	end
end

function ns.SpecMatches(timeline)
	return timeline.specID == nil or timeline.specID == ns.GetSpecID()
end

function ns.AddEntry(timeline, entry)
	entry.id = ns.NewId()
	table.insert(timeline.entries, entry)
	ns.SortEntries(timeline)
	return entry
end

function ns.RemoveEntry(timeline, entry)
	for i, e in ipairs(timeline.entries) do
		if e == entry then
			table.remove(timeline.entries, i)
			return
		end
	end
end

function ns.SortEntries(timeline)
	table.sort(timeline.entries, function(a, b)
		local pa, pb = a.phase or 1, b.phase or 1
		if pa ~= pb then return pa < pb end
		if a.time == b.time then return a.id < b.id end
		return a.time < b.time
	end)
end

--------------------------------------------------------------------------------
-- Slash command
--

SLASH_CRITREMINDER1 = "/cr"
SLASH_CRITREMINDER2 = "/critreminder"
SLASH_CRITREMINDER3 = "/mr" -- old name, kept so muscle memory still works
-- Commands another addon adds to /cr: [word] = { run = function(arg), help = "what it does" }.
ns.commands = {}
SlashCmdList.CRITREMINDER = function(input)
	local cmd, arg = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
	cmd = (cmd or ""):lower()
	if cmd == "" then
		ns.Editor:Toggle()
	elseif cmd == "unlock" or cmd == "lock" then
		ns.Display:SetLocked(cmd == "lock")
	elseif cmd == "test" then
		ns.Display:ShowPreview()
	elseif cmd == "glow" then
		ns.TargetGlow.Test(arg ~= "" and arg or nil)
	elseif cmd == "control" then
		ns.Control:SetShown(true)
	elseif cmd == "stop" then
		ns.Engine:Stop("manual")
	elseif cmd == "phase" then
		if ns.Engine:NextPhase() then
			ns.Print("Phase " .. ns.Engine:GetPhase() .. " started.")
		else
			ns.Print("Nothing is running.")
		end
	elseif cmd == "death" then
		ns.Deaths.Open(arg:lower() == "last")
	elseif cmd == "deaths" then
		ns.DeathWindow:OpenPull()
	elseif cmd == "deathmacro" then
		if ns.Deaths.CreateMacro() then
			ns.Deaths.PickupMacro()
			ns.Print("The macro is on your cursor: drop it on an action bar. It opens your latest death.")
		end
	elseif cmd == "backuplog" then
		ns.Backup.PrintLog()
	elseif ns.commands[cmd] then
		ns.commands[cmd].run(arg)
	else
		ns.Print("/cr - open the editor")
		ns.Print("/cr unlock | lock - move the text, queue and control frame")
		ns.Print("/cr test - show example text and queue")
		ns.Print("/cr glow <name> - light up a player's raid frame, to see what it looks like when an external is meant for them")
		ns.Print("/cr control - show the small box with Open, and the controls of a custom timeline")
		ns.Print("/cr stop - stop the running timeline")
		ns.Print("/cr death - your death in the latest pull (/cr death last - your latest death, whichever pull)")
		ns.Print("/cr deaths - everybody's deaths in the latest boss pull")
		ns.Print("/cr deathmacro - make a macro of it for an action bar")
		ns.Print("/cr phase - start the next phase now (normally BigWigs or DBM does this)")
		ns.Print("/cr backuplog - Healer backup: how many addons came to the same plan, fight by fight")
		local more = {}
		for word, command in pairs(ns.commands) do table.insert(more, "/cr " .. word .. " " .. command.help) end
		table.sort(more)
		for _, text in ipairs(more) do ns.Print(text) end
	end
end
