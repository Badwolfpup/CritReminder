-- Target glow: when a raid note plans an external for you, the raid frame of the player it
-- is meant for lights up on your screen, so you see at once who to cast it on (the user,
-- 2026-12-22). Only the caster sees it.
--
-- It lights up LEAD seconds before the time and goes out when the spell is cast, or LATE
-- seconds after the time if it is not.
--
-- No raid frame addon is known by name. Whatever draws the frames (the game's own,
-- Ellesmere UI, ElvUI, Grid2, Cell, VuhDo ...), what one clicks on is a button that carries
-- the unit it stands for ("raid7", "party2"): that is how the game casts on a click. So
-- every button on screen is looked through for such a unit, and the glow is a frame of our
-- own laid over it; nothing of the other addon is changed.
--
-- Frames change players when the raid is re-sorted, so who a button stands for is asked
-- again all the time while it glows, never remembered. The names of players in one's own
-- group are not secret, not in a boss fight either.
local _, ns = ...

local TargetGlow = {}
ns.TargetGlow = TargetGlow

TargetGlow.LEAD = 3 -- seconds before the time (the user, 2026-12-22: not from the countdown's start)
TargetGlow.LATE = 5 -- seconds after it, when the spell is not cast
local LOOK_AHEAD = 10 -- the frames are searched this long before the time
local USED = 15 -- a cast this long before the time counts as the planned one: no glow
local PER_FRAME = 300 -- frames looked at per screen update, so the search is never felt
local REFRESH = 0.1
local RESCAN = 2 -- seconds between searches while nobody's frame is found

local COLOR = { 1, 0.82, 0.1 }
local EDGE, OUTSIDE = 3, 2 -- the solid border: its width, and how much of it lies outside the frame
local FADE = { 0.6, 0.42, 0.28, 0.16, 0.08 } -- inside it, 2 px each

local buttons = {} -- [button] = true: every unit button found
local active = {} -- [entry] = { target, spell, untilTime }
local searched = {} -- [entry] = true: the frames were searched for its glow
local lastCast = {} -- [spell name] = GetTime() of the latest own cast
local glows = {} -- [button] = the glow that lies over it
local pool = {}
local stack -- frames left to look at while a search runs
local nextScan, sinceRefresh = 0, 0

local ticker = CreateFrame("Frame")

local function Secret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

--------------------------------------------------------------------------------
-- Whose frame is it?
--

--- The group unit a button stands for ("raid7", "party2"), or nil. The player's own frame,
--- target frames, boss frames and so on carry other units and are not raid frames.
local function GroupUnit(button)
	local ok, unit = pcall(button.GetAttribute, button, "unit")
	if not ok or Secret(unit) or type(unit) ~= "string" then
		ok, unit = pcall(SecureButton_GetUnit, button) -- a unit given by the button's parent
		if not ok or Secret(unit) or type(unit) ~= "string" then return nil end
	end
	unit = unit:lower()
	return (unit:match("^raid%d+$") or unit:match("^party%d+$")) and unit or nil
end

local function Split(name)
	local short, realm = name:lower():match("^([^-]+)%-?(.*)$")
	return short, realm and realm:gsub("[%s']", "") or ""
end

--- Is the unit the player called `target` ("Name" or "Name-Realm")? The realm counts only
--- when both are known.
local function IsPlayer(unit, target)
	local ok, name, realm = pcall(UnitName, unit)
	if not ok or Secret(name) or Secret(realm) or type(name) ~= "string" then return false end
	local short, home = Split(target)
	if name:lower() ~= short then return false end
	realm = type(realm) == "string" and realm:lower():gsub("[%s']", "") or ""
	return home == "" or realm == "" or home == realm
end

--- Can the player see the frame? Addons with raid frames of their own often leave the
--- game's in place, fully transparent. (A secret alpha is an addon fading a frame by
--- range: that one is in use.)
local function Seen(button)
	local ok, visible = pcall(button.IsVisible, button)
	if not ok or Secret(visible) or not visible then return false end
	local okAlpha, alpha = pcall(button.GetEffectiveAlpha, button)
	return not okAlpha or Secret(alpha) or type(alpha) ~= "number" or alpha > 0.05
end

--------------------------------------------------------------------------------
-- The search, a little per screen update
--

local function Children(frame)
	for _, child in ipairs({ frame:GetChildren() }) do
		if type(child) == "table" then stack[#stack + 1] = child end
	end
end

local function Look(frame)
	if frame:IsForbidden() then return end
	if frame.CanBeAccessedInContext and not frame:CanBeAccessedInContext() then return end
	local kind = frame:GetObjectType()
	if kind == "Frame" or kind == "Button" then Children(frame) end
	if kind == "Button" and frame:GetAttribute("type") ~= "cancelaura" and GroupUnit(frame) then
		buttons[frame] = true
	end
end

local function ScanStep()
	for _ = 1, PER_FRAME do
		local frame = table.remove(stack)
		if not frame then
			stack = nil
			return
		end
		pcall(Look, frame) -- a frame that refuses is passed over
	end
end

--------------------------------------------------------------------------------
-- The glow
--

local function CreateGlow()
	local glow = CreateFrame("Frame", nil, UIParent)
	glow:EnableMouse(false)
	local function Ring(inset, width, alpha)
		local function Side(...)
			local t = glow:CreateTexture(nil, "OVERLAY")
			t:SetColorTexture(COLOR[1], COLOR[2], COLOR[3], alpha)
			for _, p in ipairs({ ... }) do t:SetPoint(p[1], glow, p[1], p[2], p[3]) end
			return t
		end
		Side({ "TOPLEFT", inset, -inset }, { "TOPRIGHT", -inset, -inset }):SetHeight(width)
		Side({ "BOTTOMLEFT", inset, inset }, { "BOTTOMRIGHT", -inset, inset }):SetHeight(width)
		Side({ "TOPLEFT", inset, -inset - width }, { "BOTTOMLEFT", inset, inset + width }):SetWidth(width)
		Side({ "TOPRIGHT", -inset, -inset - width }, { "BOTTOMRIGHT", -inset, inset + width }):SetWidth(width)
	end
	Ring(0, EDGE, 1)
	for i, alpha in ipairs(FADE) do Ring(EDGE + (i - 1) * 2, 2, alpha) end

	local pulse = glow:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local alpha = pulse:CreateAnimation("Alpha")
	alpha:SetFromAlpha(1)
	alpha:SetToAlpha(0.45)
	alpha:SetDuration(0.35)
	glow.pulse = pulse
	return glow
end

local function PlaceOver(glow, button)
	glow:ClearAllPoints()
	glow:SetPoint("TOPLEFT", button, "TOPLEFT", -OUTSIDE, OUTSIDE)
	glow:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", OUTSIDE, -OUTSIDE)
	glow:SetFrameStrata(button:GetFrameStrata())
	glow:SetFrameLevel(math.min(9000, button:GetFrameLevel() + 50))
end

local function Release(button)
	local glow = glows[button]
	glows[button] = nil
	glow.pulse:Stop()
	glow:Hide()
	glow:ClearAllPoints()
	pool[#pool + 1] = glow
end

--- Lay a glow over every visible frame of a player who is a target now, and take the
--- others away. Returns whether every target has one.
local function Refresh()
	local wanted, found = {}, {}
	for button in pairs(buttons) do
		local unit = Seen(button) and GroupUnit(button)
		if unit then
			for entry, info in pairs(active) do
				if IsPlayer(unit, info.target) then wanted[button], found[entry] = true, true end
			end
		end
	end
	for button in pairs(glows) do
		if not wanted[button] then Release(button) end
	end
	for button in pairs(wanted) do
		if not glows[button] then
			local glow = table.remove(pool) or CreateGlow()
			if pcall(PlaceOver, glow, button) then
				glows[button] = glow
				glow:Show()
				glow.pulse:Play()
			else
				glow:Hide()
				pool[#pool + 1] = glow
				buttons[button] = nil -- a frame nothing may be laid over
			end
		end
	end
	for entry in pairs(active) do
		if not found[entry] then return false end
	end
	return true
end

local function OnUpdate(_, elapsed)
	if stack then ScanStep() end
	sinceRefresh = sinceRefresh + elapsed
	if sinceRefresh >= REFRESH then
		sinceRefresh = 0
		local now = GetTime()
		for entry, info in pairs(active) do
			if now >= info.untilTime then active[entry] = nil end
		end
		if not Refresh() and not stack and now >= nextScan then TargetGlow.Scan() end
	end
	if not stack and next(active) == nil then ticker:SetScript("OnUpdate", nil) end
end

--------------------------------------------------------------------------------
-- Used by the engine
--

--- Search the screen for unit buttons.
function TargetGlow.Scan()
	stack = { UIParent }
	nextScan = GetTime() + RESCAN
	ticker:SetScript("OnUpdate", OnUpdate)
end

local function SpellName(spellID)
	return C_Spell.GetSpellName(spellID) or spellID
end

local function Light(key, target, spell, untilTime)
	active[key] = { target = target, spell = spell, untilTime = untilTime }
	sinceRefresh = REFRESH
	ticker:SetScript("OnUpdate", OnUpdate)
end

--- Every tick for an entry that has not come to its time: `remaining` seconds are left.
function TargetGlow.Offer(entry, remaining, expires)
	if not entry.target or remaining <= 0 or remaining > LOOK_AHEAD or not ns.db.display.targetGlow then return end
	if not searched[entry] then
		searched[entry] = true
		TargetGlow.Scan()
	end
	if remaining > TargetGlow.LEAD or active[entry] then return end
	local spell = SpellName(entry.spellID)
	if lastCast[spell] and GetTime() - lastCast[spell] < USED then return end -- cast already, a little early
	Light(entry, entry.target, spell, expires + TargetGlow.LATE)
end

--- The entry is gone or has moved in time.
function TargetGlow.Stop(entry)
	searched[entry] = nil
	if active[entry] then
		active[entry] = nil
		Refresh()
	end
end

function TargetGlow.StopAll()
	for entry in pairs(searched) do searched[entry] = nil end
	for entry in pairs(active) do active[entry] = nil end
	Refresh()
end

--- /cr glow <name>: light up a player's frame for a while, to see that it works with the
--- raid frames in use. Without a name: the player one has as target.
function TargetGlow.Test(name)
	name = name or UnitName("target")
	if not IsInGroup() or type(name) ~= "string" or Secret(name) then
		ns.Print("Glow test: be in a group and type /cr glow <name>, or have a player of the group as your target.")
		return
	end
	TargetGlow.Scan()
	Light("test", name, nil, GetTime() + 8)
	C_Timer.After(4, function()
		local list = {}
		for button in pairs(glows) do
			local ok, unit = pcall(GroupUnit, button)
			if ok and unit and IsPlayer(unit, name) then
				table.insert(list, button:GetName() or "a frame without a name")
			end
		end
		if #list > 0 then
			ns.Print("Glow test: " .. name .. " is lit up on " .. table.concat(list, ", ") .. ".")
		else
			ns.Print("Glow test: no raid frame of " .. name .. " was found on your screen.")
		end
	end)
end

ns:OnInit(function()
	local casts = CreateFrame("Frame")
	casts:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	-- By name: a talent can give the spell another ID when it is cast.
	casts:SetScript("OnEvent", function(_, _, _, _, spellID)
		if Secret(spellID) or type(spellID) ~= "number" then return end
		local spell = SpellName(spellID)
		lastCast[spell] = GetTime()
		local changed
		for entry, info in pairs(active) do
			if info.spell == spell then
				active[entry] = nil
				changed = true
			end
		end
		if changed then Refresh() end
	end)
end)
