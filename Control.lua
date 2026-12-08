-- Control: small movable frame to start/stop a timeline by hand: a custom timeline, or a
-- target dummy timeline (which otherwise starts on entering combat). A run started here
-- keeps going until it ends or is stopped, also when combat ends.
local _, ns = ...

local Control = {}
ns.Control = Control

local frame, nameButton, playButton, clock

local function Selected()
	local tl = ns.GetTimelineById(ns.db.control.selected)
	if tl and (tl.kind == "custom" or tl.kind == "dummy") then return tl end
end

local function UpdateClock()
	local run = ns.Engine:GetRun()
	if run and run.source == "custom" then
		clock:SetText(ns.FormatTime(ns.Engine:GetElapsed()))
	else
		clock:SetText("0:00")
	end
end

function Control:Refresh()
	if not frame then return end
	local tl = Selected()
	nameButton:SetText(tl and tl.name or "Select timeline...")
	local run = ns.Engine:GetRun()
	local running = run and run.source == "custom"
	playButton:SetText(running and "Stop" or "Start")
	playButton:SetEnabled(running or (tl ~= nil and #tl.entries > 0))
	frame:SetScript("OnUpdate", running and UpdateClock or nil)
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

ns:OnInit(function()
	local c = ns.db.control
	frame = CreateFrame("Frame", "CritReminderControl", UIParent)
	frame:SetSize(230, 58)
	frame:SetFrameStrata("MEDIUM")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:SetPoint(c.point[1], UIParent, c.point[2], c.point[3], c.point[4])
	ns.W.Fill(frame, ns.W.C.bg, 0.92)
	ns.W.Border(frame)

	local title = ns.W.Caption(frame, "Crit Reminder")
	title:SetPoint("TOPLEFT", 8, -8)

	local close = ns.W.Button(frame, "x", 22, 18, function()
		Control:SetShown(false)
		ns.Print("The control frame is hidden. Show it again with /cr control or from the editor.")
	end, "ghost")
	close:SetPoint("TOPRIGHT", -2, -3)

	nameButton = ns.W.Button(frame, "", 130, 22, function(self)
		MenuUtil.CreateContextMenu(self, function(_, root)
			local any = false
			for _, section in ipairs({ { "custom", "Custom timelines" }, { "dummy", "Target dummy timelines" } }) do
				local titled = false
				for _, tl in ipairs(ns.db.timelines) do
					if tl.kind == section[1] then
						if not titled then
							root:CreateTitle(section[2])
							titled = true
						end
						any = true
						root:CreateRadio(tl.name, function() return ns.db.control.selected == tl.id end,
							function() Control:Select(tl) end)
					end
				end
			end
			if not any then
				root:CreateButton("Create one in the editor (/cr)", function() ns.Editor:Toggle() end)
			end
		end)
	end)
	nameButton:SetPoint("BOTTOMLEFT", 6, 7)

	playButton = ns.W.Button(frame, "Start", 50, 22, function()
		local run = ns.Engine:GetRun()
		if run and run.source == "custom" then
			ns.Engine:Stop("manual")
		else
			local tl = Selected()
			if tl and #tl.entries > 0 then
				ns.Engine:Start(tl, "custom")
			end
		end
	end)
	playButton:SetPoint("LEFT", nameButton, "RIGHT", 4, 0)
	playButton:SetLook("primary")

	clock = ns.W.Label(frame, "0:00", "GameFontHighlight")
	clock:SetPoint("LEFT", playButton, "RIGHT", 6, 0)

	-- Unlock overlay: covers the whole frame (buttons too) so it can be grabbed
	-- anywhere. Only shown while frames are unlocked, so it can't be moved by accident.
	local overlay = CreateFrame("Frame", nil, frame)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(frame:GetFrameLevel() + 20)
	overlay:EnableMouse(true)
	overlay:RegisterForDrag("LeftButton")
	overlay:SetScript("OnDragStart", function() frame:StartMoving() end)
	overlay:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		ns.SavePoint(frame, ns.db.control.point)
	end)
	local overlayBg = overlay:CreateTexture(nil, "BACKGROUND")
	overlayBg:SetAllPoints()
	overlayBg:SetColorTexture(0.2, 0.5, 1, 0.45)
	local overlayText = ns.W.Label(overlay, "Control frame - drag to move", "GameFontHighlightSmall")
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
	ns:Listen("TIMELINES_CHANGED", function() Control:Refresh() end)

	-- Only show on login when the player has a timeline to control.
	local hasCustom = false
	for _, tl in ipairs(ns.db.timelines) do
		if tl.kind == "custom" or tl.kind == "dummy" then hasCustom = true break end
	end
	frame:SetShown(c.shown and hasCustom)
	overlay:SetShown(false)
	if not ns.db.display.locked then
		ApplyLock(false)
	end
	Control:Refresh()
end)
