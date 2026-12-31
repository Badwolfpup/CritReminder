-- Small UI building blocks shared by the editor, pickers and settings.
local _, ns = ...

local W = {}
ns.W = W

-- Palette: dark flat panels, an accent colour, gold for times and selection. The values
-- below are the "Midnight" skin; W.ApplySkin swaps them (see SKINS).
local function rgb(hex)
	return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255 }
end

W.C = {
	bg = rgb("12151C"),       -- window
	bar = rgb("0D1016"),      -- title bar, footer
	panel = rgb("171B24"),    -- cards, sidebar
	control = rgb("1B202B"),  -- buttons
	field = rgb("12151C"),    -- inputs, track lanes
	border = rgb("323A4A"),
	divider = rgb("262C39"),
	text = rgb("E6E9EF"),
	soft = rgb("C9D0DC"),
	muted = rgb("9AA3B2"),
	accent = rgb("3FC7EB"),
	gold = rgb("F2B84B"),
	selected = rgb("2A3140"),
	danger = rgb("A8323A"),
	dangerText = rgb("FF8A8F"),
	on = rgb("4ADE80"),
	off = rgb("5B6578"),
	-- Kinds of entry: the rows of the track and their markers.
	offensive = rgb("FF8A5C"),
	defensive = rgb("6FD08C"),
	utility = rgb("B79CF2"),
	note = rgb("8FB4D9"),
	-- The raid's calls for a defensive, where they are drawn next to the red and gold of
	-- the damage they answer (the generated note's preview).
	callDefensive = rgb("5BC0EB"),
	callBig = rgb("E879F9"),
}
local C = W.C

-- Skins change colours only. Everything is built from the tables in W.C, so a skin
-- writes its values into those tables before the first window is built.
W.SKINS = {
	{ key = "midnight", name = "Midnight (blue and cyan)" },
	{
		key = "graphite", name = "Graphite (grey and gold)",
		colors = {
			bg = "14161A", bar = "0F1114", panel = "1B1E24", control = "22262D", field = "14161A",
			border = "30353E", divider = "262A31", text = "E6E8EB", soft = "C9CED6", muted = "9AA3AE",
			accent = "F2B84B", selected = "2A2E36", on = "6FD08C", off = "5B626E",
		},
	},
}

function W.SkinName(key)
	for _, skin in ipairs(W.SKINS) do
		if skin.key == key then return skin.name end
	end
	return W.SKINS[1].name
end

--- Use the colours of the skin `key`. Call once, before any window is built: frames
--- already drawn keep the colours they were made with (a skin change needs /reload).
function W.ApplySkin(key)
	for _, skin in ipairs(W.SKINS) do
		if skin.key == key and skin.colors then
			for name, hex in pairs(skin.colors) do
				local value = rgb(hex)
				C[name][1], C[name][2], C[name][3] = value[1], value[2], value[3]
			end
		end
	end
end

--- Solid colour behind a frame. Returns the texture.
function W.Fill(frame, color, alpha, layer)
	local tex = frame:CreateTexture(nil, layer or "BACKGROUND")
	tex:SetAllPoints()
	tex:SetColorTexture(color[1], color[2], color[3], alpha or 1)
	return tex
end

--- One-pixel border around a frame. Returns an object with :SetColor(color).
function W.Border(frame, color)
	local edges = {}
	for i = 1, 4 do
		edges[i] = frame:CreateTexture(nil, "BORDER")
	end
	edges[1]:SetPoint("TOPLEFT") edges[1]:SetPoint("TOPRIGHT") edges[1]:SetHeight(1)
	edges[2]:SetPoint("BOTTOMLEFT") edges[2]:SetPoint("BOTTOMRIGHT") edges[2]:SetHeight(1)
	edges[3]:SetPoint("TOPLEFT") edges[3]:SetPoint("BOTTOMLEFT") edges[3]:SetWidth(1)
	edges[4]:SetPoint("TOPRIGHT") edges[4]:SetPoint("BOTTOMRIGHT") edges[4]:SetWidth(1)
	local border = {}
	function border:SetColor(c, alpha)
		for _, e in ipairs(edges) do e:SetColorTexture(c[1], c[2], c[3], alpha or 1) end
	end
	border:SetColor(color or C.border)
	return border
end

--- A card: a panel-coloured frame content sits on.
function W.Panel(parent)
	local panel = CreateFrame("Frame", nil, parent)
	W.Fill(panel, C.panel)
	return panel
end

function W.Label(parent, text, template)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
	fs:SetText(text or "")
	fs:SetJustifyH("LEFT")
	if not template then fs:SetTextColor(C.text[1], C.text[2], C.text[3]) end
	return fs
end

--- Small muted heading, as above the sidebar groups in the design.
function W.Caption(parent, text)
	local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetText(text and text:upper() or "")
	fs:SetJustifyH("LEFT")
	fs:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
	return fs
end

-- Button text colours per look. Font objects keep the colour through state changes.
local fonts = {}
local function ButtonFont(key, color)
	if not fonts[key] then
		local font = CreateFont("CritReminderFont_" .. key)
		font:CopyFontObject(GameFontHighlightSmall)
		font:SetTextColor(color[1], color[2], color[3])
		-- Dark text on the accent colour reads thin. A shadow of the text's own colour,
		-- one pixel to the right, makes the letters thicker (the game has no bold font).
		if key == "primary" then
			font:SetShadowColor(color[1], color[2], color[3], 1)
			font:SetShadowOffset(1, 0)
		end
		fonts[key] = font
	end
	return fonts[key]
end

local LOOKS = {
	default = { fill = C.control, border = C.border, text = C.text },
	primary = { fill = C.accent, border = C.accent, text = C.bar },
	danger = { fill = C.bg, border = C.danger, text = C.dangerText },
	ghost = { fill = nil, border = nil, text = C.muted },
}

--- Flat button. look: nil | "primary" | "danger" | "ghost".
--- button:SetSelected(true) fills it with the accent colour (segmented controls, tabs).
function W.Button(parent, text, width, height, onClick, look)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width or 100, height or 22)
	button.fill = button:CreateTexture(nil, "BACKGROUND")
	button.fill:SetAllPoints()
	button.border = W.Border(button)
	local hover = button:CreateTexture(nil, "HIGHLIGHT")
	hover:SetAllPoints()
	hover:SetColorTexture(1, 1, 1, 0.07)

	function button:SetLook(name)
		self.look = name or "default"
		local l = LOOKS[self.selected and "primary" or self.look]
		self.fill:SetColorTexture(l.fill and l.fill[1] or 0, l.fill and l.fill[2] or 0, l.fill and l.fill[3] or 0, l.fill and 1 or 0)
		self.border:SetColor(l.border or C.border, l.border and 1 or 0)
		local key = self.selected and "primary" or self.look
		self:SetNormalFontObject(ButtonFont(key, l.text))
		self:SetHighlightFontObject(ButtonFont(key, l.text))
		self:SetDisabledFontObject(ButtonFont("disabled", C.off))
	end
	function button:SetSelected(selected)
		self.selected = selected and true or false
		self:SetLook(self.look)
	end
	local setEnabled = button.SetEnabled
	function button:SetEnabled(enabled)
		setEnabled(self, enabled)
		self:SetAlpha(enabled and 1 or 0.55)
	end

	button:SetLook(look)
	button:SetText(text)
	if onClick then
		button:SetScript("OnClick", onClick)
	end
	return button
end

--- Single-line edit box. onCommit(text) runs on Enter or when focus is lost.
--- Escape restores the last value set with box:SetValue().
function W.EditBox(parent, width, onCommit)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(width, 22)
	box:SetAutoFocus(false)
	box:SetFontObject(GameFontHighlightSmall)
	box:SetTextInsets(7, 7, 0, 0)
	W.Fill(box, C.field)
	local border = W.Border(box)
	box.value = ""
	function box:SetValue(text)
		self.value = text or ""
		self:SetText(self.value)
		self:SetCursorPosition(0)
	end
	box:SetScript("OnEnterPressed", function(self)
		self:ClearFocus()
	end)
	box:SetScript("OnEscapePressed", function(self)
		self:SetText(self.value)
		self:ClearFocus()
	end)
	box:SetScript("OnEditFocusGained", function()
		border:SetColor(C.accent)
	end)
	box:SetScript("OnEditFocusLost", function(self)
		border:SetColor(C.border)
		local text = self:GetText()
		if text ~= self.value and onCommit then
			onCommit(text)
		end
	end)
	return box
end

--- Numeric stepper: [label] [-] value [+]. Shift-click steps five times as far.
function W.Stepper(parent, labelText, minValue, maxValue, step, getValue, setValue, format)
	local frame = CreateFrame("Frame", nil, parent)
	frame:SetSize(300, 24)

	local label = W.Label(frame, labelText)
	label:SetPoint("LEFT")
	label:SetWidth(150)

	local value = W.Label(frame, "", "GameFontNormal")
	value:SetJustifyH("CENTER")
	value:SetWidth(60)

	local function Refresh()
		local v = getValue()
		value:SetText(format and format(v) or tostring(v))
	end

	local function Change(direction)
		local amount = step * (IsShiftKeyDown() and 5 or 1) * direction
		local v = ns.Clamp(getValue() + amount, minValue, maxValue)
		v = math.floor(v / step + 0.5) * step
		v = tonumber(string.format("%.4f", v)) -- avoid 0.6000000000000001 in saved data
		setValue(v)
		Refresh()
	end

	local minus = W.Button(frame, "-", 24, 22, function() Change(-1) end)
	minus:SetPoint("LEFT", label, "RIGHT", 4, 0)
	value:SetPoint("LEFT", minus, "RIGHT", 2, 0)
	local plus = W.Button(frame, "+", 24, 22, function() Change(1) end)
	plus:SetPoint("LEFT", value, "RIGHT", 2, 0)

	frame.label, frame.plus = label, plus -- (a "?" can stand after the plus)
	function frame:SetEnabled(on)
		minus:SetEnabled(on)
		plus:SetEnabled(on)
		value:SetAlpha(on and 1 or 0.4)
	end
	frame.Refresh = Refresh
	Refresh()
	return frame
end

function W.Checkbox(parent, labelText, getValue, setValue)
	local check = CreateFrame("CheckButton", nil, parent)
	check:SetSize(18, 18)
	W.Fill(check, C.field)
	W.Border(check)
	local mark = check:CreateTexture(nil, "ARTWORK")
	mark:SetPoint("TOPLEFT", 4, -4)
	mark:SetPoint("BOTTOMRIGHT", -4, 4)
	mark:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
	check:SetCheckedTexture(mark)
	local label = W.Label(check, labelText)
	label:SetPoint("LEFT", check, "RIGHT", 6, 0)
	check.label = label
	-- Clicking the label toggles too.
	check:SetHitRectInsets(0, -(label:GetStringWidth() + 8), 0, 0)
	check:SetScript("OnClick", function(self)
		setValue(self:GetChecked() and true or false)
	end)
	function check:Refresh()
		self:SetChecked(getValue() and true or false)
	end
	check:Refresh()
	return check
end

--- Color swatch button; color is an {r, g, b} table edited in place.
function W.ColorSwatch(parent, labelText, getColor, onChange)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(20, 20)
	local border = button:CreateTexture(nil, "BACKGROUND")
	border:SetAllPoints()
	border:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
	local swatch = button:CreateTexture(nil, "ARTWORK")
	swatch:SetPoint("TOPLEFT", 2, -2)
	swatch:SetPoint("BOTTOMRIGHT", -2, 2)
	local label = W.Label(button, labelText)
	label:SetPoint("LEFT", button, "RIGHT", 6, 0)

	-- getColor may return nil when there is nothing to edit yet.
	function button:Refresh()
		local c = getColor()
		if not c then return end
		swatch:SetColorTexture(c[1], c[2], c[3], 1)
	end

	local function Apply(r, g, b)
		local c = getColor()
		if not c then return end
		c[1], c[2], c[3] = r, g, b
		button:Refresh()
		if onChange then onChange() end
	end

	button:SetScript("OnClick", function()
		local c = getColor()
		if not c then return end
		ColorPickerFrame:SetupColorPickerAndShow({
			r = c[1], g = c[2], b = c[3],
			hasOpacity = false,
			swatchFunc = function()
				Apply(ColorPickerFrame:GetColorRGB())
			end,
			cancelFunc = function(previous)
				Apply(previous.r, previous.g, previous.b)
			end,
		})
	end)

	button:Refresh()
	return button
end

--- Button that opens a context menu. generator(owner, rootDescription) builds it.
function W.MenuButton(parent, width, getText, generator)
	local button = W.Button(parent, "", width, 22)
	function button:Refresh()
		self:SetText(getText())
	end
	button:SetScript("OnClick", function(self)
		MenuUtil.CreateContextMenu(self, function(owner, root)
			generator(owner, root)
		end)
	end)
	button:Refresh()
	return button
end

--- Icon button with a tooltip, used in pickers and on the timeline track.
function W.IconButton(parent, size)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(size, size)
	button.icon = button:CreateTexture(nil, "ARTWORK")
	button.icon:SetAllPoints()
	button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.25)
	return button
end

local HEADER_H = 30

-- Escape closes one of the addon's windows per press, the topmost. The game hides every
-- frame named in UISpecialFrames at one press, so the windows are not in that list: one
-- unseen frame is, shown as long as any window is open. When the game hides it, it closes
-- the topmost window and shows itself again if more are open.
local windows, opened = {}, 0
local STRATA = { HIGH = 1, DIALOG = 2 }
local escape = CreateFrame("Frame", "CritReminderEscape")
escape:Hide()
table.insert(UISpecialFrames, "CritReminderEscape")

--- Whether window `a` lies over `b`: never one that is locked under another, then as drawn.
local function IsAbove(a, b)
	local lockedA, lockedB = (a.covers or 0) > 0, (b.covers or 0) > 0
	if lockedA ~= lockedB then return lockedB end
	local strataA, strataB = STRATA[a:GetFrameStrata()] or 0, STRATA[b:GetFrameStrata()] or 0
	if strataA ~= strataB then return strataA > strataB end
	if a:GetFrameLevel() ~= b:GetFrameLevel() then return a:GetFrameLevel() > b:GetFrameLevel() end
	return a.opened > b.opened
end

local function Topmost()
	local top
	for _, window in ipairs(windows) do
		if window:IsShown() and (not top or IsAbove(window, top)) then top = window end
	end
	return top
end

local function SyncEscape()
	escape:SetShown(Topmost() ~= nil)
end

escape:SetScript("OnHide", function()
	local top = Topmost()
	if top then top:Hide() end
	SyncEscape()
end)

--- Movable window in the design's style: dark body, darker title bar, "x" to close.
--- Content starts below the title bar (about 32 px down).
--- Callers add to OnShow and OnHide with HookScript: SetScript would take away what Escape needs.
function W.Window(name, title, width, height)
	local frame = CreateFrame("Frame", name, UIParent)
	frame:SetSize(width, height)
	-- A frame with no anchor is never drawn; callers may re-anchor after ClearAllPoints.
	frame:SetPoint("CENTER")
	-- Main windows sit at HIGH and the dialogs opened from them at DIALOG (set by the
	-- caller). Nothing goes higher: Blizzard's dropdown menus draw at FULLSCREEN_DIALOG
	-- and would open behind a window in that layer.
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame.opened = 0
	frame:SetScript("OnShow", function(self)
		opened = opened + 1
		self.opened = opened
		self:Raise()
		SyncEscape()
	end)
	frame:SetScript("OnHide", SyncEscape)
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	W.Fill(frame, C.bg)
	W.Border(frame)

	local bar = frame:CreateTexture(nil, "BORDER")
	bar:SetPoint("TOPLEFT", 1, -1)
	bar:SetPoint("TOPRIGHT", -1, -1)
	bar:SetHeight(HEADER_H)
	bar:SetColorTexture(C.bar[1], C.bar[2], C.bar[3], 1)
	local line = frame:CreateTexture(nil, "ARTWORK")
	line:SetPoint("TOPLEFT", bar, "BOTTOMLEFT")
	line:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT")
	line:SetHeight(1)
	line:SetColorTexture(C.divider[1], C.divider[2], C.divider[3], 1)
	frame.titleBar = bar

	frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	frame.title:SetPoint("LEFT", bar, "LEFT", 14, 0)
	frame.title:SetText(title)

	local close = W.Button(frame, "x", 26, 22, function() frame:Hide() end, "ghost")
	close:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
	frame.close = close

	frame:Hide()
	table.insert(windows, frame)
	return frame
end

-- Windows that open over another (pickers, the import window, the generated note's
-- preview and what opens from it): while one is shown, the window under it cannot be
-- clicked, moved or closed. So they are closed in the order they were opened, and the
-- addon's window is not closed by mistake under them.
local stack = {}

local function Covered(under, change)
	under.covers = (under.covers or 0) + change
	if not under.cover then
		under.cover = CreateFrame("Frame", nil, under)
		under.cover:SetAllPoints(under)
		under.cover:EnableMouse(true)
	end
	under.cover:SetFrameLevel(under:GetFrameLevel() + 200)
	under.cover:SetShown(under.covers > 0)
end

--- Call once for a window that opens over the addon's other windows.
function W.Over(top)
	top:HookScript("OnShow", function(self)
		if self.stacked then return end
		self.stacked = true
		local under = stack[#stack] or _G["CritReminderEditor"]
		if under == self or not (under and under:IsShown()) then under = nil end
		self.under = under
		table.insert(stack, self)
		if under then
			Covered(under, 1)
			self:Raise()
		end
	end)
	top:HookScript("OnHide", function(self)
		-- Still "shown" when the game's whole interface is hidden (Alt+Z): it comes back as it was.
		if not self.stacked or self:IsShown() then return end
		self.stacked = nil
		for i = #stack, 1, -1 do
			if stack[i] == self then table.remove(stack, i) end
		end
		local under = self.under
		self.under = nil
		if under then Covered(under, -1) end
	end)
end

--- Dark strip along the bottom of a dialog, behind its Cancel / Add buttons.
function W.Footer(frame, height)
	local bar = frame:CreateTexture(nil, "BORDER")
	bar:SetPoint("BOTTOMLEFT", 1, 1)
	bar:SetPoint("BOTTOMRIGHT", -1, 1)
	bar:SetHeight(height or 50)
	bar:SetColorTexture(C.bar[1], C.bar[2], C.bar[3], 1)
	local line = frame:CreateTexture(nil, "ARTWORK")
	line:SetPoint("BOTTOMLEFT", bar, "TOPLEFT")
	line:SetPoint("BOTTOMRIGHT", bar, "TOPRIGHT")
	line:SetHeight(1)
	line:SetColorTexture(C.divider[1], C.divider[2], C.divider[3], 1)
	return bar
end
