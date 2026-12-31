-- Control: the small movable box that stands in for the addon's window (the user's
-- design, 2026-12-15, in place of the frame that chose and started a custom or target
-- dummy timeline):
--   * "Minimize" in the window's title bar hides the window and leaves this box, whose
--     "Open" brings the window back: to look at the screen without closing the addon.
--   * "Start" on a custom timeline starts it, hides the window and shows this box with
--     the timeline's name, a clock and play / pause, stop and start over.
-- A run started here keeps going until it ends or is stopped, also when combat ends.
-- A timeline or note tried with "Play" has the same controls here while the window is
-- minimized; closing the box then stops it.
-- A target dummy timeline is not started from here any more: it starts on entering combat.
local _, ns = ...

local Control = {}
ns.Control = Control

local MEDIA = "Interface\\AddOns\\CritReminder\\Media\\"
local WIDTH, SMALL, TALL = 230, 30, 60
local frame, name, clock, play, stop, restart, open

local function Selected()
	local test = ns.Engine:GetTest()
	if test then return test end
	local tl = ns.GetTimelineById(ns.db.control.selected)
	if tl and tl.kind == "custom" then return tl end
end

local function Running()
	local tl = Selected()
	return tl ~= nil and ns.Engine:IsTimelineRunning(tl)
end

local function UpdateClock()
	clock:SetText(Running() and ns.FormatTime(ns.Engine:GetElapsed()) or "0:00")
end

function Control:Refresh()
	if not frame then return end
	local tl = Selected()
	local running = Running()
	local paused = running and ns.Engine:IsPaused()
	frame:SetHeight(tl and TALL or SMALL)
	for _, widget in ipairs({ name, clock, play, stop, restart }) do widget:SetShown(tl ~= nil) end
	if tl then
		name:SetText(tl.name)
		play.icon:SetTexture(MEDIA .. ((running and not paused) and "pause" or "play"))
		play.tipTitle = (running and not paused) and "Pause" or (paused and "Go on" or "Start")
		play:SetEnabled(running or ns.Engine.HasContent(tl))
		stop:SetEnabled(running)
		restart:SetEnabled(ns.Engine.HasContent(tl))
	end
	frame:SetScript("OnUpdate", running and not paused and UpdateClock or nil)
	UpdateClock()
end

function Control:Select(timeline)
	ns.db.control.selected = timeline and timeline.id or nil
	self:Refresh()
end

function Control:IsShown()
	return frame ~= nil and frame:IsShown()
end

function Control:SetShown(shown)
	ns.db.control.shown = shown
	frame:SetShown(shown)
	self:Refresh()
	ns:Send("CONTROL_SHOWN", shown)
end

--- The window steps aside and this box is left in its place.
function Control:Minimize()
	self.minimizing = true
	if ns.Editor:IsShown() then ns.Editor:Toggle() end
	self.minimizing = nil
	self:SetShown(true)
end

--- Starts a custom timeline by hand: the window steps aside, the box shows the controls.
function Control:Start(timeline)
	if not timeline or timeline.kind ~= "custom" or not ns.Engine.HasContent(timeline) then return false end
	self:Select(timeline)
	ns.Engine:Start(timeline, "custom")
	self:Minimize()
	return true
end

--- Play / pause: starts the timeline, pauses it while it runs, goes on when paused.
function Control:PlayPause()
	local tl = Selected()
	if not tl then return end
	if not Running() then
		if ns.Engine.HasContent(tl) then ns.Engine:Start(tl, "custom") end
	elseif ns.Engine:IsPaused() then
		ns.Engine:Resume()
	else
		ns.Engine:Pause()
	end
	self:Refresh()
end

function Control:Stop()
	if Running() then ns.Engine:Stop("manual") end
	self:Refresh()
end

function Control:Restart()
	local tl = Selected()
	if tl and ns.Engine.HasContent(tl) then ns.Engine:Start(tl, "custom") end
	self:Refresh()
end

local function IconButton(file, title, body, onClick)
	local W = ns.W
	local button = W.Button(frame, "", 28, 22, onClick)
	button.icon = button:CreateTexture(nil, "OVERLAY")
	button.icon:SetSize(14, 14)
	button.icon:SetPoint("CENTER")
	button.icon:SetTexture(MEDIA .. file)
	button.icon:SetVertexColor(W.C.text[1], W.C.text[2], W.C.text[3])
	button.tipTitle, button.tipBody = title, body
	button:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(self.tipTitle, 1, 1, 1)
		GameTooltip:AddLine(self.tipBody, W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", GameTooltip_Hide)
	return button
end

ns:OnInit(function()
	local W = ns.W
	local c = ns.db.control
	frame = CreateFrame("Frame", "CritReminderControl", UIParent)
	frame:SetSize(WIDTH, SMALL)
	frame:SetFrameStrata("MEDIUM")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:SetPoint(c.point[1], UIParent, c.point[2], c.point[3], c.point[4])
	-- Dragged with the mouse at any time, by any part that is not a button (the user, 2026-12-29).
	local function StartDrag() frame:StartMoving() end
	local function StopDrag()
		frame:StopMovingOrSizing()
		ns.SavePoint(frame, ns.db.control.point)
	end
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", StartDrag)
	frame:SetScript("OnDragStop", StopDrag)
	W.Fill(frame, W.C.bg, 0.92)
	W.Border(frame)

	local title = W.Caption(frame, "Crit Reminder")
	title:SetPoint("TOPLEFT", 8, -9)

	local close = W.Button(frame, "x", 22, 18, function()
		if ns.Engine:GetTest() and not ns.Editor:IsShown() then ns.Engine:Stop("box closed") end
		Control:SetShown(false)
		ns.Print("The small box is hidden. /cr opens the addon; a right-click on the minimap button shows the box again.")
	end, "ghost")
	close:SetPoint("TOPRIGHT", -2, -5)
	Control.close = close

	open = W.Button(frame, "Open", 54, 20, function()
		if not ns.Editor:IsShown() then ns.Editor:Toggle() end
		-- (The controls of a running timeline stay; else the box has done its job.)
		if not Running() or ns.Engine:GetTest() then Control:SetShown(false) end
	end, "primary")
	open:SetPoint("RIGHT", close, "LEFT", -4, 0)
	open:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Open Crit Reminder", 1, 1, 1)
		GameTooltip:AddLine("Brings the addon's window back.", W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
		GameTooltip:Show()
	end)
	open:HookScript("OnLeave", GameTooltip_Hide)
	Control.open = open

	play = IconButton("play", "Start", "Starts the timeline, pauses it while it runs, and goes on from where it was paused.", function() Control:PlayPause() end)
	play:SetPoint("BOTTOMLEFT", 6, 6)
	stop = IconButton("stop", "Stop", "Stops the timeline and takes its reminders off the screen.", function() Control:Stop() end)
	stop:SetPoint("LEFT", play, "RIGHT", 4, 0)
	restart = IconButton("restart", "Start over", "Starts the timeline again from 0:00.", function() Control:Restart() end)
	restart:SetPoint("LEFT", stop, "RIGHT", 4, 0)
	Control.play, Control.stop, Control.restart = play, stop, restart

	clock = W.Label(frame, "0:00", "GameFontHighlight")
	clock:SetPoint("LEFT", restart, "RIGHT", 8, 0)
	name = W.Label(frame, "", "GameFontHighlightSmall")
	name:SetPoint("LEFT", clock, "RIGHT", 8, 0)
	name:SetPoint("RIGHT", frame, "RIGHT", -8, 0)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)

	-- Unlock overlay: covers the whole frame (buttons too) while frames are unlocked, so
	-- that it is seen as one of those that can be moved, and can be grabbed anywhere.
	local overlay = CreateFrame("Frame", nil, frame)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(frame:GetFrameLevel() + 20)
	overlay:EnableMouse(true)
	overlay:RegisterForDrag("LeftButton")
	overlay:SetScript("OnDragStart", StartDrag)
	overlay:SetScript("OnDragStop", StopDrag)
	local overlayBg = overlay:CreateTexture(nil, "BACKGROUND")
	overlayBg:SetAllPoints()
	overlayBg:SetColorTexture(0.2, 0.5, 1, 0.45)
	local overlayText = W.Label(overlay, "Control frame - drag to move", "GameFontHighlightSmall")
	overlayText:SetPoint("CENTER")

	local function ApplyLock(locked)
		overlay:SetShown(not locked)
		if locked then
			frame:SetShown(ns.db.control.shown)
		else
			frame:Show() -- visible while positioning, even if normally hidden
		end
		Control:Refresh()
	end
	ns:Listen("DISPLAY_LOCK_CHANGED", ApplyLock)
	Control.ApplyLock = ApplyLock

	ns:Listen("RUN_STARTED", function() Control:Refresh() end)
	ns:Listen("RUN_STOPPED", function() Control:Refresh() end)
	ns:Listen("RUN_PAUSED", function() Control:Refresh() end)
	ns:Listen("TIMELINES_CHANGED", function() Control:Refresh() end)

	frame:SetShown(c.shown and true or false)
	overlay:SetShown(false)
	if not ns.db.display.locked then
		ApplyLock(false)
	end
	Control:Refresh()
end)
