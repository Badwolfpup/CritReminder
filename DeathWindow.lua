-- The window that opens when you die (drawn in the design thread, approved by the user
-- 2026-12-27), and its page under Preferences. What it says comes from Deaths.lua.
--
-- It opens by itself at every death. When the pull is over it is updated where it is, or
-- opened again (db.deaths.reopen), now with the whole pull counted.
--
-- The same window shows everybody's deaths in the latest pull (the list is DeathList.lua's)
-- and, from there, one player's.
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
local shown -- the death in the window; nil for the list and for "You didn't die"
local from -- the pull whose list the death was opened from, or that is listed
local tiles, rows = {}, {}
local SyncAgain -- below: the button that opens the window again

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
	if not hit then return SKULL end
	if hit.environment then return ICONS .. (ENVIRONMENT[hit.environment] or ENVIRONMENT.FATIGUE) end
	if hit.melee then return MELEE end
	return hit.spellID and C_Spell.GetSpellTexture(hit.spellID) or SKULL
end

Window.HitIcon = HitIcon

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

--- The previous or next player's death, of those the list shows. nil when there is none.
local function Other(offset)
	for i, death in ipairs(from.deaths) do
		local other = i + offset
		if death == shown then return other >= 1 and other <= ns.DeathList.Count(from) and from.deaths[other] or nil, i end
	end
end

--- The pull that your own death in the window belongs to, for the way to its list: only with
--- the button switched on, and when somebody else died too.
local function PullOf(death)
	local pull = ns.PullDeaths.Latest()
	return ns.db.deaths.button and pull and death.over and pull.id == death.pull and #pull.deaths > 1 and pull or nil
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
	-- (Listened to with HookScript: Escape needs the window's own.)
	frame:HookScript("OnShow", function() SyncAgain() end)
	frame:HookScript("OnHide", function()
		SyncAgain()
		ns.DeathList.Closed()
	end)
	frame.where = Text(frame, nil, C.muted)
	frame.where:SetPoint("LEFT", frame.title, "RIGHT", 12, 0)
	frame.where:SetPoint("RIGHT", frame.close, "LEFT", -8, 0)
	frame.where:SetWordWrap(false)

	frame.over = Strip(frame, C.selected)
	frame.over:SetPoint("TOPLEFT", 1, -TOP)
	frame.over.text = Text(frame.over, "GameFontHighlightSmall", C.accent)
	frame.over.text:SetPoint("LEFT", PAD - 1, 0)
	frame.over.text:SetText("The pull is over. The whole pull is counted at the bottom.")
	frame.over.all = W.Button(frame.over, "", 110, 22, function() Window:ShowPull(PullOf(shown)) end)
	frame.over.all:SetPoint("RIGHT", -7, 0)
	frame.over.back = W.Button(frame.over, "< All deaths", 100, 22, function() Window:ShowPull(from) end)
	frame.over.back:SetPoint("LEFT", 7, 0)
	frame.over.place = Text(frame.over, "GameFontHighlightSmall", C.accent)
	frame.over.place:SetPoint("RIGHT", -PAD + 1, 0)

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
	body.way = Text(body, "GameFontHighlightSmall", C.muted)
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
	none.sub = Text(none, nil, C.soft)
	none.sub:SetPoint("TOP", none.head, "BOTTOM", 0, -6)
	none.latest = W.Button(none, "", 300, 24, function() Window:Show(none.death) end)
	none.latest:SetPoint("TOP", none.sub, "BOTTOM", 0, -16)

	-- Everybody's deaths.
	frame.list = ns.DeathList.Build(frame, WIDTH - 2)
	frame.list:SetPoint("TOPLEFT", 1, -TOP)

	-- Other deaths, and the line about Logcraft.
	local footer = Strip(frame, C.bar)
	frame.footer = footer
	footer:SetPoint("BOTTOMLEFT", 1, 1)
	footer.earlier = W.Button(footer, "< Earlier death", 120, 22, function() Step(1) end)
	footer.earlier:SetPoint("TOPLEFT", PAD - 1, -9)
	footer.later = W.Button(footer, "Later death >", 120, 22, function() Step(-1) end)
	footer.later:SetPoint("TOPRIGHT", -PAD + 1, -9)
	footer.before = W.Button(footer, "", 200, 24, function() Window:Show(Other(-1), from) end)
	footer.before:SetPoint("TOPLEFT", PAD - 1, -8)
	footer.after = W.Button(footer, "", 200, 24, function() Window:Show(Other(1), from) end)
	footer.after:SetPoint("TOPRIGHT", -PAD + 1, -8)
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

--- The strip under the title: that the pull is over, or the way back to the list. Returns
--- its height.
local function FillStrip(death, over)
	local strip, all = frame.over, not from and PullOf(death)
	strip:SetShown(over ~= nil or from ~= nil)
	strip.text:SetShown(from == nil)
	strip.all:SetShown(all and true or false)
	if all then strip.all:SetText("All " .. #all.deaths .. " deaths") end
	strip.back:SetShown(from ~= nil)
	strip.place:SetShown(from ~= nil)
	if from then
		local _, i = Other(0)
		strip.place:SetText((i or 1) .. " of " .. ns.DeathList.Count(from))
	end
	local height = (from or all) and 30 or 26
	strip:SetHeight(height)
	return strip:IsShown() and height or 0
end

--- The ways to other deaths at the bottom: your own earlier and later ones, or the players
--- before and after in the list.
local function FillFooter(death)
	local footer = frame.footer
	footer:SetHeight(FOOTER)
	footer.earlier:SetShown(from == nil)
	footer.later:SetShown(from == nil)
	local before, after = from and Other(-1), from and Other(1)
	footer.before:SetShown(before and true or false)
	footer.after:SetShown(after and true or false)
	if from then
		if before then footer.before:SetText("<  " .. ns.DeathList.NameText(before)) end
		if after then footer.after:SetText(ns.DeathList.NameText(after) .. "  >") end
		return
	end
	local log, at = ns.Deaths.Log(), nil
	for i, other in ipairs(log) do if other == death then at = i end end
	footer.earlier:SetEnabled(at ~= nil and log[at + 1] ~= nil)
	footer.later:SetEnabled(at ~= nil and at > 1)
end

--- The top edge stays where it is when the height changes.
local function SetWindowHeight(height)
	local left, top = frame:GetLeft(), frame:GetTop()
	frame:SetHeight(height)
	if frame:IsShown() and left and top then
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
	end
end

local function Fill()
	local death, body = shown, frame.body
	local verdict = ns.Deaths.Judge(death)
	local words = ns.Deaths.Words(death, verdict)
	frame.title:SetText(not from and death.example and "Example" or death.player and death.player .. "'s death" or "Your death")
	local where = ns.Deaths.Where(death, from ~= nil) or ""
	frame.where:SetText(where:sub(1, 1):upper() .. where:sub(2))
	local over = death.over and ns.Deaths.PullWords(death) or nil
	local strip = FillStrip(death, over)
	body:ClearAllPoints()
	body:SetPoint("TOPLEFT", 0, -(TOP + strip))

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

	local way = ns.PullDeaths.OnTheWay(death)
	local any = way or death.defensives ~= nil and #death.defensives > 0
	body.defensives:SetShown(any)
	body.defensives:SetText(death.player and "Defensives when " .. death.player .. " died" or "Your defensives when you died")
	body.way:SetShown(way)
	if way then
		body.way:SetText("On the way from " .. death.player .. "'s Crit Reminder")
		body.way:ClearAllPoints()
		body.way:SetPoint("TOPLEFT", PAD, -(y + 32))
	end
	if any then
		body.defensives:ClearAllPoints()
		body.defensives:SetPoint("TOPLEFT", PAD, -(y + 10))
		y = y + 28
	end
	y = FillTiles(death, verdict, y) + (way and TILE or 0)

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
	frame.footer:SetShown(death.over == true)
	FillFooter(death)
	SetWindowHeight(TOP + strip + y + (death.over and FOOTER or 0))
end

--- Which of the window's three contents is up: "body" (a death), "list" or "none".
local function Turn(part)
	for _, name in ipairs({ "body", "list", "none" }) do frame[name]:SetShown(name == part) end
	if part == "body" then return end
	frame.over:Hide()
	local footer = frame.footer
	for _, name in ipairs({ "earlier", "later", "before", "after" }) do footer[name]:Hide() end
	footer:SetHeight(FOOTER_LOW)
	footer:Show()
end

--- Open the window on a death (or change what it shows). `pull`: from that pull's list.
function Window:Show(death, pull)
	if not frame then Build() end
	shown, from = death, pull
	Turn("body")
	Fill()
	frame:Show()
end

local function FillList()
	frame.title:SetText(from.example and "Example" or "Latest pull")
	frame.where:SetText(ns.DeathList.Where(from))
	SetWindowHeight(TOP + ns.DeathList.Fill(frame.list, from) + FOOTER_LOW)
end

--- Everybody's deaths in a pull.
function Window:ShowPull(pull)
	if not frame then Build() end
	shown, from = nil, pull
	Turn("list")
	FillList()
	frame:Show()
end

--- /cr deaths: the latest boss pull's, or that there are none.
function Window:OpenPull()
	local pull = ns.PullDeaths.Latest()
	if pull and #pull.deaths > 0 then return self:ShowPull(pull) end
	self:ShowNone()
	frame.title:SetText("Latest pull")
	frame.where:SetText(pull and ns.DeathList.Where(pull) or "")
	frame.none.head:SetText(pull and "Nobody died" or "No boss pull yet")
	frame.none.sub:SetText(pull and "Not in the latest pull." or "The deaths are read when a boss pull is over.")
end

--- Is a pull's list open, or a death opened from it?
function Window:IsList(pull)
	return frame ~= nil and frame:IsShown() and from ~= nil and from == pull
end

function Window:Close()
	if frame then frame:Hide() end
end

--- "You didn't die", with a way to the latest death there was.
function Window:ShowNone(latest)
	if not frame then Build() end
	shown, from = nil, nil
	Turn("none")
	frame.title:SetText("Your death")
	frame.where:SetText("")
	local none = frame.none
	none.head:SetText("You didn't die")
	none.death = latest
	none.sub:SetText(latest and "Not in the latest pull." or "No death has been saved yet.")
	none.latest:SetShown(latest ~= nil)
	if latest then
		local where = ns.Deaths.Where(latest, true)
		none.latest:SetText("Your latest death" .. (where and ": " .. where or ""))
	end
	frame:SetHeight(TOP + (latest and 190 or 140) + FOOTER_LOW)
	frame:Show()
end

function Window:IsShown(death)
	return frame ~= nil and frame:IsShown() and (death == nil or shown == death)
end

--- For the UI smoke test.
function Window.Parts() return frame, tiles, rows end

--------------------------------------------------------------------------------
-- The button that opens it again
--
-- The game's own Recap button and recap window are left alone (the user, 2026-12-31: a tester
-- warned of taint). Closing this window leaves a small button of our own where it was.

local current -- the death of this life; nil when you are alive again and out of combat
local again

local function BuildAgain()
	again = W.Button(UIParent, "", 128, 28)
	again:SetFrameStrata("MEDIUM")
	again:SetClampedToScreen(true)
	again:SetPoint("TOPLEFT", frame, "TOPLEFT") -- (where the window was, wherever it is dragged)
	again.icon = again:CreateTexture(nil, "ARTWORK")
	again.icon:SetSize(20, 20)
	again.icon:SetPoint("LEFT", 4, 0)
	again.icon:SetTexture(SKULL)
	again.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	again.label = Text(again, "GameFontHighlightSmall", C.text)
	again.label:SetPoint("LEFT", again.icon, "RIGHT", 7, 0)
	again.label:SetText("Show my death")
	again:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	again:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			current = nil
			again:Hide()
		else
			Window:Show(current)
		end
	end)
	again:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("Show my death", 1, 1, 1)
		GameTooltip:AddLine("Opens the window on your death again. Right-click to take this button away. It goes by itself when you are alive and out of combat.",
			C.muted[1], C.muted[2], C.muted[3], true)
		GameTooltip:Show()
	end)
	again:HookScript("OnLeave", GameTooltip_Hide)
	again:HookScript("OnHide", GameTooltip_Hide)
end

function SyncAgain()
	local show = current ~= nil and not frame:IsShown()
	if show and not again then BuildAgain() end
	if again then again:SetShown(show) end
end

--- Alive again and out of combat: the button has done its job.
local function LifeGoesOn()
	if not current or UnitIsDeadOrGhost("player") or InCombatLockdown() or IsEncounterInProgress() then return end
	current = nil
	SyncAgain()
end

--- For the UI smoke test.
function Window.Again() return again end

--------------------------------------------------------------------------------
-- Preferences, "Deaths"
--

function Window:BuildPreferences(parent)
	W, C = ns.W, ns.W.C
	local Tip = ns.Editor.Tip
	local panel = CreateFrame("Frame", nil, parent)

	local title = W.Label(panel, "When you die", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 10, -6)
	local about = Text(panel, nil, C.soft, 380)
	about:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
	about:SetText("A window opens at once and shows what killed you and what you had ready. Closed, it leaves a small button that opens it again.")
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

	-- Everybody's deaths.
	local line = panel:CreateTexture(nil, "BORDER")
	line:SetPoint("TOPLEFT", 10, -226)
	line:SetSize(840, 1)
	line:SetColorTexture(C.divider[1], C.divider[2], C.divider[3], 1)
	local allTitle = W.Label(panel, "Everyone's deaths", "GameFontNormalLarge")
	allTitle:SetPoint("TOPLEFT", 10, -242)
	local allAbout = Text(panel, nil, C.soft, 380)
	allAbout:SetPoint("TOPLEFT", allTitle, "BOTTOMLEFT", 0, -10)
	allAbout:SetText("After a boss pull, a small button opens the deaths of the whole raid. Made for raid leaders.")
	local button = W.Checkbox(panel, "Show the button after a pull", function() return ns.db.deaths.button end, function(on)
		ns.db.deaths.button = on
		ns.DeathList.Sync()
	end)
	button:SetPoint("TOPLEFT", allAbout, "BOTTOMLEFT", 0, -14)
	Tip(button, "Show the button after a pull", "The button says how many died in the latest boss pull. It opens a list of who died, when and from what, and a click on a player shows that death in full. In your own death window a button to the list is added too.")
	local allNote = Text(panel, "GameFontHighlightSmall", C.muted, 350)
	allNote:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 26, -6)
	allNote:SetText("Only out of combat, and only when somebody died. Drag it to where you want it. You can also type /cr deaths.")
	local allExample = W.Button(panel, "Show an example", 140, 24, function() ns.DeathList.Example() end)
	allExample:SetPoint("TOPLEFT", allNote, "BOTTOMLEFT", -26, -16)
	Tip(allExample, "Show an example", "Opens the list with made-up deaths. While it is open the button is shown too, if it is switched on, so that you can drag it to where you want it.")
	local theirs = W.Label(panel, "Their defensives", "GameFontNormalLarge")
	theirs:SetPoint("TOPLEFT", 470, -242)
	local theirsAbout = Text(panel, nil, C.soft, 380)
	theirsAbout:SetPoint("TOPLEFT", theirs, "BOTTOMLEFT", 0, -10)
	theirsAbout:SetText("Shown for those who have Crit Reminder. It sends them to the raid by itself when the pull is over.")

	panel.create, panel.icon, panel.reopen, panel.button, panel.example = create, icon, reopen, button, allExample
	function panel:Refresh()
		reopen:Refresh()
		button:Refresh()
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
	ns:Listen("DEATH", function(death)
		current = death
		Window:Show(death)
	end)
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
	ns:Listen("PULL_DEATHS", function(pull)
		if not (frame and frame:IsShown()) then return end
		if shown then
			if from == pull or shown.pull == pull.id then Fill() end
		elseif from == pull then
			FillList()
		end
	end)
	-- A new pull: the old one's list is in the way.
	ns:On("ENCOUNTER_START", function()
		if from then frame:Hide() end
	end)
	-- Resurrected while the boss lives: out of the way.
	ns:On("PLAYER_ALIVE", function()
		if frame and IsEncounterInProgress() and not UnitIsDeadOrGhost("player") then frame:Hide() end
	end)
	for _, event in ipairs({ "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }) do
		ns:On(event, LifeGoesOn)
	end
	-- (The fight still counts as going on when its end is told.)
	ns:On("ENCOUNTER_END", function() C_Timer.After(1, LifeGoesOn) end)
end)
