-- Everybody's deaths in the latest boss pull, as a list in the death window, and the small
-- button that opens it (drawn in the design thread, approved by the user 2026-12-31). What
-- it shows comes from PullDeaths.lua; the window itself is DeathWindow.lua's.
--
-- The button is off until it is switched on under Preferences > Deaths (db.deaths.button).
local _, ns = ...

local List = {}
ns.DeathList = List

local PAD = 14
local ROW = 48
local MOST = 10 -- rows; more are scrolled to
local BAR = 24 -- the scroll bar's room
local ICONS_MOST = 5 -- defensives in a row, then "+2"
local ICON = 24
local TOP, HEAD = 42, 20 -- the choice of how many, and the headings
local CHOICES = { 3, 4, 5 }
local OLD = 3600 -- seconds: a pull longer ago than this needs no button

local KINDS = { avoidable = "avoidable", big = "one big hit", slow = "bled out" }
local ENVIRONMENT = { FALLING = "Falling", DROWNING = "Drowning", FATIGUE = "Fatigue", FIRE = "Fire", LAVA = "Lava", SLIME = "Slime" }

local W, C
local rows = {}

local function Hex(color, text)
	return string.format("|cff%02x%02x%02x%s|r", color[1] * 255, color[2] * 255, color[3] * 255, text)
end

local function Text(parent, template, color)
	local text = W.Label(parent, "", template or "GameFontHighlight")
	text:SetTextColor(color[1], color[2], color[3])
	text:SetWordWrap(false)
	return text
end

--- The player of a death, with the class's icon and colour.
function List.NameText(death)
	local name = ns.Notes.ShortName(death.name) or "?"
	if not death.class or death.class == "" then return name end
	return "|A:classicon-" .. death.class:lower() .. ":16:16|a " .. ns.ClassColored(death.class, name)
end

--- "Ula'tek, pull 7, killed in 5:48", or the length alone when the boss lived.
function List.Where(pull)
	local parts = { pull.boss }
	if pull.number then table.insert(parts, "pull " .. pull.number) end
	if pull.length then table.insert(parts, (pull.killed and "killed in " or "") .. ns.FormatTime(pull.length)) end
	return table.concat(parts, ", ")
end

--- How many of the pull's deaths are shown.
function List.Count(pull)
	local first = ns.db.deaths.first
	return first > 0 and math.min(first, #pull.deaths) or #pull.deaths
end

--------------------------------------------------------------------------------
-- The list
--

local function DefTip(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local _, name = ns.DefDisplay(self.id)
	GameTooltip:AddLine(name, 1, 1, 1)
	GameTooltip:AddLine(self.saved and "Would have saved " .. self.whom or "Ready", C.muted[1], C.muted[2], C.muted[3])
	GameTooltip:Show()
end

local function Row(list, i)
	local row = rows[i]
	if row then return row end
	row = CreateFrame("Button", nil, list.content)
	row:SetHeight(ROW)
	row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
	row:SetPoint("RIGHT")
	local line = row:CreateTexture(nil, "BORDER")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(1)
	line:SetColorTexture(C.control[1], C.control[2], C.control[3], 1)
	local hover = row:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(1, 1, 1, 0.06)
	row:SetScript("OnClick", function() ns.DeathWindow:Show(row.death, list.pull) end)
	row.time = Text(row, nil, C.gold)
	row.time:SetPoint("LEFT", PAD - 1, 0)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(34, 34)
	row.icon:SetPoint("LEFT", PAD + 47, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = Text(row, nil, C.text)
	row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 10, 0)
	row.what = Text(row, "GameFontHighlightSmall", C.soft)
	row.what:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 10, 1)
	row.go = Text(row, nil, C.muted)
	row.go:SetPoint("RIGHT", -PAD + 1, 0)
	row.go:SetText(">")
	row.none = Text(row, "GameFontHighlightSmall", C.muted)
	row.none:SetPoint("RIGHT", -PAD - 16, 0)
	row.icons = {}
	rows[i] = row
	return row
end

local function DefIcon(row, i)
	local icon = row.icons[i]
	if icon then return icon end
	icon = W.IconButton(row, ICON)
	icon.border = W.Border(icon)
	icon:SetScript("OnEnter", DefTip)
	icon:SetScript("OnLeave", GameTooltip_Hide)
	icon:SetScript("OnClick", function() row:Click() end)
	row.icons[i] = icon
	return icon
end

--- What was ready: icons, "nothing", "..." while it is on its way, or nothing at all when
--- it is not known. Returns the room it takes.
local function FillReady(row, death, verdict)
	local ready, unknown = {}, false
	for _, def in ipairs(death.defensives or {}) do
		local _, look = ns.Deaths.DefensiveWords(death, verdict, def)
		if look == "saved" then table.insert(ready, 1, { id = def.id, saved = true })
		elseif look == "ready" then table.insert(ready, { id = def.id })
		elseif look == "unknown" then unknown = true end
	end
	local more = #ready - ICONS_MOST
	row.none:SetText(more > 0 and "+" .. more or #ready > 0 and "" or ns.PullDeaths.OnTheWay(death) and "..."
		or death.defensives and not unknown and "nothing" or "")
	local x = PAD + 16 + (row.none:GetText() ~= "" and row.none:GetStringWidth() + 6 or 0)
	local count = math.min(#ready, ICONS_MOST)
	for i = count, 1, -1 do
		local icon, def = DefIcon(row, i), ready[i]
		icon.id, icon.saved, icon.whom = def.id, def.saved, death.player and "them" or "you"
		icon.icon:SetTexture((ns.DefDisplay(def.id)))
		icon.border:SetColor(def.saved and C.gold or C.on)
		icon:ClearAllPoints()
		icon:SetPoint("RIGHT", -x, 0)
		icon:Show()
		x = x + ICON + 4
	end
	for i = count + 1, #row.icons do row.icons[i]:Hide() end
	return x
end

--- The list, in the death window under its title bar.
function List.Build(parent, width)
	W, C = ns.W, ns.W.C
	local list = CreateFrame("Frame", nil, parent)
	list:SetWidth(width)
	local first = Text(list, nil, C.muted)
	first:SetPoint("TOPLEFT", PAD, -14)
	first:SetText("First")
	list.first = {}
	local function Choose(count)
		ns.db.deaths.first = count
		ns.DeathWindow:ShowPull(list.pull)
	end
	for i, count in ipairs(CHOICES) do
		list.first[i] = W.Button(list, tostring(count), 34, 24, function() Choose(count) end)
	end
	list.all = W.Button(list, "All", 64, 24, function() Choose(0) end)
	list.avoidable = Text(list, "GameFontHighlightSmall", C.dangerText)
	list.avoidable:SetPoint("TOPRIGHT", -PAD, -15)
	local died = Text(list, "GameFontHighlightSmall", C.muted)
	died:SetPoint("TOPLEFT", PAD, -TOP)
	died:SetText("Died")
	local player = Text(list, "GameFontHighlightSmall", C.muted)
	player:SetPoint("TOPLEFT", PAD + 48, -TOP)
	player:SetText("Player, and what killed them")
	list.ready = Text(list, "GameFontHighlightSmall", C.muted)
	list.ready:SetText("Still ready")
	list.scroll = CreateFrame("ScrollFrame", nil, list, "UIPanelScrollFrameTemplate")
	list.scroll:SetPoint("TOPLEFT", 0, -(TOP + HEAD))
	list.content = CreateFrame("Frame", nil, list.scroll)
	list.content:SetSize(width, 10)
	list.scroll:SetScrollChild(list.content)
	list.fullWidth = width
	return list
end

--- Fill it with a pull that somebody died in. Returns its height.
function List.Fill(list, pull)
	if list.pull ~= pull then list.scroll:SetVerticalScroll(0) end
	list.pull = pull
	local all, count = #pull.deaths, List.Count(pull)
	local x = PAD + 34
	for i, choice in ipairs(CHOICES) do
		local button = list.first[i]
		button:SetShown(choice <= all)
		button:SetSelected(choice == ns.db.deaths.first)
		if choice <= all then
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", x, -8)
			x = x + 33
		end
	end
	list.all:SetText("All " .. all)
	list.all:SetSelected(ns.db.deaths.first == 0 or ns.db.deaths.first > all)
	list.all:ClearAllPoints()
	list.all:SetPoint("TOPLEFT", x + 8, -8)

	local scrolls = count > MOST
	local width = list.fullWidth - (scrolls and BAR or 0)
	list.scroll:SetSize(width, math.min(count, MOST) * ROW)
	list.content:SetSize(width, count * ROW)
	if list.scroll.ScrollBar then list.scroll.ScrollBar:SetShown(scrolls) end
	list.scroll:EnableMouseWheel(scrolls)
	list.ready:ClearAllPoints()
	list.ready:SetPoint("TOPRIGHT", -(PAD + 16 + (scrolls and BAR or 0)), -TOP)

	local avoidable, any = 0, false
	for i = 1, count do
		local death, row = pull.deaths[i], Row(list, i)
		local verdict = ns.Deaths.Judge(death)
		local hit = verdict.hit
		row.death = death
		row.time:SetText(death.into and ns.FormatTime(death.into) or "")
		row.icon:SetTexture(ns.DeathWindow.HitIcon(hit))
		row.name:SetText(List.NameText(death))
		local what = hit and (hit.environment and (ENVIRONMENT[hit.environment] or "Unknown") or ns.Deaths.HitName(hit)) or "The game did not say"
		what = what:sub(1, 1):upper() .. what:sub(2)
		local kind = KINDS[verdict.kind]
		if verdict.kind == "avoidable" then avoidable = avoidable + 1 end
		row.what:SetText(what .. (kind and " " .. Hex(verdict.kind == "avoidable" and C.dangerText or C.muted, kind) or ""))
		local taken = FillReady(row, death, verdict)
		any = any or death.defensives ~= nil or ns.PullDeaths.OnTheWay(death)
		local room = width - (PAD + 47 + 34 + 10) - taken - 6
		row.name:SetWidth(room)
		row.what:SetWidth(room)
		row:Show()
	end
	for i = count + 1, #rows do rows[i]:Hide() end
	list.ready:SetShown(any)
	list.avoidable:SetText(avoidable .. " of " .. count .. " from avoidable damage")
	local height = TOP + HEAD + math.min(count, MOST) * ROW
	list:SetHeight(height)
	return height
end

--- For the UI smoke test.
function List.Rows() return rows end

--------------------------------------------------------------------------------
-- The button "Latest pull: 5 deaths"
--

local button
local example -- the example's pull, while its list is open

local function BuildButton()
	W, C = ns.W, ns.W.C
	button = W.Button(UIParent, "", 160, 28)
	button:SetFrameStrata("MEDIUM")
	button:SetClampedToScreen(true)
	button:SetMovable(true)
	local point = ns.db.deaths.buttonPoint
	if point and point[1] then
		button:SetPoint(point[1], UIParent, point[2], point[3], point[4])
	else
		button:SetPoint("TOP", UIParent, "TOP", 0, -70)
	end
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetSize(20, 20)
	button.icon:SetPoint("LEFT", 4, 0)
	button.icon:SetTexture(ns.DeathWindow.HitIcon())
	button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	button.label = Text(button, "GameFontHighlightSmall", C.text)
	button.label:SetPoint("LEFT", button.icon, "RIGHT", 7, 0)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:SetScript("OnClick", function(_, which)
		local pull = button.pull
		if which == "RightButton" then
			pull.dismissed = true
			List.Sync()
		elseif ns.DeathWindow:IsList(pull) then
			ns.DeathWindow:Close()
		else
			ns.DeathWindow:ShowPull(pull)
		end
	end)
	button:RegisterForDrag("LeftButton")
	button:SetScript("OnDragStart", button.StartMoving)
	button:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.db.deaths.buttonPoint = {}
		ns.SavePoint(self, ns.db.deaths.buttonPoint)
	end)
	button:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("The latest pull's deaths", 1, 1, 1)
		GameTooltip:AddLine("Click to open or close the list. Drag to move the button. Right-click to take it away until the next pull.", C.muted[1], C.muted[2], C.muted[3], true)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", GameTooltip_Hide)
	button:HookScript("OnHide", GameTooltip_Hide)
end

--- Show the button or take it away, as things are now.
function List.Sync(fighting)
	local pull = example or ns.PullDeaths.Latest()
	local show = ns.db.deaths.button and pull ~= nil and #pull.deaths > 0 and not pull.dismissed
		and (pull == example or GetServerTime() - (pull.at or 0) < OLD)
		and not (fighting or InCombatLockdown() or IsEncounterInProgress())
	if show then
		if not button then BuildButton() end
		button.pull = pull
		button.label:SetText("Latest pull: " .. #pull.deaths .. (#pull.deaths == 1 and " death" or " deaths"))
		button:SetWidth(4 + 20 + 7 + button.label:GetStringWidth() + 10)
	end
	if button then button:SetShown(show and true or false) end
end

--- The example, from Preferences: the button too, when it is switched on, to be placed.
function List.Example()
	example = ns.PullDeaths.Example()
	ns.DeathWindow:ShowPull(example)
	List.Sync()
end

--- The window was closed.
function List.Closed()
	if not example then return end
	example = nil
	List.Sync()
end

--- For the UI smoke test.
function List.Button() return button end

ns:OnInit(function()
	local function Sync() List.Sync() end
	ns:Listen("PULL_DEATHS", Sync)
	ns:On("PLAYER_REGEN_DISABLED", function() List.Sync(true) end)
	ns:On("ENCOUNTER_START", function() List.Sync(true) end)
	ns:On("PLAYER_REGEN_ENABLED", Sync)
	ns:On("PLAYER_ENTERING_WORLD", Sync)
	-- (The fight still counts as going on when its end is told.)
	ns:On("ENCOUNTER_END", function() C_Timer.After(1, Sync) end)
end)
