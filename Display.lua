-- Display: what you see during a fight.
--
--   Text overlay - entries close to their time, as text only: "Combustion  4.8".
--                  No background or border, so nothing behind it is hidden. An icon
--                  in front of the text is optional (display.showIcon, on by default).
--                  Early heads-up lines are dimmed; the countdown is full strength;
--                  at zero the number becomes the now-text and the line fades out.
--   Queue        - small icons with time left for the next entries, a glance ahead.
--                  An entry leaves the queue when its first warning starts.
--
-- Both anchors are movable when unlocked and never take mouse input when locked.
local _, ns = ...

local Display = {}
ns.Display = Display

local LINE_WIDTH = 520
local MAX_LINES = 3
local MAX_QUEUE = 3
local QUEUE_GAP = 6
local TEXT_ICON = "Interface\\Icons\\INV_Misc_Note_01"

local anchor, queueAnchor
local lines = {} -- active lines, sorted by expiry
local linePool = {}
local queueEntries, queueStarts = {}, {}
local queueButtons = {}
local previewId = 0

--------------------------------------------------------------------------------
-- Text lines
--

local function LineHeight()
	local d = ns.db.display
	return math.max(d.fontSize, d.countdownSize) + 6
end

local function StyleLine(line)
	local d = ns.db.display
	line:SetSize(LINE_WIDTH, LineHeight())
	line.name:SetFont(d.font, d.fontSize, d.fontOutline)
	-- Room for a long name at a large size (it grows to the left of the centre).
	line.name:SetWidth(math.max(LINE_WIDTH / 2 - 6, d.fontSize * 16))
	line.number:SetFont(d.font, d.countdownSize, d.fontOutline)
	local entry = line.entry
	if entry and entry.kind == "text" and entry.color then
		line.name:SetTextColor(unpack(entry.color))
	else
		line.name:SetTextColor(unpack(d.fontColor))
	end
	-- Optional icon just left of the (right-aligned) name. Text entries have none.
	local icon = d.showIcon and entry and ns.GetEntryDisplay(entry)
	line.icon:SetShown(icon and true or false)
	if icon then
		line.icon:SetTexture(icon)
		line.icon:SetSize(d.fontSize + 2, d.fontSize + 2)
		line.icon:ClearAllPoints()
		line.icon:SetPoint("RIGHT", line.name, "RIGHT", -(line.name:GetStringWidth() + 6), 0)
	end
	if line.phase == "early" then
		line.number:SetTextColor(unpack(d.fontColor))
		line:SetAlpha(0.75)
	else
		line.number:SetTextColor(unpack(d.countdownColor))
		line:SetAlpha(1)
	end
end

local function CreateLine()
	local line = CreateFrame("Frame", nil, anchor)
	local half = LINE_WIDTH / 2 - 6

	-- Name ends at the centre and the number starts there, so the changing
	-- decimals never shift the name sideways.
	line.name = line:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	line.name:SetPoint("RIGHT", line, "CENTER", -6, 0)
	line.name:SetWidth(half)
	line.name:SetJustifyH("RIGHT")
	line.name:SetWordWrap(false)

	line.icon = line:CreateTexture(nil, "ARTWORK")
	line.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	line.icon:Hide()

	line.number = line:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	line.number:SetPoint("LEFT", line, "CENTER", 6, 0)
	line.number:SetWidth(half)
	line.number:SetJustifyH("LEFT")

	local flash = line:CreateAnimationGroup()
	flash:SetLooping("BOUNCE")
	local alpha = flash:CreateAnimation("Alpha")
	alpha:SetFromAlpha(1)
	alpha:SetToAlpha(0.35)
	alpha:SetDuration(0.3)
	line.flash = flash

	return line
end

local function AcquireLine()
	local line = table.remove(linePool) or CreateLine()
	line:Show()
	return line
end

local function ReleaseLine(line)
	line.flash:Stop()
	line:Hide()
	line:ClearAllPoints()
	line.entry = nil
	table.insert(linePool, line)
end

local function Layout()
	table.sort(lines, function(a, b) return a.expires < b.expires end)
	local d = ns.db.display
	local step = LineHeight() + d.spacing
	for i, line in ipairs(lines) do
		line:ClearAllPoints()
		if d.growUp then
			line:SetPoint("BOTTOM", anchor, "BOTTOM", 0, (i - 1) * step)
		else
			line:SetPoint("TOP", anchor, "TOP", 0, -(i - 1) * step)
		end
		line:SetShown(i <= MAX_LINES)
	end
end

local function FindLine(entry)
	for i, line in ipairs(lines) do
		if line.entry == entry then return line, i end
	end
end

--------------------------------------------------------------------------------
-- Queue
--

local function QueueButton(i)
	local b = queueButtons[i]
	if b then return b end
	b = CreateFrame("Frame", nil, queueAnchor)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetAllPoints()
	b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	b.time = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.time:SetPoint("TOP", b, "BOTTOM", 0, -2)
	b:Hide()
	queueButtons[i] = b
	return b
end

local function StyleQueue()
	local d = ns.db.display
	local size = d.queueIconSize
	for i = 1, MAX_QUEUE do
		local b = QueueButton(i)
		b:SetSize(size, size)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", queueAnchor, "TOPLEFT", (i - 1) * (size + QUEUE_GAP), 0)
		b.time:SetFont(d.font, math.max(9, math.floor(size * 0.4)), d.fontOutline)
	end
	local count = math.max(1, d.queueCount)
	queueAnchor:SetSize(count * size + (count - 1) * QUEUE_GAP, size + 16)
end

--- Show icons for queueEntries; time labels are set by RefreshQueueTimes.
local function RefreshQueueIcons()
	for i = 1, MAX_QUEUE do
		local b = QueueButton(i)
		local entry = queueEntries[i]
		if entry then
			if b.entry ~= entry then
				b.entry = entry
				local icon = ns.GetEntryDisplay(entry)
				b.icon:SetTexture(icon or TEXT_ICON)
			end
			b:Show()
		else
			b.entry = nil
			b:Hide()
		end
	end
end

local function RefreshQueueTimes(now)
	for i = #queueEntries, 1, -1 do
		local remaining = queueStarts[i] + queueEntries[i].time - now
		if remaining <= 0 then
			-- Only happens for preview entries; the engine moves real ones on first.
			table.remove(queueEntries, i)
			table.remove(queueStarts, i)
			RefreshQueueIcons()
		else
			queueButtons[i].time:SetText(ns.FormatTime(math.ceil(remaining)))
		end
	end
end

--------------------------------------------------------------------------------
-- Update loop (runs while there are lines or queued entries)
--

local function OnUpdate()
	local now = GetTime()
	local changed = false
	for i = #lines, 1, -1 do
		local line = lines[i]
		if line.fired then
			if now >= line.hideAt then
				table.remove(lines, i)
				ReleaseLine(line)
				changed = true
			end
		else
			local remaining = line.expires - now
			if line.preview then
				if remaining <= 0 then
					Display:FireReminder(line.entry)
				elseif line.phase == "early" and remaining <= line.previewWarn then
					Display:SetPhase(line.entry, "countdown")
				end
			end
			if not line.fired and not line.entry.noNumber then
				-- Shown when its name is said, a little ahead of the countdown: the number
				-- waits until the countdown begins.
				local waiting = line.phase == "countdown" and not line.preview and remaining > ns.WarnSeconds(line.entry) + 0.05
				line.number:SetText(waiting and "" or string.format("%.1f", math.max(0, remaining)))
			end
		end
	end
	if changed then Layout() end
	RefreshQueueTimes(now)
	if #lines == 0 and #queueEntries == 0 then
		anchor:SetScript("OnUpdate", nil)
	end
end

local function StartUpdates()
	anchor:SetScript("OnUpdate", OnUpdate)
end

--------------------------------------------------------------------------------
-- Public API (used by the engine)
--

--- The name of a line: the entry's name, after the word its look puts before it ("Cast").
local function LineName(entry)
	local _, name = ns.GetEntryDisplay(entry)
	if entry.hold or entry.noNumber then return name end
	local word = ns.LookWord(entry, "prefix")
	if word and ns.IsDefensive(entry) and (ns.picked[entry] == false or not (ns.picked[entry] or entry.spellID)) then word = nil end
	return word and (ns.LOOK_WORDS[word] .. " " .. name) or name
end

--- What a line shows at its time: the "now" text, or the word of the entry's look
--- ("Cast", "Use", "0"); nothing when the look has no word there.
local function NowText(entry)
	if entry.noNumber then return "" end
	if entry.kind ~= "spell" and entry.kind ~= "item" then return ns.db.display.nowText end
	local word = ns.LookWord(entry, "suffix")
	return word and ns.LOOK_WORDS[word] or ""
end

--- Show a text line counting down to `expires` (a GetTime() value).
--- `phase` is "early" (dimmed heads-up) or "countdown".
function Display:AddReminder(entry, expires, phase, isPreview, previewWarn)
	if FindLine(entry) then return end
	local line = AcquireLine()
	line.entry = entry
	line.expires = expires
	line.phase = phase or "countdown"
	line.fired = false
	line.preview = isPreview
	line.previewWarn = previewWarn or 0
	StyleLine(line) -- sets fonts; SetText errors on a FontString without one
	line.name:SetText(LineName(entry))
	StyleLine(line) -- again: the icon sits left of the text, whose width is known only now
	line.number:SetText(entry.noNumber and "" or string.format("%.1f", math.max(0, expires - GetTime())))
	table.insert(lines, line)
	Layout()
	StartUpdates()
end

--- The entry's name or icon changed while its line is up (a defensive whose first
--- choice went on cooldown).
function Display:UpdateReminder(entry)
	local line = FindLine(entry)
	if not line or line.fired then return end
	line.name:SetText(LineName(entry))
	StyleLine(line)
end

--- Move a line from its early heads-up to the countdown.
function Display:SetPhase(entry, phase)
	local line = FindLine(entry)
	if not line or line.fired then return end
	line.phase = phase
	StyleLine(line)
end

--- Switch a line to its "now" state: now-text, flash, hide after a moment.
function Display:FireReminder(entry)
	local line = FindLine(entry)
	if not line or line.fired then return end
	local d = ns.db.display
	line.fired = true
	line.phase = "now"
	StyleLine(line)
	-- Text-only entries (raid-note "Don't use" warnings) stay up longer and show no now-text.
	line.hideAt = GetTime() + (entry.showFor or d.nowDuration)
	line.number:SetText(NowText(entry))
	if d.flashOnNow and not entry.noNumber then
		line.flash:Play()
	end
end

--- Upcoming entries, sorted and capped by the caller. `starts[i]` is the start time
--- of the run entries[i] belongs to (several timelines can run together).
function Display:SetQueue(entries, starts)
	local count = math.min(#entries, ns.db.display.queueCount, MAX_QUEUE)
	local same = count == #queueEntries
	for i = 1, count do
		if queueEntries[i] ~= entries[i] or queueStarts[i] ~= starts[i] then same = false end
	end
	if same then return end
	for i = #queueEntries, 1, -1 do queueEntries[i], queueStarts[i] = nil, nil end
	for i = 1, count do queueEntries[i], queueStarts[i] = entries[i], starts[i] end
	RefreshQueueIcons()
	if count > 0 then
		RefreshQueueTimes(GetTime())
		StartUpdates()
	end
end

--- Drop one line, e.g. an entry of a phase that ended before it came up.
function Display:RemoveReminder(entry)
	local line, index = FindLine(entry)
	if not line then return end
	table.remove(lines, index)
	ReleaseLine(line)
	Layout()
end

function Display:ClearReminders()
	for i = #lines, 1, -1 do
		ReleaseLine(lines[i])
		lines[i] = nil
	end
	for i = #queueEntries, 1, -1 do queueEntries[i], queueStarts[i] = nil, nil end
	RefreshQueueIcons()
	anchor:SetScript("OnUpdate", nil)
end

--- Example lines (heads-up, countdown, text) and a queue, for positioning and styling.
function Display:ShowPreview()
	if ns.Engine:IsRunning() then return end
	self:ClearReminders()
	local now = GetTime()
	local function Example(entry)
		previewId = previewId - 1
		entry.id = previewId
		return entry
	end
	local examples = {
		Example({ kind = "spell", spellID = 190319, time = 4, warn = 5 }),
		Example({ kind = "text", text = "Move to green", color = { 0.3, 1, 0.3 }, time = 8, warn = 5, early = 10 }),
		Example({ kind = "spell", spellID = 45438, time = 12, warn = 5, early = 12 }),
	}
	for _, entry in ipairs(examples) do
		local phase = entry.time <= entry.warn and "countdown" or "early"
		self:AddReminder(entry, now + entry.time, phase, true, entry.warn)
	end
	local queue = {
		Example({ kind = "spell", spellID = 110959, time = 20 }),
		Example({ kind = "item", itemID = 212265, time = 30 }),
		Example({ kind = "spell", spellID = 55342, time = 45 }),
	}
	self:SetQueue(queue, { now, now, now })
end

--------------------------------------------------------------------------------
-- Style and anchors
--

--- Unlocked anchors are sized to their full content so there is something to grab.
local function SizeAnchors()
	local d = ns.db.display
	local count = d.locked and 1 or MAX_LINES
	anchor:SetSize(LINE_WIDTH, count * LineHeight() + (count - 1) * d.spacing)
	StyleQueue()
end

function Display:ApplyStyle()
	local d = ns.db.display
	anchor:SetScale(d.scale)
	queueAnchor:SetScale(d.scale)
	SizeAnchors()
	for _, line in ipairs(lines) do StyleLine(line) end
	for _, line in ipairs(linePool) do StyleLine(line) end
	Layout()
	-- queueCount may have shrunk.
	while #queueEntries > math.min(d.queueCount, MAX_QUEUE) do
		table.remove(queueEntries)
		table.remove(queueStarts)
	end
	RefreshQueueIcons()
end

--- Lock/unlock all movable frames (text overlay, queue and control frame).
function Display:SetLocked(locked, silent)
	ns.db.display.locked = locked
	for _, a in ipairs({ anchor, queueAnchor }) do
		a:EnableMouse(not locked)
		a.bg:SetShown(not locked)
		a.hint:SetShown(not locked)
	end
	SizeAnchors()
	-- Locking takes the examples away again (the user, 2026-12-15: nothing is left on
	-- screen that one no longer wants to look at).
	if locked and not ns.Engine:IsRunning() then self:ClearReminders() end
	if not locked then
		self:ShowPreview()
		if not silent then
			ns.Print("Unlocked: drag the text, queue and control frame where you want them. Lock with /mr lock or the button in the editor.")
		end
	end
	ns:Send("DISPLAY_LOCK_CHANGED", locked)
end

local DEFAULT_POINTS = {
	point = { "CENTER", "CENTER", 0, 180 },
	queuePoint = { "CENTER", "CENTER", 0, 60 },
}

local function ApplyPoint(frame, p)
	frame:ClearAllPoints()
	frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

function Display:ResetPosition()
	local d = ns.db.display
	for key, default in pairs(DEFAULT_POINTS) do
		local p = d[key]
		p[1], p[2], p[3], p[4] = default[1], default[2], default[3], default[4]
	end
	ApplyPoint(anchor, d.point)
	ApplyPoint(queueAnchor, d.queuePoint)
end

local function SavePoint(frame, target)
	local point, _, relativePoint, x, y = frame:GetPoint()
	target[1], target[2], target[3], target[4] = point, relativePoint, x, y
end
ns.SavePoint = SavePoint

local function CreateAnchor(name, pointKey, hintText)
	local a = CreateFrame("Frame", name, UIParent)
	a:SetFrameStrata("HIGH")
	a:SetClampedToScreen(true)
	a:SetMovable(true)
	a:EnableMouse(false)
	a:RegisterForDrag("LeftButton")
	a:SetScript("OnDragStart", a.StartMoving)
	a:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		SavePoint(self, ns.db.display[pointKey])
	end)
	ApplyPoint(a, ns.db.display[pointKey])

	a.bg = a:CreateTexture(nil, "BACKGROUND")
	a.bg:SetAllPoints()
	a.bg:SetColorTexture(0.2, 0.5, 1, 0.25)

	a.hint = a:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	a.hint:SetPoint("BOTTOM", a, "TOP", 0, 2)
	a.hint:SetText(hintText)
	return a
end

ns:OnInit(function()
	anchor = CreateAnchor("CritReminderDisplay", "point", "Text - drag to move")
	queueAnchor = CreateAnchor("CritReminderQueue", "queuePoint", "Queue - drag to move")
	Display:ApplyStyle()
	Display:SetLocked(ns.db.display.locked, true)
end)
