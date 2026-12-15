-- Tour: a short guided walk through the addon, shown the first time the window is opened
-- (the user's idea, 2026-12-15, after an addon that greets a new player the same way). A
-- small window over the addon's own: a few sentences per step, read out by a recorded
-- voice, and the page it tells of is shown behind it. Next / Back / Skip tour; "Sound"
-- switches the voice off. It never comes back by itself; "Take the tour" on the About
-- page starts it again. The steps, their texts and clips are in TourData.lua, written by
-- tools/gen_tour_voice.py (the text shown is the text read).
-- Rule: when a page changes so that a step's sentence is no longer true, the step is
-- changed in the tool and recorded again.
local _, ns = ...

local Tour = {}
ns.Tour = Tour

local MEDIA = "Interface\\AddOns\\CritReminder\\Media\\tour\\"
local WIDTH, HEIGHT = 560, 210
local win, index, playing

local function Silence()
	if playing then
		StopSound(playing)
		playing = nil
	end
end

local function Speak(step)
	Silence()
	if ns.db.tourSound == false then return end
	local _, handle = PlaySoundFile(MEDIA .. step.key .. ".ogg", "Master")
	playing = handle
end

function Tour:IsShown()
	return win ~= nil and win:IsShown()
end

function Tour:Step()
	return index
end

function Tour:Show(to)
	local steps = ns.TourData
	index = math.max(1, math.min(#steps, to))
	local step = steps[index]
	if step.page then ns.Editor.ShowTab(step.page) end
	win.title:SetText(("Crit Reminder tour - %s"):format(step.title))
	win.count:SetText(("%d / %d"):format(index, #steps))
	win.text:SetText(step.text)
	win.back:SetEnabled(index > 1)
	win.next:SetText(index == #steps and "Finish" or "Next")
	win.skip:SetShown(index < #steps)
	win.sound:SetText(ns.db.tourSound == false and "Sound: off" or "Sound: on")
	Speak(step)
end

function Tour:Stop()
	Silence()
	if win then win:Hide() end
end

--- Starts the tour from its first step, over the addon's window (which is opened).
function Tour:Start()
	local W = ns.W
	ns.db.tourSeen = true
	if not ns.Editor:IsShown() then ns.Editor:Toggle() end
	if not win then
		win = W.Window("CritReminderTour", "Crit Reminder tour", WIDTH, HEIGHT)
		win:SetFrameStrata("DIALOG")
		win:HookScript("OnHide", Silence)
		win.text = W.Label(win, "", "GameFontHighlight")
		win.text:SetPoint("TOPLEFT", 18, -44)
		win.text:SetWidth(WIDTH - 36)
		win.text:SetJustifyH("LEFT")
		win.text:SetJustifyV("TOP")
		win.text:SetSpacing(3)
		W.Footer(win)
		win.next = W.Button(win, "Next", 90, 24, function()
			if index >= #ns.TourData then Tour:Stop() else Tour:Show(index + 1) end
		end, "primary")
		win.next:SetPoint("BOTTOMRIGHT", -16, 14)
		win.back = W.Button(win, "Back", 70, 24, function() Tour:Show(index - 1) end)
		win.back:SetPoint("RIGHT", win.next, "LEFT", -6, 0)
		win.count = W.Label(win, "", "GameFontDisableSmall")
		win.count:SetPoint("RIGHT", win.back, "LEFT", -12, 0)
		win.skip = W.Button(win, "Skip tour", 86, 24, function() Tour:Stop() end, "ghost")
		win.skip:SetPoint("BOTTOMLEFT", 16, 14)
		ns.Editor.Tip(win.skip, "Skip tour", "Closes the tour. It does not come back by itself; \"Take the tour\" under Preferences, About starts it again.")
		win.sound = W.Button(win, "", 90, 24, function()
			ns.db.tourSound = ns.db.tourSound == false
			Tour:Show(index)
		end)
		win.sound:SetPoint("LEFT", win.skip, "RIGHT", 6, 0)
		ns.Editor.Tip(win.sound, "Sound", "Whether each step is read out. The text is the same either way.")
	end
	-- Over the lower part of the addon's window, so the page it tells of shows above it.
	win:ClearAllPoints()
	win:SetPoint("BOTTOM", _G["CritReminderEditor"], "BOTTOM", 0, 24)
	win:Show()
	Tour:Show(1)
end

--- Called when the addon's window is opened: the tour, the first time only.
function Tour.Offer()
	if ns.db.tourSeen then return end
	Tour:Start()
end
