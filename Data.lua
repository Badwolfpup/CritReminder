-- Static data: classes and specs, suggested spells, fonts and sounds.
local _, ns = ...

--------------------------------------------------------------------------------
-- Classes and specs (read from the game, so every class works)
--

--- Specs of the player's own class: { { id, name }, ... }
function ns.GetPlayerSpecs()
	local list = {}
	for i = 1, (GetNumSpecializations() or 0) do
		local id, name = C_SpecializationInfo.GetSpecializationInfo(i)
		if id then table.insert(list, { id = id, name = name }) end
	end
	return list
end

function ns.GetSpecName(specID)
	if not specID then return "All specs" end
	local _, name = GetSpecializationInfoByID(specID)
	return name or tostring(specID)
end

--- All playable classes: { { id, token, name }, ... } sorted by name.
function ns.GetClasses()
	local list = {}
	for classID = 1, GetNumClasses() do
		local name, token, id = GetClassInfo(classID)
		if name and token then
			table.insert(list, { id = id or classID, token = token, name = name })
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

function ns.GetClassByToken(token)
	for _, class in ipairs(ns.GetClasses()) do
		if class.token == token then return class end
	end
end

--- Specs of a class: { { id, name, role }, ... }; role is "TANK", "HEALER" or "DAMAGER".
function ns.GetClassSpecs(classID)
	local list = {}
	for i = 1, (C_SpecializationInfo.GetNumSpecializationsForClassID(classID) or 0) do
		local id, name, _, _, role = GetSpecializationInfoForClassID(classID, i)
		if id then table.insert(list, { id = id, name = name, role = role }) end
	end
	return list
end

--- "|cffRRGGBBname|r" in the class colour, or the plain name.
function ns.ClassColored(token, text)
	local color = C_ClassColor and C_ClassColor.GetClassColor(token)
	if color then return color:WrapTextInColorCode(text) end
	return text
end

--------------------------------------------------------------------------------
-- Suggested spells (quick picks at the top of the spell picker)
--
-- The full list comes from the player's spellbook at runtime. Suggestions come from
-- GameData.lua (generated from game data by tools/gen_data.py): the class's
-- offensive and defensive spells and its healing/raid cooldowns.

local function Contains(list, value)
	for _, v in ipairs(list) do
		if v == value then return true end
	end
	return false
end

--- Suggested spell IDs for the player's class and spec (not filtered by known spells).
function ns.GetSuggestedSpellIDs()
	local _, classToken = UnitClass("player")
	local specID = ns.GetSpecID()
	local ids, seen = {}, {}
	local function Add(id)
		if not seen[id] then
			seen[id] = true
			table.insert(ids, id)
		end
	end
	local personal = ns.GameData.personal[classToken]
	if personal then
		for _, category in ipairs({ "offensive", "big", "defensive" }) do
			for _, id in ipairs(personal[category]) do Add(id) end
		end
	end
	local cooldowns = {}
	for id, cd in pairs(ns.GameData.cooldowns) do
		-- Utility spells are in the list for raid notes only: not a suggestion of what to plan.
		if cd.class == classToken and cd.kind ~= "utility" and (not cd.specs or Contains(cd.specs, specID)) then
			table.insert(cooldowns, id)
		end
	end
	table.sort(cooldowns)
	for _, id in ipairs(cooldowns) do Add(id) end
	return ids
end

ns.FONTS = {
	{ name = "Friz Quadrata (default)", path = "Fonts\\FRIZQT__.TTF" },
	{ name = "Arial Narrow", path = "Fonts\\ARIALN.TTF" },
	{ name = "Morpheus", path = "Fonts\\MORPHEUS.TTF" },
	{ name = "Skurri", path = "Fonts\\SKURRI.TTF" },
}

ns.OUTLINES = {
	{ name = "None", value = "" },
	{ name = "Thin outline", value = "OUTLINE" },
	{ name = "Thick outline", value = "THICKOUTLINE" },
	{ name = "Monochrome", value = "MONOCHROME,OUTLINE" },
}

-- Built-in sounds, keyed by SOUNDKIT name. Entries whose key is missing in the
-- current client are filtered out by ns.GetSounds().
local SOUND_CANDIDATES = {
	{ key = "RAID_WARNING", name = "Raid warning" },
	{ key = "READY_CHECK", name = "Ready check" },
	{ key = "ALARM_CLOCK_WARNING_3", name = "Alarm clock" },
	{ key = "UI_RAID_BOSS_WHISPER_WARNING", name = "Boss whisper" },
	{ key = "MAP_PING", name = "Map ping" },
	{ key = "IG_PLAYER_INVITE", name = "Invitation" },
	{ key = "TELL_MESSAGE", name = "Whisper" },
	{ key = "LEVEL_UP", name = "Level up" },
}

function ns.GetSounds()
	local list = { { key = "NONE", name = "No sound" } }
	for _, sound in ipairs(SOUND_CANDIDATES) do
		if SOUNDKIT[sound.key] then
			table.insert(list, sound)
		end
	end
	-- The addon's own sound files (SoundData.lua): made by a script, chosen by the user.
	for _, sound in ipairs(ns.SoundFiles or {}) do
		table.insert(list, sound)
	end
	return list
end

function ns.GetSoundName(key)
	if key == nil then return "Default" end
	for _, sound in ipairs(ns.GetSounds()) do
		if sound.key == key then return sound.name end
	end
	return key
end

function ns.PlaySoundKey(key)
	if not key or key == "NONE" then return end
	for _, sound in ipairs(ns.SoundFiles or {}) do
		if sound.key == key then
			PlaySoundFile("Interface\\AddOns\\CritReminder\\Media\\sounds\\" .. sound.file, "Master")
			return
		end
	end
	local kit = SOUNDKIT[key]
	if kit then
		PlaySound(kit, "Master")
	end
end
