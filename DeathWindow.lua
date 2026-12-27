-- The window that opens when you die (drawn in the design thread, approved by the user
-- 2026-12-27), and its page under Preferences. What it says comes from Deaths.lua.
--
-- It opens by itself at every death. When the pull is over it is updated where it is, or
-- opened again (db.deaths.reopen), now with the whole pull counted.
local _, ns = ...

local Window = {}
ns.DeathWindow = Window

local WIDTH = 500
local PAD = 14
local INNER = WIDTH - 2 * PAD
local ROW = 27 -- a hit
local TILE = 38 -- a defensive
local TOP = 32 -- under the title bar
local FOOTER = 66
local FOOTER_LOW = 32 -- without the buttons

local LOGCRAFT = "Want a more detailed death log? Live-log with Logcraft." -- (the user's approved words)
local ICONS = "Interface\\Icons\\"
local SKULL = ICONS .. "Ability_Rogue_FeignDeath"
local MELEE = ICONS .. "INV_Sword_04"
-- As in the game's own recap.
local ENVIRONMENT = {
	DROWNING = "spell_shadow_demonbreath", FALLING = "ability_rogue_quickrecovery", FIRE = "spell_fire_fire",
	LAVA = "spell_fire_fire", SLIME = "inv_misc_slime_01", FATIGUE = "ability_creature_cursed_05",
}

local W, C
local frame
local shown -- the death in the window; nil for "You didn't die"
local tiles, rows = {}, {}

local function Color(text, color)
	text:SetTextColor(color[1], color[2], color[3])
end

local function Text(parent, template, color, width)
	local text = W.Label(parent, "", template or "GameFontHighlight")
	Color(text, color or C.text)
	if width then
		text:SetWidth(width)
		text:SetWordWrap(true)
	end
	return text
end

local function HitIcon(hit)
	if hit.environment then return ICONS .. (ENVIRONMENT[hit.environment] or ENVIRONMENT.FATIGUE) end
	if hit.melee then return MELEE end
	return hit.spellID and C_Spell.GetSpellTexture(hit.spellID) or SKULL
end

--- A bordered icon.
local function Icon(parent, size)
	local icon = W.IconButton(parent, size)
	icon.border = W.Border(icon)
	return icon
end

local function SpellTip(self)
	if not (self.spellID or self.itemID) then return end
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	if self.itemID then GameTooltip:SetItemByID(self.itemID) else GameTooltip:SetSpellByID(self.spellID) end
	GameTooltip:Show()
end

--------------------------------------------------------------------------------
-- Building
--

local function Tile(i)
	local tile = tiles[i]
	if tile then return tile end
	tile = CreateFrame("Frame", nil, frame.body)
	tile:SetSize((INNER - 12) / 2, TILE)
	tile.icon = Icon(tile, 32)
	tile.icon:SetPoint("LEFT")
	tile.icon:SetScript("OnEnter", SpellTip)
	tile.icon:SetScript("OnLeave", GameTooltip_Hide)
	tile.unknown = Text(tile.icon, "GameFontNormalLarge", C.text)
	tile.unknown:SetPoint("CENTER")
	tile.unknown:SetText("?")
	tile.name = Text(tile, nil, C.text, (INNER - 12) / 2 - 44)
	tile.name:SetWordWrap(false)
	tile.name:SetPoint("TOPLEFT", tile.icon, "TOPRIGHT", 9, -1)
	tile.state = Text(tile, "GameFontHighlightSmall", C.muted, (INNER - 12) / 2 - 44)
	tile.state:SetWordWrap(false)
	tile.state:SetPoint("BOTTOMLEFT", tile.icon, "BOTTOMRIGHT", 9, 1)
	tiles[i] = tile
	return tile
end

local function RowTip(self)
	local hit = self.hit
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	if hit.spellID then
		GameTooltip:SetSpellByID(hit.spellID)
	else
		local name = ns.Deaths.HitName(hit)
		GameTooltip:AddLine(name:sub(1, 1):upper() .. name:sub(2), 1, 1, 1)
	end
	if hit.source then GameTooltip:AddLine("From " .. hit.source, C.muted[1], C.muted[2], C.muted[3]) end
	if hit.absorbed and hit.absorbed > 0 then
		GameTooltip:AddLine(ns.Deaths.Short(hit.absorbed) .. " of it was absorbed", C.muted[1], C.muted[2], C.muted[3])
	end
	if hit.avoidable then
		GameTooltip:AddLine(hit.avoidable == "list" and "Avoidable: on Crit Reminder's own list" or "Avoidable: marked by the game",
			C.dangerText[1], C.dangerText[2], C.dangerText[3])
	end
	GameTooltip:Show()
end

local BAR = 108
local NAME = INNER - 50 - 24 - 48 - BAR - 38 - 4 * 8

local function Row(i)
	local row = rows[i]
	if row then return row end
	row = CreateFrame("Frame", nil, frame.body)
	row:SetSize(WIDTH - 2, ROW)
	row:EnableMouse(true)
	row:SetScript("OnEnter", RowTip)
	row:SetScript("OnLeave", GameTooltip_Hide)
	row.kill = W.Fill(row, C.danger, 0.2)
	row.line = row:CreateTexture(nil, "BORDER")
	row.line:SetPoint("TOPLEFT", PAD, 0)
	row.line:SetPoint("TOPRIGHT", -PAD, 0)
	row.line:SetHeight(1)
	row.line:SetColorTexture(C.control[1], C.control[2], C.control[3], 1)
	row.time = Text(row, "GameFontHighlightSmall", C.gold, 50)
	row.time:SetPoint("LEFT", PAD - 1, 0)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(22, 22)
	row.icon:SetPoint("LEFT", PAD + 50, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = Text(row, nil, C.text)
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
	row.name:SetWordWrap(false)
	row.tag = Text(row, "GameFontHighlightSmall", C.dangerText)
	row.tag:SetPoint("LEFT", row.name, "RIGHT", 5, 0)
	row.tag:SetText("avoidable")
	row.percent = Text(row, nil, C.soft, 38)
	row.percent:SetJustifyH("RIGHT")
	row.percent:SetPoint("RIGHT", -PAD + 1, 0)
	row.bar = CreateFrame("Frame", nil, row)
	row.bar:SetSize(BAR, 12)
	row.bar:SetPoint("RIGHT", row.percent, "LEFT", -8, 0)
	W.Fill(row.bar, C.bar)
	W.Border(row.bar)
	-- What is left (green) and what this hit took (red).
	row.left = row.bar:CreateTexture(nil, "ARTWORK")
	row.left:SetPoint("LEFT", 1, 0)
	row.left:SetHeight(10)
	row.left:SetColorTexture(C.defensive[1], C.defensive[2], C.defensive[3], 0.8)
	row.taken = row.bar:CreateTexture(nil, "ARTWORK")
	row.taken:SetHeight(10)
	row.taken:SetColorTexture(C.danger[1], C.danger[2], C.danger[3], 1)
	row.amount = Text(row, nil, C.text, 48)
	row.amount:SetJustifyH("RIGHT")
	row.amount:SetPoint("RIGHT", row.bar, "LEFT", -8, 0)
	rows[i] = row
	return row
end

--- A full-width strip with a line over and under it.
local function Strip(parent, color)
	local strip = CreateFrame("Frame", nil, parent)
	strip:SetWidth(WIDTH - 2)
	W.Fill(strip, color)
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		local line = strip:CreateTexture(nil, "BORDER")
		line:SetPoint(edge .. "LEFT")
		line:SetPoint(edge .. "RIGHT")
		line:SetHeight(1)
		line:SetColorTexture(C.divider[1], C.divider[2], C.divider[3], 1)
	end
	return strip
end

local function Step(offset)
	local log = ns.Deaths.Log()
	for i, death in ipairs(log) do
		if death == shown and log[i + offset] then return Window:Show(log[i + offset]) end
	end
end

local function Build()
	W, C = ns.W, ns.W.C
	frame = W.Window("CritReminderDeath", "Your death", WIDTH, 300)
	local point = ns.db.deaths.point
	frame:ClearAllPoints()
	if point and point[1] then
		frame:SetPoint(point[1], UIParent, point[2], point[3], point[4])
	else
		frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -70, -140)
	end
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.db.deaths.point = {}
		ns.SavePoint(self, ns.db.deaths.point)
	end)
	frame.where = Text(frame, nil, C.muted)
	frame.where:SetPoint("LEFT", frame.title, "RIGHT", 12, 0)
	frame.where:SetPoint("RIGHT", frame.close, "LEFT", -8, 0)
	frame.where:SetWordWrap(false)

	frame.over = Strip(frame, C.selected)
	frame.over:SetPoint("TOPLEFT", 1, -TOP)
	frame.over:SetHeight(26)
	local over = Text(frame.over, "GameFontHighlightSmall", C.accent)
	over:SetPoint("LEFT", PAD - 1, 0)
	over:SetText("The pull is over. The whole pull is counted at the bottom.")

	-- A death.
	local body = CreateFrame("Frame", nil, frame)
	frame.body = body
	body:SetSize(WIDTH, 10)
	body.icon = Icon(body, 44)
	body.icon:SetScript("OnEnter", SpellTip)
	body.icon:SetScript("OnLeave", GameTooltip_Hide)
	local textWidth = INNER - 44 - 12
	body.head = Text(body, "GameFontNormalLarge", C.text, textWidth)
	body.sub = Text(body, nil, C.soft, textWidth)
	body.source = Text(body, "GameFontHighlightSmall", C.muted, textWidth)
	body.also = Text(body, "GameFontHighlightSmall", C.dangerText, textWidth)
	body.time = Strip(body, C.panel)
	body.seconds = Text(body.time, "GameFontNormalHuge", C.gold)
	body.seconds:SetPoint("LEFT", PAD - 1, 0)
	body.seconds:SetWordWrap(false)
	body.say = Text(body.time, nil, C.text)
	body.say:SetWordWrap(true)
	body.defensives = Text(body, "GameFontHighlightSmall", C.muted)
	body.defensives:SetText("Your defensives when you died")
	body.hits = Text(body, "GameFontHighlightSmall", C.muted)
	body.hits:SetText("The hits")
	body.healthLeft = Text(body, "GameFontHighlightSmall", C.muted)
	body.healthLeft:SetText("Health left")
	body.pull = Strip(body, C.panel)
	local pull = Text(body.pull, nil, C.muted)
	pull:SetPoint("LEFT", PAD - 1, 0)
	pull:SetText("This pull")
	body.pull.text = Text(body.pull, nil, C.text, INNER - 76)
	body.pull.text:SetPoint("LEFT", PAD + 74, 0)

	-- No death.
	local none = CreateFrame("Frame", nil, frame)
	frame.none = none
	none:SetPoint("TOPLEFT", 0, -TOP)
	none:SetSize(WIDTH, 190)
	local mark = none:CreateTexture(nil, "ARTWORK")
	mark:SetSize(36, 36)
	mark:SetPoint("TOP", 0, -24)
	mark:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
	none.head = Text(none, "GameFontNormalLarge", C.text)
	none.head:SetPoint("TOP", mark, "BOTTOM", 0, -10)
	none.head:SetText("You didn't die")
	none.sub = Text(none, nil, C.soft)
	none.sub:SetPoint("TOP", none.head, "BOTTOM", 0, -6)
	none.latest = W.Button(none, "", 300, 24, function() Window:Show(none.death) end)
	none.latest:SetPoint("TOP", none.sub, "BOTTOM", 0, -16)

	-- Other deaths, and the line about Logcraft.
	local footer = Strip(frame, C.bar)
	frame.footer = footer
	footer:SetPoint("BOTTOMLEFT", 1, 1)
	footer.earlier = W.Button(footer, "< Earlier death", 120, 22, function() Step(1) end)
	footer.earlier:SetPoint("TOPLEFT", PAD - 1, -9)
	footer.later = W.Button(footer, "Later death >", 120, 22, function() Step(-1) end)
	footer.later:SetPoint("TOPRIGHT", -PAD + 1, -9)
	footer.logcraft = Text(footer, "GameFontHighlightSmall", C.muted)
	footer.logcraft:SetPoint("BOTTOM", 0, 10)
	footer.logcraft:SetText(LOGCRAFT)
end

--------------------------------------------------------------------------------
-- Filling it
--

local TILE_LOOK = {
	ready = function() return C.on, C.on end,
	saved = function() return C.gold, C.gold end,
	cooldown = function() return C.border, C.muted end,
	unknown = function() return C.border, C.muted end,
}

local function FillTiles(death, verdict, y)
	local count = 0
	for _, def in ipairs(death.defensives or {}) do
		count = count + 1
		local tile = Tile(count)
		local text, look = ns.Deaths.DefensiveWords(death, verdict, def)
		local border, color = TILE_LOOK[look]()
		local icon, name = ns.DefDisplay(def.id)
		tile.icon.icon:SetTexture(icon)
		tile.icon.icon:SetDesaturated(look == "cooldown")
		tile.icon.icon:SetVertexColor(1, 1, 1, (look == "cooldown" or look == "unknown") and 0.55 or 1)
		tile.icon.border:SetColor(border)
		tile.icon.itemID = ns.DefItem(def.id)
		tile.icon.spellID = not tile.icon.itemID and def.id or nil
		tile.unknown:SetShown(look == "unknown")
		tile.name:SetText(name)
		Color(tile.name, look == "cooldown" and C.muted or C.text)
		tile.state:SetText(text)
		Color(tile.state, color)
		local column, line = (count - 1) % 2, math.floor((count - 1) / 2)
		tile:ClearAllPoints()
		tile:SetPoint("TOPLEFT", PAD + column * (INNER + 12) / 2, -(y + line * (TILE + 4)))
		tile:Show()
	end
	for i = count + 1, #tiles do tiles[i]:Hide() end
	return y + math.ceil(count / 2) * (TILE + 4)
end

--- The hits, the oldest first and the killing blow last.
local function FillRows(death, y)
	local hits = death.hits or {}
	for i = 1, #hits do
		local hit = hits[#hits + 1 - i]
		local kill = i == #hits
		local row = Row(i)
		row.hit = hit
		row.kill:SetShown(kill)
		row.time:SetText(kill and "Death" or hit.ago and string.format("-%.1f s", hit.ago) or "")
		row.icon:SetTexture(HitIcon(hit))
		local name = hit.melee and "Melee" or ns.Deaths.HitName(hit)
		row.name:SetText(name:sub(1, 1):upper() .. name:sub(2))
		row.tag:SetShown(hit.avoidable ~= nil)
		-- The name is cut rather than run into the amount.
		local room = NAME - (hit.avoidable and row.tag:GetStringWidth() + 5 or 0)
		row.name:SetWidth(0)
		if row.name:GetStringWidth() > room then row.name:SetWidth(room) end
		row.amount:SetText(hit.amount and ns.Deaths.Short(hit.amount) or "?")
		-- Health before the hit is what the game says; the hits do not add up to all that was
		-- lost, and healing is not told.
		local before = hit.hp and death.maxHealth and ns.Clamp(hit.hp / death.maxHealth, 0, 1)
		local after = kill and 0 or before and ns.Clamp((hit.hp - (hit.amount or 0)) / death.maxHealth, 0, 1)
		row.bar:SetShown(before ~= nil and after ~= nil)
		row.percent:SetText(after and string.format("%d%%", math.floor(after * 100 + 0.5)) or "")
		if before and after then
			local inner = BAR - 2
			row.left:SetShown(after > 0)
			row.left:SetWidth(math.max(1, inner * after))
			row.taken:SetShown(before > after)
			row.taken:ClearAllPoints()
			row.taken:SetPoint("LEFT", 1 + inner * after, 0)
			row.taken:SetWidth(math.max(1, inner * (before - after)))
		end
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", 1, -(y + (i - 1) * ROW))
		row:Show()
	end
	for i = #hits + 1, #rows do rows[i]:Hide() end
	return y + #hits * ROW
end

local function Fill()
	local death, body = shown, frame.body
	local verdict = ns.Deaths.Judge(death)
	local words = ns.Deaths.Words(death, verdict)
	frame.title:SetText(death.example and "Example" or "Your death")
	frame.where:SetText(ns.Deaths.Where(death) or "")
	local over = death.over and ns.Deaths.PullWords(death) or nil
	frame.over:SetShown(over ~= nil)
	body:ClearAllPoints()
	body:SetPoint("TOPLEFT", 0, -(TOP + (over and 26 or 0)))

	-- What killed you.
	local y = PAD
	local kill = verdict.hit
	body.icon:ClearAllPoints()
	body.icon:SetPoint("TOPLEFT", PAD, -y)
	body.icon.icon:SetTexture(kill and HitIcon(kill) or SKULL)
	body.icon.spellID = kill and kill.spellID or nil
	local textY = y
	for _, part in ipairs({ { body.head, words.head }, { body.sub, words.sub }, { body.source, words.source }, { body.also, words.also } }) do
		local text, value = part[1], part[2]
		text:SetShown(value ~= nil)
		if value then
			text:SetText(value)
			text:ClearAllPoints()
			text:SetPoint("TOPLEFT", PAD + 56, -textY)
			textY = textY + text:GetStringHeight() + 4
		end
	end
	y = math.max(y + 44, textY) + 10

	-- The time you had, and what it was enough for.
	body.time:SetShown(words.say ~= nil)
	if words.say then
		body.seconds:SetShown(words.seconds ~= nil)
		body.seconds:SetText(words.seconds and string.format("%.1f s", words.seconds) or "")
		local x = words.seconds and body.seconds:GetStringWidth() + 14 or 0
		body.say:ClearAllPoints()
		body.say:SetPoint("LEFT", PAD - 1 + x, 0)
		body.say:SetWidth(INNER - x)
		body.say:SetText(words.say)
		local height = math.max(words.seconds and 48 or 34, body.say:GetStringHeight() + 18)
		body.time:ClearAllPoints()
		body.time:SetPoint("TOPLEFT", 1, -y)
		body.time:SetHeight(height)
		y = y + height
	end

	local any = death.defensives and #death.defensives > 0
	body.defensives:SetShown(any)
	if any then
		body.defensives:ClearAllPoints()
		body.defensives:SetPoint("TOPLEFT", PAD, -(y + 10))
		y = y + 28
	end
	y = FillTiles(death, verdict, y)

	any = death.hits and #death.hits > 0
	body.hits:SetShown(any)
	body.healthLeft:SetShown(any)
	if any then
		body.hits:ClearAllPoints()
		body.hits:SetPoint("TOPLEFT", PAD, -(y + 8))
		body.healthLeft:ClearAllPoints()
		body.healthLeft:SetPoint("TOPRIGHT", -PAD, -(y + 8))
		y = y + 26
	end
	y = FillRows(death, y)

	body.pull:SetShown(over ~= nil)
	if over then
		body.pull.text:SetText(over)
		body.pull:ClearAllPoints()
		body.pull:SetPoint("TOPLEFT", 1, -(y + 8))
		body.pull:SetHeight(34)
		y = y + 42
	else
		y = y + 10
	end
	body:SetHeight(y)

	-- The rest is for after the fight.
	local footer = frame.footer
	footer:SetShown(death.over == true)
	footer.earlier:Show()
	footer.later:Show()
	footer:SetHeight(FOOTER)
	local log, at = ns.Deaths.Log(), nil
	for i, other in ipairs(log) do if other == death then at = i end end
	footer.earlier:SetEnabled(at ~= nil and log[at + 1] ~= nil)
	footer.later:SetEnabled(at ~= nil and at > 1)
	-- The top edge stays where it is when the height changes.
	local left, top = frame:GetLeft(), frame:GetTop()
	frame:SetHeight(TOP + (over and 26 or 0) + y + (death.over and FOOTER or 0))
	if frame:IsShown() and left and top then
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
	end
end

--- Open the window on a death (or change what it shows).
function Window:Show(death)
	if not frame then Build() end
	shown = death
	frame.none:Hide()
	frame.body:Show()
	Fill()
	frame:Show()
end

--- "You didn't die", with a way to the latest death there was.
function Window:ShowNone(latest)
	if not frame then Build() end
	shown = nil
	frame.title:SetText("Your death")
	frame.where:SetText("")
	frame.over:Hide()
	frame.body:Hide()
	local none = frame.none
	none.death = latest
	none.sub:SetText(latest and "Not in the latest pull." or "No death has been saved yet.")
	none.latest:SetShown(latest ~= nil)
	if latest then
		local where = ns.Deaths.Where(latest, true)
		none.latest:SetText("Your latest death" .. (where and ": " .. where or ""))
	end
	none:Show()
	frame.footer:Show()
	frame.footer:SetHeight(FOOTER_LOW)
	frame.footer.earlier:Hide()
	frame.footer.later:Hide()
	frame:SetHeight(TOP + (latest and 190 or 140) + FOOTER_LOW)
	frame:Show()
end

function Window:IsShown(death)
	return frame ~= nil and frame:IsShown() and (death == nil or shown == death)
end

--- For the UI smoke test.
function Window.Parts() return frame, tiles, rows end

--------------------------------------------------------------------------------
-- The game's own Recap button leads here
--
-- The game's recap is let through and closed again at once, and this window opens instead.
-- (A button of ours on top of the game's did not work in game, 2026-12-27.) Its functions
-- are only listened to, never replaced: that would make the game distrust its "You died" box.

--- After the game has opened its recap. `recapID` is nil from the button; a click in the
--- damage meter or on a link in the chat names a death, maybe another player's: left alone.
local function LeadHere(recapID)
	local recap = DeathRecapFrame
	if recapID ~= nil or not (recap and recap:IsShown()) then return end
	local _, latest = ns.Deaths.Latest()
	if not (latest and latest.hits and #latest.hits > 0) then return end -- (the game's says more)
	if recap:IsProtected() and InCombatLockdown() then return end
	recap:Hide()
	Window:Show(latest)
end

local listening
local function ListenToRecap()
	if listening or not (DeathRecapFrame and DeathRecapFrame.OpenRecap) then return end
	listening = true
	hooksecurefunc(DeathRecapFrame, "OpenRecap", function(_, recapID) LeadHere(recapID) end)
end

--------------------------------------------------------------------------------
-- Preferences, "Your death"
--

function Window:BuildPreferences(parent)
	W, C = ns.W, ns.W.C
	local Tip = ns.Editor.Tip
	local panel = CreateFrame("Frame", nil, parent)

	local title = W.Label(panel, "When you die", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 10, -6)
	local about = Text(panel, nil, C.soft, 380)
	about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
	about:SetText("A window opens at once and shows what killed you and what you had ready.")
	local reopen = W.Checkbox(panel, "Open it again when the pull is over", function() return ns.db.deaths.reopen end,
		function(on) ns.db.deaths.reopen = on end)
	reopen:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -14)
	Tip(reopen, "Open it again when the pull is over", "When the pull is over, the window opens again on your death if you had closed it, now with the avoidable damage you took in the whole pull and how many died before you. At the death itself it always opens.")
	local note = Text(panel, "GameFontHighlightSmall", C.muted, 350)
	note:SetPoint("TOPLEFT", reopen, "BOTTOMLEFT", 26, -6)
	note:SetText("Then with the whole pull counted. If the window is still open, it is updated where it is, also with this off.")
	local example = W.Button(panel, "Show an example", 140, 24, function() Window:Show(ns.Deaths.Example()) end)
	example:SetPoint("TOPLEFT", note, "BOTTOMLEFT", -26, -16)
	Tip(example, "Show an example", "Opens the window on a made-up death, with your own defensives as they are now. Drag it to where you want it: it opens there from then on.")

	local macroTitle = W.Label(panel, "Macro", "GameFontNormalLarge")
	macroTitle:SetPoint("TOPLEFT", 470, -6)
	local macroAbout = Text(panel, nil, C.soft, 380)
	macroAbout:SetPoint("TOPLEFT", macroTitle, "BOTTOMLEFT", 0, -10)
	macroAbout:SetText("Opens your latest death when you want it. It says so if you didn't die in the latest pull.")
	local create = W.Button(panel, "Create macro", 120, 24, function()
		ns.Deaths.CreateMacro()
		panel:Refresh()
	end, "primary")
	create:SetPoint("TOPLEFT", macroAbout, "BOTTOMLEFT", 0, -14)
	Tip(create, "Create macro", "Makes the macro \"CR Death\" among your general macros. Then drag its icon to an action bar.")
	local createNote = Text(panel, "GameFontHighlightSmall", C.muted)
	createNote:SetPoint("LEFT", create, "RIGHT", 12, 0)
	createNote:SetText("Works outside combat.")
	local icon = Icon(panel, 40)
	icon.icon:SetTexture(SKULL)
	icon.border:SetColor(C.gold)
	icon:SetPoint("TOPLEFT", macroAbout, "BOTTOMLEFT", 0, -14)
	icon:RegisterForDrag("LeftButton")
	icon:SetScript("OnDragStart", ns.Deaths.PickupMacro)
	icon:SetScript("OnClick", ns.Deaths.PickupMacro)
	Tip(icon, "Your death", "Drag this to an action bar (outside combat).")
	local made = Text(panel, nil, C.text)
	made:SetPoint("TOPLEFT", icon, "TOPRIGHT", 12, -3)
	made:SetText("The macro is made.")
	local drag = Text(panel, "GameFontHighlightSmall", C.muted)
	drag:SetPoint("TOPLEFT", made, "BOTTOMLEFT", 0, -4)
	drag:SetText("Drag the icon to an action bar.")
	local does = Text(panel, "GameFontHighlightSmall", C.muted)
	does:SetPoint("TOPLEFT", macroAbout, "BOTTOMLEFT", 0, -70)
	does:SetText("You can also type /cr death.")

	panel.create, panel.icon, panel.reopen = create, icon, reopen
	function panel:Refresh()
		reopen:Refresh()
		local has = ns.Deaths.HasMacro()
		create:SetShown(not has)
		createNote:SetShown(not has)
		icon:SetShown(has)
		made:SetShown(has)
		drag:SetShown(has)
	end
	panel:Refresh()
	return panel
end

--------------------------------------------------------------------------------

ns:OnInit(function()
	ns:Listen("DEATH", function(death) Window:Show(death) end)
	ns:Listen("DEATH_UPDATED", function(death)
		if Window:IsShown(death) then Fill() end
	end)
	ns:Listen("DEATH_PULL_OVER", function(death)
		if Window:IsShown(death) then
			Fill()
		elseif ns.db.deaths.reopen and not Window:IsShown() then
			Window:Show(death)
		end
	end)
	-- Resurrected while the boss lives: out of the way.
	ns:On("PLAYER_ALIVE", function()
		if frame and IsEncounterInProgress() and not UnitIsDeadOrGhost("player") then frame:Hide() end
	end)
	-- The game loads its recap window at the first click on the button.
	ListenToRecap()
	ns:On("ADDON_LOADED", function(name)
		if name == "Blizzard_DeathRecap" then ListenToRecap() end
	end)
	if OpenDeathRecapUI then hooksecurefunc("OpenDeathRecapUI", LeadHere) end
end)
