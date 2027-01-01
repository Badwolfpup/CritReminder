-- Editor: main window (/cr). Three columns: the timelines on the left, the track and the
-- entry list of the selected timeline in the middle, and on the right a panel that edits
-- the selected entry (changes apply at once, there is no Save).
local _, ns = ...

local Editor = {}
ns.Editor = Editor

local W -- ns.W, set on build
local WINDOW_W = 1240
local WINDOW_BASE_H = 620 -- window height without the track, which grows with its rows
local SIDEBAR_W = 240
local SIDEBAR_GAP = 14
local INSPECTOR_W = 290 -- panel on the right that edits the selected entry
local INSPECTOR_GAP = 14
local DETAIL_W = INSPECTOR_W - 24
local TICK_PX = 52 -- width of one grid step when zoomed in
local ZOOMS = { 0, 15, 10, 5 } -- seconds per grid step; 0 = the whole phase fits
local VIEW_BAR_H = 22 -- scroll bar and zoom buttons under the track
local LANE_LABEL_W = 74 -- lane names left of the track
local LANES = 3
local MARKER = 24 -- icon size
local BORDER = 1 -- frame around the icon
local GAP = 2 -- space between two markers, sideways and between rows
local OUTER = MARKER + 2 * BORDER
local ROW_H = OUTER + GAP -- one row of markers inside a lane
local MAX_ROWS = 3 -- entries at the same time stack this deep in a lane
local COLLAPSED_H = 12 -- a collapsed lane: only a dash per entry
local MINI_W = 2
local RULER_H = 16
local LIST_ROW_H = 22
local TEXT_ICON = "Interface\\Icons\\INV_Misc_Note_01"

local frame, timelinesPanel, settingsPanel, audioPanel, deathPanel, aboutPanel, generatePanel, cooldownsPanel, emptyHint
---@type Frame
local rightPanel
-- The track's view: its width follows the window; zooming in makes the content
-- wider than the track, and scrollX is how far it is scrolled.
local trackW = 564
local listW = 600 -- entry list; follows the track
local pps = 1 -- pixels per second
local contentW = trackW
local scrollX = 0
local revealEntry -- scroll this entry into view on the next refresh
local viewBar = {}
local shownBands = {} -- bands of the track as last drawn
---@type Frame|{raidTitle: FontString}
local sidebar
local sidebarButtons, sidebarHeaders = {}, {}
local header = {}
---@type Frame
local track
---@type Frame|BackdropTemplate
local dragLabel
local markers, ticks = {}, {}
---@type ScrollFrame
local list
---@type Frame
local listContent
local listRows = {}
local detail = {}
local selectedTimeline, selectedEntry
local selectedPhase = 1 -- phase tab shown for raid timelines and notes
local phaseBar = {} -- phase tabs and controls above the track
local NextFreeTime -- defined with the add buttons

--------------------------------------------------------------------------------
-- Helpers
--

local function EntryIcon(entry)
	local icon = ns.GetEntryDisplay(entry)
	return icon or TEXT_ICON
end

--- Put an entry's picture on a texture. A raid note's Defensive / Big defensive / Use CDs
--- is the player's own first spell for it, or a plain coloured tile when they have none
--- (never a spell icon of its own: it was taken for a spell). Returns the short word for
--- such a call ("Def", "Big", "CDs") and whether it is the plain tile; else nil.
local function SetEntryIcon(texture, entry)
	local look = selectedTimeline and selectedTimeline.kind == "note" and ns.Notes.CallLook(selectedTimeline, entry)
	if not look then
		texture:SetTexture(EntryIcon(entry))
		return nil
	end
	if look.icon then
		texture:SetTexture(look.icon)
	else
		texture:SetColorTexture(look.colour[1], look.colour[2], look.colour[3], 1)
	end
	return look.tag, look.icon == nil
end

local function EntryKindLabel(entry)
	if entry.kind == "spell" then
		return (entry.role == "def" and "Defensive") or (entry.role == "util" and "Utility") or "Offensive"
	end
	if entry.kind == "item" then return "Utility" end
	if entry.kind == "cd" then return "Cooldown" end
	if entry.kind == "event" then return "Raid event" end
	return "Text"
end

local function Zoom()
	return ns.db.editor.zoom or 0
end

--- Seconds per grid step: the zoom step, or when everything fits, the finest one
--- that still leaves room for the time labels.
local function TickStep()
	if Zoom() ~= 0 then return Zoom() end
	for _, step in ipairs({ 5, 10, 15, 30, 60, 120 }) do
		if step * pps >= 34 then return step end
	end
	return 300
end

--- Length of what the track shows: the selected phase, or the whole timeline.
local function ViewLength()
	if ns.IsPhased(selectedTimeline) then return ns.PhaseLength(selectedTimeline, selectedPhase) end
	return selectedTimeline.length
end

--- Entries on the track and in the list: those of the selected phase.
local function ViewEntries()
	if not ns.IsPhased(selectedTimeline) then return selectedTimeline.entries end
	local list = {}
	for _, e in ipairs(selectedTimeline.entries) do
		if (e.phase or 1) == selectedPhase then table.insert(list, e) end
	end
	return list
end

--- Scale and scroll limits for the selected timeline and zoom.
local function UpdateScale()
	local length = math.max(1, ViewLength())
	if Zoom() == 0 then pps = trackW / length else pps = TICK_PX / Zoom() end
	contentW = length * pps
	scrollX = ns.Clamp(scrollX, 0, math.max(0, contentW - trackW))
end

local function TimeToX(t)
	return t * pps - scrollX
end

--- Seconds added to the times of the shown phase: a phase on a timer shows the fight's
--- clock (see ns.PhaseOffset). Entries keep their time from the start of the phase.
local function Offset()
	if not selectedTimeline or not ns.IsPhased(selectedTimeline) then return 0 end
	return ns.PhaseOffset(selectedTimeline, selectedPhase)
end

--------------------------------------------------------------------------------
-- Sidebar
--

local ROW_W = SIDEBAR_W - 30 -- room for the scroll bar
local sidebarContent -- scroll child
local bossRows = {}
local bossAddRow
local expandedBoss -- encounterID expanded in the sidebar
-- The window has three tabs. "My Timeline" and "Raid Note" are the same editor with the
-- list on the left filtered: "my" = own timelines, "note" = raid notes.
local sidebarMode = "my"
local ShowTab

local function ModeOf(timeline)
	return timeline.kind == "note" and "note" or "my"
end

local function SidebarButton(index)
	local button = sidebarButtons[index]
	if not button then
		button = CreateFrame("Button", nil, sidebarContent)
		button:SetSize(ROW_W, 22)
		button.bg = button:CreateTexture(nil, "BACKGROUND")
		button.bg:SetAllPoints()
		button.bg:SetColorTexture(W.C.selected[1], W.C.selected[2], W.C.selected[3], 1)
		local hl = button:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)
		button.dot = button:CreateTexture(nil, "ARTWORK")
		button.dot:SetSize(8, 8)
		button.dot:SetPoint("LEFT", 6, 0)
		button.text = W.Label(button, "")
		button.text:SetPoint("LEFT", button.dot, "RIGHT", 6, 0)
		button.text:SetPoint("RIGHT", -4, 0)
		button.text:SetWordWrap(false)
		button:SetScript("OnClick", function(self)
			Editor:SelectTimeline(self.timeline)
		end)
		sidebarButtons[index] = button
	end
	button:Show()
	return button
end

local function SidebarHeader(kind)
	local h = sidebarHeaders[kind]
	if not h then
		h = CreateFrame("Frame", nil, sidebarContent)
		h:SetSize(ROW_W, 24)
		h.text = W.Label(h, ns.KIND_LABELS[kind], "GameFontNormal")
		h.text:SetPoint("LEFT", 2, 0)
		h.add = W.Button(h, "+ New", 50, 20, function()
			local tl = ns.CreateTimeline(kind)
			if kind == "custom" then
				if not ns.db.control.selected then
					ns.db.control.selected = tl.id
				end
			end
			ns:Send("TIMELINES_CHANGED")
			Editor:SelectTimeline(tl)
		end)
		h.add:SetPoint("RIGHT")
		h.add:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("New " .. ns.KIND_LABELS[kind]:lower() .. " timeline", 1, 1, 1)
			GameTooltip:AddLine(kind == "dummy"
				and "Starts by itself when you enter combat outside a boss fight, for practice on a target dummy, if it is marked Active."
				or "Starts only when you press Play here or Start in the control frame. For anything that is not a raid boss: a dungeon pull, an opener to practise.",
				W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
			GameTooltip:Show()
		end)
		h.add:HookScript("OnLeave", GameTooltip_Hide)
		sidebarHeaders[kind] = h
	end
	return h
end

local function BossRow(index, boss)
	local row = bossRows[index]
	if not row then
		row = CreateFrame("Button", nil, sidebarContent)
		row:SetSize(ROW_W, 24)
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)
		row.portrait = row:CreateTexture(nil, "ARTWORK")
		row.portrait:SetSize(22, 22)
		row.portrait:SetPoint("LEFT", 2, 0)
		row.text = W.Label(row, "", "GameFontHighlightSmall")
		row.text:SetPoint("LEFT", row.portrait, "RIGHT", 6, 0)
		row.text:SetPoint("RIGHT", -18, 0)
		row.text:SetWordWrap(false)
		row.count = W.Label(row, "", "GameFontDisableSmall")
		row.count:SetPoint("RIGHT", -2, 0)
		row:SetScript("OnClick", function(self)
			expandedBoss = (expandedBoss ~= self.encounterID) and self.encounterID or nil
			Editor:Refresh()
		end)
		bossRows[index] = row
	end
	row.encounterID = boss.encounterID
	row.portrait:SetTexture(boss.portrait)
	row.text:SetText(boss.name)
	row:Show()
	return row
end

--- Difficulty for new raid timelines/notes: the one last used.
--- A raid note is made for Heroic or Mythic only (the user, 2026-12-15).
local function NewDifficulty(kind)
	local last = ns.db.editor.difficulty or 15
	if kind == "note" and last ~= 15 and last ~= 16 then return 15 end
	return last
end

local function CreateForBoss(kind)
	local tl = ns.CreateTimeline(kind, expandedBoss, NewDifficulty(kind))
	ns:Send("TIMELINES_CHANGED")
	Editor:SelectTimeline(tl)
end

local function BossAddRow()
	if not bossAddRow then
		bossAddRow = CreateFrame("Frame", nil, sidebarContent)
		bossAddRow:SetSize(ROW_W, 22)
		local function Tip(button, title, body)
			button:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(title, 1, 1, 1)
				GameTooltip:AddLine(body, W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
				GameTooltip:Show()
			end)
			button:SetScript("OnLeave", GameTooltip_Hide)
		end
		local own = W.Button(bossAddRow, "+ My timeline", ROW_W - 8, 20, function() CreateForBoss("raid") end)
		own:SetPoint("LEFT", 4, 0)
		Tip(own, "My timeline", "Your own reminders for this boss: your spells, trinkets, potions and texts. "
			.. "Only you see it; it is never sent to anyone.")
		local note = W.Button(bossAddRow, "+ Raid note", ROW_W - 8, 20, function() CreateForBoss("note") end)
		note:SetPoint("LEFT", 4, 0)
		bossAddRow.own, bossAddRow.note = own, note
		Tip(note, "Raid note", "The raid leader's plan for the whole raid: who uses which cooldown and when. "
			.. "It is sent to the group, and each player sees only their own part.")
	end
	bossAddRow.own:SetShown(sidebarMode == "my")
	bossAddRow.note:SetShown(sidebarMode == "note")
	bossAddRow:Show()
	return bossAddRow
end

local function PlaceTimelineButton(used, tl, y, indent)
	local b = SidebarButton(used)
	b.timeline = tl
	b:SetPoint("TOPLEFT", sidebarContent, "TOPLEFT", indent, y)
	b:SetWidth(ROW_W - indent)
	if tl.kind == "raid" or tl.kind == "note" then -- the heading above says which
		b.text:SetText(ns.GetDifficulty(tl.difficultyID).short .. "  " .. tl.name)
	else
		b.text:SetText(tl.name)
	end
	b.bg:SetShown(tl == selectedTimeline)
	local active = (tl.kind == "custom" and ns.db.control.selected == tl.id) or (tl.kind ~= "custom" and tl.enabled)
	if active then
		b.dot:SetColorTexture(W.C.on[1], W.C.on[2], W.C.on[3], 1)
	else
		b.dot:SetColorTexture(W.C.off[1], W.C.off[2], W.C.off[3], 1)
	end
end

local function RefreshSidebar()
	for _, b in ipairs(sidebarButtons) do b:Hide() end
	for _, r in ipairs(bossRows) do r:Hide() end
	if bossAddRow then bossAddRow:Hide() end
	if selectedTimeline and selectedTimeline.encounterID then
		expandedBoss = expandedBoss or selectedTimeline.encounterID
	end
	local y = -4
	local used = 0
	local mine = sidebarMode == "my"
	sidebar.roster:SetShown(not mine)
	for _, kind in ipairs({ "dummy", "custom" }) do
		local h = SidebarHeader(kind)
		h:SetShown(mine)
		if mine then
			h:SetPoint("TOPLEFT", sidebarContent, "TOPLEFT", 0, y)
			y = y - 26
			for _, tl in ipairs(ns.db.timelines) do
				if tl.kind == kind then
					used = used + 1
					PlaceTimelineButton(used, tl, y, 0)
					y = y - 24
				end
			end
			y = y - 10
		end
	end

	sidebar.raidTitle:SetPoint("TOPLEFT", sidebarContent, "TOPLEFT", 2, y - 4)
	y = y - 26
	for index, boss in ipairs(ns.GameData.raid.bosses) do
		local row = BossRow(index, boss)
		row:SetPoint("TOPLEFT", sidebarContent, "TOPLEFT", 0, y)
		y = y - 26
		local count = 0
		-- Under the expanded boss: what this tab is for, own timelines or raid notes.
		local kind = mine and "raid" or "note"
		for _, tl in ipairs(ns.db.timelines) do
			if tl.encounterID == boss.encounterID and tl.kind == kind then
				count = count + 1
				if expandedBoss == boss.encounterID then
					used = used + 1
					PlaceTimelineButton(used, tl, y, 12)
					y = y - 24
				end
			end
		end
		row.count:SetText(count > 0 and tostring(count) or "")
		if expandedBoss == boss.encounterID then
			BossAddRow():SetPoint("TOPLEFT", sidebarContent, "TOPLEFT", 0, y)
			y = y - 28
		end
	end
	sidebarContent:SetHeight(-y + 4)
end

--------------------------------------------------------------------------------
-- Track (draggable markers)
--

--- Left edge of an entry's marker (frame included): exactly on its time, so it lines
--- up with the grid. The last ones stop at the right edge of the track.
--- Where a row is drawn: at the player's own time for a row of a raid note that has
--- one (Notes.OwnTime), else at its time.
local function ShownTime(entry)
	local tl = selectedTimeline
	if tl and tl.kind == "note" and tl.key and ns.Notes.IsMine(entry) then
		return ns.Notes.OwnTime(tl, entry) or entry.time
	end
	return entry.time
end

--- May this row be dragged in a note that is someone else's? Only to a time of the
--- player's own, and only a row that applies to them (the user, 2026-12-15).
local function OwnDrag(entry)
	local tl = selectedTimeline
	return tl ~= nil and tl.kind == "note" and ns.Notes.Locked(tl) and ns.Notes.IsMine(entry)
end

local function MarkerLeft(entry, width)
	return ns.Clamp(ShownTime(entry) * pps, 0, math.max(0, contentW - width)) - scrollX
end

local function PositionMarker(marker)
	local size = marker.mini and MINI_W or MARKER
	local x = MarkerLeft(marker.entry, size + 2 * BORDER)
	local y = marker.top - BORDER
	marker.left = x
	marker:ClearAllPoints()
	marker:SetPoint("TOPLEFT", track, "TOPLEFT", x + BORDER, y)
	if marker.mini then
		marker.tail:Hide()
		return
	end
	-- The lighter tail is the warning: how long before its time the entry shows.
	local lead = math.max(ns.EarlySeconds(marker.entry), ns.WarnSeconds(marker.entry))
	local width = math.min(lead * pps, x + scrollX)
	marker.tail:ClearAllPoints()
	marker.tail:SetPoint("TOPRIGHT", track, "TOPLEFT", x, y - (MARKER - 6) / 2)
	marker.tail:SetSize(math.max(1, width), 6)
	marker.tail:SetShown(width >= 1)
end

--- Saved per kind of timeline, since the lanes differ ("Cooldowns" vs "Offensive").
local function LaneKey(lane)
	return (selectedTimeline.kind == "note" and "note" or "my") .. lane
end

--- Own timelines: Offensive, Defensive, Utility, Text. Raid notes: Cooldowns, Events, Text,
--- and as lane 4 the externals and utility spells (NOTE_SUPPORT), drawn under Cooldowns.
local NOTE_SUPPORT = 4
local function LaneNames()
	if selectedTimeline.kind == "note" then return { "Cooldowns", "Events", "Text", "Ext / Util" } end
	return { "Offensive", "Defensive", "Utility", "Text" }
end

local LaneOf

--- The lanes top to bottom. A raid note shows "Ext / Util" only when it has such an entry
--- in the phase on screen: most fights have none.
local function LaneOrder()
	if selectedTimeline.kind ~= "note" then return { 1, 2, 3, 4 } end
	local phase = ns.IsPhased(selectedTimeline) and selectedPhase or nil
	for _, e in ipairs(selectedTimeline.entries) do
		if LaneOf(e) == NOTE_SUPPORT and (not phase or (e.phase or 1) == phase) then return { 1, NOTE_SUPPORT, 2, 3 } end
	end
	return { 1, 2, 3 }
end

local function IsLaneCollapsed(lane)
	local collapsed = ns.db.editor.collapsed
	return collapsed ~= nil and collapsed[LaneKey(lane)] == true
end

local function ToggleLane(lane)
	if not selectedTimeline then return end
	ns.db.editor.collapsed = ns.db.editor.collapsed or {}
	local key = LaneKey(lane)
	ns.db.editor.collapsed[key] = not ns.db.editor.collapsed[key] or nil
	Editor:Refresh()
end

--- Lane of an entry; see LaneNames.
function LaneOf(entry)
	if entry.kind == "cd" then return ns.Notes.IsSupport(entry.spellID) and NOTE_SUPPORT or 1 end
	if entry.kind == "event" then return 2 end
	if entry.kind == "spell" then return (entry.role == "def" and 2) or (entry.role == "util" and 3) or 1 end
	if entry.kind == "item" then return 3 end
	return selectedTimeline.kind == "note" and 3 or 4
end

--- Colour of a lane: the bar in front of its name and the frame of its markers.
local function LaneColor(lane)
	local C = W.C
	if selectedTimeline.kind == "note" then
		return (lane == 1 and C.defensive) or (lane == 2 and C.offensive) or (lane == NOTE_SUPPORT and C.utility) or C.note
	end
	return (lane == 1 and C.offensive) or (lane == 2 and C.defensive) or (lane == 3 and C.utility) or C.note
end

local function ShowDragLabel(marker)
	dragLabel:ClearAllPoints()
	dragLabel:SetPoint("BOTTOM", marker, "TOP", 0, 2)
	dragLabel.text:SetText(ns.FormatTime(ShownTime(marker.entry) + Offset()))
	dragLabel:SetWidth(dragLabel.text:GetStringWidth() + 12)
	dragLabel:Show()
end

local function Marker_OnDragUpdate(marker)
	local cursorX = GetCursorPosition() / track:GetEffectiveScale()
	local t = (cursorX - marker.grab - track:GetLeft() + scrollX) / pps
	t = ns.Clamp(math.floor(t + 0.5), 0, ViewLength())
	if marker.own then
		-- Someone else's note: the row gets a time of the player's own, the note is untouched.
		if t ~= ShownTime(marker.entry) then
			ns.Notes.SetOwnTime(selectedTimeline, marker.entry, t)
			marker.moved = true
			PositionMarker(marker)
			if detail.ownTime then
				local own = ns.Notes.OwnTime(selectedTimeline, marker.entry)
				detail.ownTime:SetValue(own and ns.FormatTime(own + Offset()) or "")
			end
		end
	elseif t ~= marker.entry.time then
		marker.entry.time = t
		marker.moved = true
		PositionMarker(marker)
		if detail.time then detail.time:SetValue(ns.FormatTime(t + Offset())) end
	end
	ShowDragLabel(marker)
end

--------------------------------------------------------------------------------
-- A locked raid note (ns.Notes.Locked): everything can be looked at, nothing changed.
--

local function LockedText()
	return "Only the authors of this raid note can change and send it: "
		.. (selectedTimeline and ns.Notes.AuthorNames(selectedTimeline) or "?")
		.. ". To change it anyway, make a copy of your own (\"My own copy\"). Which of your own spells you are shown for a Defensive, Big defensive or Use CDs stays yours to choose: click the event."
end
local blockers = {}

--- Cover `widget` with a frame that takes the mouse while `locked`, so that nothing in
--- it can be clicked or typed into.
local function Block(widget, locked)
	local blocker = blockers[widget]
	if not blocker then
		if not locked then return end
		blocker = CreateFrame("Frame", nil, widget:GetParent())
		blocker:SetAllPoints(widget)
		blocker:EnableMouse(true)
		blocker:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("Locked", 1, 1, 1)
			GameTooltip:AddLine(LockedText(), 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		blocker:SetScript("OnLeave", GameTooltip_Hide)
		blockers[widget] = blocker
	end
	blocker:SetFrameLevel(widget:GetFrameLevel() + 60)
	blocker:SetShown(locked and widget:IsShown())
end

local function Marker_OnMouseDown(marker, button)
	if button ~= "LeftButton" then return end
	GameTooltip:Hide()
	Editor:SelectEntry(marker.entry, true)
	-- A note that is someone else's: selected to look at, not moved; a row of the player's
	-- own can be dragged to a time of their own.
	marker.own = OwnDrag(marker.entry)
	if ns.Notes.Locked(selectedTimeline) and not marker.own then return end
	marker.moved = false
	-- Keep the marker under the cursor where it was grabbed; its left edge is its time.
	local cursorX = GetCursorPosition() / track:GetEffectiveScale()
	marker.grab = ns.Clamp(cursorX - track:GetLeft() - (marker.left or 0), 0, OUTER)
	marker:SetFrameLevel(track:GetFrameLevel() + 20)
	marker:SetScript("OnUpdate", Marker_OnDragUpdate)
end

local function Marker_OnMouseUp(marker)
	marker:SetScript("OnUpdate", nil)
	dragLabel:Hide()
	if marker.moved then
		if not marker.own then ns.SortEntries(selectedTimeline) end
		Editor:Refresh()
	end
end

local function Marker_OnEnter(marker)
	if marker:GetScript("OnUpdate") then return end
	local _, name = ns.GetEntryDisplay(marker.entry)
	GameTooltip:SetOwner(marker, "ANCHOR_TOP")
	local entry = marker.entry
	local shown = ShownTime(entry)
	GameTooltip:AddLine(ns.FormatTime(shown + Offset()) .. "  " .. name, 1, 1, 1)
	if shown ~= entry.time then
		GameTooltip:AddLine("Your own time. The note says " .. ns.FormatTime(entry.time + Offset()) .. ".", 0.7, 0.7, 0.7)
	end
	if ns.Notes.IsOnMe(entry) then
		GameTooltip:AddLine("Cast on you", W.C.on[1], W.C.on[2], W.C.on[3])
	end
	if OwnDrag(entry) then
		GameTooltip:AddLine("Drag to set a time of your own: only you are reminded then", 0.7, 0.7, 0.7)
	elseif not ns.Notes.Locked(selectedTimeline) then
		GameTooltip:AddLine("Drag to change time", 0.7, 0.7, 0.7)
	end
	GameTooltip:Show()
end

local function GetMarker(index)
	local marker = markers[index]
	if not marker then
		marker = W.IconButton(track.clip, MARKER)
		marker.border = marker:CreateTexture(nil, "BACKGROUND")
		marker.border:SetPoint("TOPLEFT", -BORDER, BORDER)
		marker.border:SetPoint("BOTTOMRIGHT", BORDER, -BORDER)
		marker.tail = track.clip:CreateTexture(nil, "ARTWORK")
		marker.tail:SetColorTexture(W.C.accent[1], W.C.accent[2], W.C.accent[3], 0.45)
		marker:SetScript("OnMouseDown", Marker_OnMouseDown)
		marker:SetScript("OnMouseUp", Marker_OnMouseUp)
		marker:SetScript("OnEnter", Marker_OnEnter)
		marker:SetScript("OnLeave", GameTooltip_Hide)
		markers[index] = marker
	end
	marker:Show()
	return marker
end

local function GetTick(index)
	local tick = ticks[index]
	if not tick then
		tick = {
			line = track:CreateTexture(nil, "BORDER"),
			label = track:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"),
		}
		tick.line:SetColorTexture(1, 1, 1, 0.06)
		tick.line:SetWidth(1)
		ticks[index] = tick
	end
	tick.line:Show()
	tick.label:Show()
	return tick
end

local function CdMode()
	return ns.db.editor.cdRows == "player" and "player" or "stack"
end

--- The track's bands, top to bottom, and which band an entry belongs to. Normally a
--- band is a lane. With "per healer" the cooldown lane of a raid note is one band per
--- healer who has a cooldown in the note, and one for everybody else.
local function BuildBands()
	local tl = selectedTimeline
	local isNote = tl.kind == "note"
	local names = LaneNames()
	local list, byLane, byPlayer, others = {}, {}, {}, nil
	local function Add(band)
		band.rows, band.ends = 1, {}
		table.insert(list, band)
		return band
	end
	for _, lane in ipairs(LaneOrder()) do
		local collapsed = IsLaneCollapsed(lane)
		if lane == 1 and isNote and not collapsed and CdMode() == "player" then
			local has, other = {}, false
			for _, e in ipairs(tl.entries) do
				if LaneOf(e) == 1 then
					local p = e.who and ns.Notes.FindPlayer(tl, e.who)
					if p and p.role == "HEALER" then has[p] = true else other = true end
				end
			end
			for _, p in ipairs(tl.players or {}) do
				if has[p] then
					byPlayer[p] = Add({ lane = 1, label = ns.Notes.ShortName(p.name), class = p.class })
				end
			end
			if other or #list == 0 then
				others = Add({ lane = 1, label = #list == 0 and names[1] or "Others" })
			end
		else
			byLane[lane] = Add({ lane = lane, label = names[lane], header = true, collapsed = collapsed,
				title = isNote and lane == NOTE_SUPPORT and "External / Utility" or nil })
		end
	end
	return list, function(entry)
		local lane = LaneOf(entry)
		if byLane[lane] then return byLane[lane] end
		local p = entry.who and ns.Notes.FindPlayer(tl, entry.who)
		return p and byPlayer[p] or others or list[1]
	end
end

local function Band_OnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine(self.name, 1, 1, 1)
	GameTooltip:AddLine(self.collapsed and "Click to show this row" or "Click to collapse " .. self.laneName,
		W.C.muted[1], W.C.muted[2], W.C.muted[3])
	GameTooltip:Show()
end

--- Background and name of a band; placed by RefreshTrack, since bands change height.
--- Clicking the name collapses the lane to a thin strip, or opens it again.
local function GetBand(index)
	local band = track.bands[index]
	if not band then
		band = { bg = track:CreateTexture(nil, "BORDER") }
		band.bg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)
		local button = CreateFrame("Button", nil, track)
		button:SetSize(LANE_LABEL_W - 4, OUTER)
		local hl = button:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)
		button.bar = button:CreateTexture(nil, "ARTWORK")
		button.bar:SetPoint("TOPLEFT", 0, -2)
		button.bar:SetPoint("BOTTOMLEFT", 0, 2)
		button.bar:SetWidth(3)
		button.text = W.Label(button, "", "GameFontHighlightSmall")
		button.text:SetPoint("LEFT", 7, 0)
		button.text:SetPoint("RIGHT", -2, 0)
		button.text:SetJustifyH("LEFT")
		button.text:SetWordWrap(false)
		button:SetScript("OnClick", function(self) ToggleLane(self.lane) end)
		button:SetScript("OnEnter", Band_OnEnter)
		button:SetScript("OnLeave", GameTooltip_Hide)
		band.button = button
		track.bands[index] = band
	end
	band.bg:Show()
	band.button:Show()
	return band
end

--------------------------------------------------------------------------------
-- The boss's abilities, in a row of their own above the lanes (see ns.BossAbilities).
-- They only show what the plan is laid against: they cannot be moved or selected.
--

local BOSS_ICON = 18
local BOSS_OUTER = BOSS_ICON + 2 * BORDER
local BOSS_ROW_H = BOSS_OUTER + GAP
local bossMarks = {}
local bossRow -- background and name of the row, made when first needed
local bossState = { count = 0, rows = 0, collapsed = false, hidden = 0, shown = false, has = false }
local showHiddenBoss = false -- "Show hidden": hidden abilities are drawn dimmed, this session

--- Is the boss row on for this kind of timeline? Shown unless switched off, remembered
--- apart for raid notes and own timelines.
local function BossRowOn()
	local saved = ns.db.editor.bossRow
	if selectedTimeline.kind == "note" then return not (saved and saved.note == false) end
	return not (saved and saved.my == false)
end

--- The boss abilities to draw: none when the row is off, without the hidden ones unless
--- "Show hidden" is on (those get `dim`).
local function BossList()
	local all = ns.BossAbilities(selectedTimeline, ns.IsPhased(selectedTimeline) and selectedPhase or 1)
	bossState.has, bossState.shown, bossState.hidden = #all > 0, false, 0
	if #all == 0 or not BossRowOn() then return {} end
	bossState.shown = true
	local list = {}
	for _, a in ipairs(all) do
		local hidden = ns.BossAbilityHidden(selectedTimeline, a)
		if hidden then
			bossState.hidden = bossState.hidden + 1
			a.dim = hidden
		end
		if not hidden or showHiddenBoss then table.insert(list, a) end
	end
	return list
end

local function BossMark_OnClick(mark, button)
	if button ~= "RightButton" then return end
	local a = mark.ability
	if a.dim then
		ns.ShowBossAbility(selectedTimeline, a)
	else
		ns.HideBossAbility(selectedTimeline, a, IsShiftKeyDown() and "cast" or "spell")
	end
	GameTooltip:Hide()
	Editor:Refresh()
end

local function IsBossCollapsed()
	local collapsed = ns.db.editor.collapsed
	return collapsed ~= nil and collapsed.boss == true
end

local function BossMark_OnEnter(mark)
	local a = mark.ability
	GameTooltip:SetOwner(mark, "ANCHOR_TOP")
	-- The dungeon journal's text for the timeline's difficulty (the figures of Heroic or
	-- Mythic, also outside the raid); else the game's own description of the spell.
	local tl = selectedTimeline
	local text = tl and ns.JournalText(tl.encounterID, tl.difficultyID, a.spellID, a.name)
	if text then
		GameTooltip:SetText(a.name, 1, 1, 1)
		GameTooltip:AddLine(text, 1, 0.82, 0, true)
		GameTooltip:AddLine(ns.GetDifficulty(tl.difficultyID).name .. ", from the dungeon journal", W.C.muted[1], W.C.muted[2], W.C.muted[3])
	elseif GameTooltip.SetSpellByID then
		GameTooltip:SetSpellByID(a.spellID)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine((a.approx and "About " or "") .. ns.FormatTime(a.time + Offset()) .. "  " .. a.name, 0.949, 0.722, 0.294)
	GameTooltip:AddLine("Cast by " .. a.source, W.C.muted[1], W.C.muted[2], W.C.muted[3])
	if a.approx then
		GameTooltip:AddLine("The time moves with the phase changes of this boss.", W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
	end
	if a.dim then
		GameTooltip:AddLine(a.dim == "spell" and "Hidden: every cast of it." or "Hidden: this cast only.", 1, 0.4, 0.4)
		GameTooltip:AddLine("Right-click to show it again.", W.C.muted[1], W.C.muted[2], W.C.muted[3])
	else
		GameTooltip:AddLine("Right-click hides every cast of it. Shift + right-click hides this cast only.", W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
	end
	GameTooltip:Show()
end

--- Draws the boss row from `top` down and returns its height (0 when there is nothing).
local function DrawBoss(list, top)
	for _, mark in ipairs(bossMarks) do mark:Hide() end
	local row = bossRow
	if row then
		row.bg:Hide()
		row.button:Hide()
	end
	bossState.count, bossState.rows, bossState.collapsed = #list, 0, false
	-- Everything hidden: the row stays, so that the name is there to click.
	if #list == 0 and not (bossState.shown and bossState.hidden > 0) then return 0 end
	if not row then
		row = { bg = track:CreateTexture(nil, "BORDER") }
		row.bg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)
		local button = CreateFrame("Button", nil, track)
		local hl = button:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)
		local bar = button:CreateTexture(nil, "ARTWORK")
		bar:SetPoint("TOPLEFT", 0, -2)
		bar:SetPoint("BOTTOMLEFT", 0, 2)
		bar:SetWidth(3)
		bar:SetColorTexture(W.C.danger[1], W.C.danger[2], W.C.danger[3], 1)
		button.text = W.Label(button, "", "GameFontHighlightSmall")
		button.text:SetPoint("LEFT", 7, 0)
		button.text:SetPoint("RIGHT", -2, 0)
		button.text:SetJustifyH("LEFT")
		button.text:SetWordWrap(false)
		button.text:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
		button:SetScript("OnClick", function()
			ns.db.editor.collapsed = ns.db.editor.collapsed or {}
			ns.db.editor.collapsed.boss = not ns.db.editor.collapsed.boss or nil
			Editor:Refresh()
		end)
		button:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("Boss abilities", 1, 1, 1)
			GameTooltip:AddLine("When the boss casts what. Point at one to read what it does. Click to "
				.. (IsBossCollapsed() and "show this row." or "collapse this row."), W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
			GameTooltip:Show()
		end)
		button:SetScript("OnLeave", GameTooltip_Hide)
		row.button = button
		bossRow = row
	end
	local collapsed = IsBossCollapsed()
	local rows, ends = 1, {}
	for index, ability in ipairs(list) do
		local mark = bossMarks[index]
		if not mark then
			mark = W.IconButton(track.clip, BOSS_ICON)
			mark.border = mark:CreateTexture(nil, "BACKGROUND")
			mark.border:SetPoint("TOPLEFT", -BORDER, BORDER)
			mark.border:SetPoint("BOTTOMRIGHT", BORDER, -BORDER)
			mark.border:SetColorTexture(W.C.danger[1], W.C.danger[2], W.C.danger[3], 1)
			mark:SetScript("OnEnter", BossMark_OnEnter)
			mark:SetScript("OnLeave", GameTooltip_Hide)
			mark:RegisterForClicks("RightButtonUp")
			mark:SetScript("OnClick", BossMark_OnClick)
			bossMarks[index] = mark
		end
		mark.ability = ability
		mark:SetAlpha(ability.dim and 0.35 or 1)
		mark.icon:SetDesaturated(ability.dim and true or false)
		local width = collapsed and MINI_W or BOSS_ICON
		local x = ns.Clamp(ability.time * pps, 0, math.max(0, contentW - width - 2 * BORDER)) - scrollX
		local line = 1
		if not collapsed then
			-- Abilities whose icons would cover each other go on the next line, as in the lanes.
			local best
			for r = 1, MAX_ROWS do
				if not ends[r] or ends[r] + GAP <= x then
					best = r
					break
				end
				if not best or ends[r] < ends[best] then best = r end
			end
			line = best
			ends[line] = x + BOSS_OUTER
			if line > rows then rows = line end
		end
		mark.left, mark.line = x, line
		mark.icon:SetTexture(C_Spell.GetSpellTexture(ability.spellID) or TEXT_ICON)
		mark.icon:SetShown(not collapsed)
		mark:SetSize(width, collapsed and (COLLAPSED_H - GAP - 2 * BORDER) or BOSS_ICON)
		mark:ClearAllPoints()
		mark:SetPoint("TOPLEFT", track, "TOPLEFT", x + BORDER, top - (line - 1) * BOSS_ROW_H - BORDER)
		mark:Show()
	end
	local height = collapsed and COLLAPSED_H or rows * BOSS_ROW_H
	row.bg:ClearAllPoints()
	row.bg:SetPoint("TOPLEFT", 0, top)
	row.bg:SetPoint("TOPRIGHT", 0, top)
	row.bg:SetHeight(height - GAP)
	row.bg:Show()
	row.button.text:SetText((collapsed and "> " or "v ") .. "Boss")
	row.button:ClearAllPoints()
	row.button:SetPoint("TOPLEFT", track, "TOPLEFT", -LANE_LABEL_W, top)
	row.button:SetSize(LANE_LABEL_W - 4, math.min(height - GAP, OUTER))
	row.button:Show()
	bossState.rows, bossState.collapsed = collapsed and 0 or rows, collapsed
	return height
end

-- The windows where the raid takes the most damage, as bars under the boss row (red:
-- extreme, gold: large), as in the generated note's preview. Shown with the boss row.
local damageBars, damageBands, damageRow = {}, {}, nil
local damageTop -- where the damage row was drawn, for the bands under it
local DAMAGE_H = 12

local function DamageBar_OnEnter(bar)
	local w = bar.window
	GameTooltip:SetOwner(bar, "ANCHOR_TOP")
	GameTooltip:AddLine((w.level == "extreme" and "Extreme damage  " or "Large damage  ") .. "begins " .. (w.approx and "about " or "")
		.. ns.FormatTime(w.time + Offset()), 1, 1, 1)
	if #w.abilities > 0 then
		GameTooltip:AddLine((w.caused and "From: " or "The boss casts: ") .. table.concat(w.abilities, ", "), 0.949, 0.722, 0.294, true)
	end
	GameTooltip:AddLine(string.format("Damage the whole raid takes and cannot avoid: about %.1f health bars per player in four seconds (%.1f with nothing to soften it). Worth a %s.",
		w.bars or 0, w.raw or w.bars or 0, w.level == "extreme" and "Big defensive" or "Defensive"), W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
	if w.approx then
		GameTooltip:AddLine("The time moves with the phase changes of this boss.", W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
	end
	GameTooltip:Show()
end

--- Draws the damage row from `top` down and returns its height (0 when there is none).
local function DrawDamage(top)
	for _, bar in ipairs(damageBars) do bar:Hide() end
	for _, band in ipairs(damageBands) do band:Hide() end
	damageTop = nil
	if damageRow then
		damageRow.bg:Hide()
		damageRow.label:Hide()
	end
	local list = (selectedTimeline and BossRowOn())
		and ns.DamageWindows(selectedTimeline, ns.IsPhased(selectedTimeline) and selectedPhase or 1) or {}
	if #list == 0 then return 0 end
	if not damageRow then
		damageRow = { bg = track:CreateTexture(nil, "BORDER") }
		damageRow.bg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)
		damageRow.label = W.Label(track, "Damage", "GameFontHighlightSmall")
		damageRow.label:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
	end
	for index, w in ipairs(list) do
		local bar = damageBars[index]
		if not bar then
			bar = CreateFrame("Frame", nil, track.clip)
			bar.fill = bar:CreateTexture(nil, "ARTWORK")
			bar.fill:SetAllPoints()
			bar:EnableMouse(true)
			bar:SetScript("OnEnter", DamageBar_OnEnter)
			bar:SetScript("OnLeave", GameTooltip_Hide)
			damageBars[index] = bar
		end
		bar.window = w
		local colour = w.level == "extreme" and W.C.danger or W.C.gold
		bar.fill:SetColorTexture(colour[1], colour[2], colour[3], 0.85)
		bar:SetSize(math.max(4, (w.stop - w.time) * pps), DAMAGE_H - GAP - 2)
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", track, "TOPLEFT", w.time * pps - scrollX, top - 1)
		bar:Show()
	end
	damageRow.bg:ClearAllPoints()
	damageRow.bg:SetPoint("TOPLEFT", 0, top)
	damageRow.bg:SetPoint("TOPRIGHT", 0, top)
	damageRow.bg:SetHeight(DAMAGE_H - GAP)
	damageRow.bg:Show()
	damageRow.label:ClearAllPoints()
	damageRow.label:SetPoint("LEFT", track, "TOPLEFT", -LANE_LABEL_W + 7, top - (DAMAGE_H - GAP) / 2)
	damageRow.label:Show()
	Editor.damageBars, Editor.damageBands = damageBars, damageBands
	damageTop = top - DAMAGE_H
	return DAMAGE_H
end

--- The same windows as faint bands from the damage row down over every lane to `bottom`,
--- so it is plain which entries fall inside one. Behind the markers.
local function DrawDamageBands(bottom)
	if not damageTop then return end
	for index, bar in ipairs(damageBars) do
		if bar:IsShown() then
			local band = damageBands[index]
			if not band then
				band = track.clip:CreateTexture(nil, "BACKGROUND")
				damageBands[index] = band
			end
			local w = bar.window
			local colour = w.level == "extreme" and W.C.danger or W.C.gold
			band:SetColorTexture(colour[1], colour[2], colour[3], 0.13)
			band:ClearAllPoints()
			band:SetPoint("TOPLEFT", track, "TOPLEFT", w.time * pps - scrollX, damageTop)
			band:SetSize(math.max(4, (w.stop - w.time) * pps), math.max(1, damageTop - bottom))
			band:Show()
		end
	end
end

local function RefreshViewBar()
	local zoom = Zoom()
	viewBar.zoomLabel:SetText(zoom == 0 and "Fit" or (zoom .. " s"))
	viewBar.zoomOut:SetEnabled(zoom ~= ZOOMS[1])
	viewBar.zoomIn:SetEnabled(zoom ~= ZOOMS[#ZOOMS])
	local isNote = selectedTimeline.kind == "note"
	viewBar.rows:SetShown(isNote)
	viewBar.rows:SetText(CdMode() == "player" and "Rows: per healer" or "Rows: stacked")
	-- The boss row: on or off for this kind of timeline, and the abilities hidden from it.
	local left = isNote and viewBar.rows or viewBar.zoomOut
	viewBar.boss:SetShown(bossState.has)
	viewBar.boss:SetText(bossState.shown and "Boss: shown" or "Boss: hidden")
	viewBar.boss:ClearAllPoints()
	viewBar.boss:SetPoint("RIGHT", left, "LEFT", -10, 0)
	local hiddenShown = bossState.has and bossState.shown and bossState.hidden > 0
	viewBar.bossHidden:SetShown(hiddenShown)
	viewBar.bossHidden:SetText(showHiddenBoss and "Hide hidden" or ("Show hidden (" .. bossState.hidden .. ")"))
	-- The scroll strip fills what the buttons leave; its thumb is the part in view.
	local stripW = trackW - 106 - (isNote and 126 or 0) - (bossState.has and 106 or 0) - (hiddenShown and 120 or 0)
	local scrollable = contentW > trackW + 0.5
	viewBar.strip:SetShown(scrollable)
	viewBar.strip:SetWidth(stripW)
	if scrollable then
		local thumbW = math.max(24, stripW * trackW / contentW)
		viewBar.travel = stripW - thumbW
		viewBar.thumb:SetWidth(thumbW)
		viewBar.thumb:ClearAllPoints()
		viewBar.thumb:SetPoint("LEFT", viewBar.strip, "LEFT", viewBar.travel * scrollX / (contentW - trackW), 0)
	end
end

local function RefreshTrack()
	for _, m in ipairs(markers) do m:Hide() m.tail:Hide() end
	for _, t in ipairs(ticks) do t.line:Hide() t.label:Hide() end
	for _, b in ipairs(track.bands) do b.bg:Hide() b.button:Hide() end
	viewBar.frame:SetShown(selectedTimeline ~= nil)
	if not selectedTimeline then
		bossState.has, bossState.shown, bossState.hidden = false, false, 0
		DrawBoss({}, 0)
		DrawDamage(0)
		-- Nothing to draw, but the window still has its own height (after Restore too).
		track:SetHeight(RULER_H + LANES * ROW_H)
		Editor.FitWindow()
		return
	end

	UpdateScale()
	local entries = ViewEntries()
	if revealEntry then
		for _, entry in ipairs(entries) do
			if entry == revealEntry then
				local x = ShownTime(entry) * pps
				if x < scrollX then
					scrollX = x - TICK_PX
				elseif x + OUTER > scrollX + trackW then
					scrollX = x + OUTER + TICK_PX - trackW
				end
				scrollX = ns.Clamp(scrollX, 0, math.max(0, contentW - trackW))
			end
		end
		revealEntry = nil
	end

	-- Rows: entries whose markers would cover each other go on the next row of their
	-- band, up to MAX_ROWS; beyond that they share the row that is free soonest.
	local bands, bandOf = BuildBands()
	local rowOf, entryBand = {}, {}
	for index, entry in ipairs(entries) do
		local band = bandOf(entry)
		entryBand[index] = band
		if not band.collapsed then
			local x = MarkerLeft(entry, OUTER)
			local ends = band.ends
			local row
			for r = 1, MAX_ROWS do
				if not ends[r] or ends[r] + GAP <= x then
					row = r
					break
				end
				if not row or ends[r] < ends[row] then row = r end
			end
			ends[row] = x + OUTER
			rowOf[index] = row
			if row > band.rows then band.rows = row end
		end
	end

	-- Bands are as tall as their rows need; the window follows. The boss's abilities
	-- come first, where there are any for this boss.
	local y = -RULER_H
	y = y - DrawBoss(BossList(), y)
	y = y - DrawDamage(y)
	for index, band in ipairs(bands) do
		local height = band.collapsed and COLLAPSED_H or band.rows * ROW_H
		band.top = y
		local widgets = GetBand(index)
		widgets.bg:ClearAllPoints()
		widgets.bg:SetPoint("TOPLEFT", 0, y)
		widgets.bg:SetPoint("TOPRIGHT", 0, y)
		widgets.bg:SetHeight(height - GAP)
		local button = widgets.button
		button.lane = band.lane
		button.name = band.title or band.label
		button.laneName = band.header and "this row" or "the cooldown rows"
		button.collapsed = band.collapsed
		local laneColor = LaneColor(band.lane)
		button.bar:SetColorTexture(laneColor[1], laneColor[2], laneColor[3], 1)
		if band.header then
			button.text:SetText((band.collapsed and "> " or "v ") .. band.label)
			button.text:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
		elseif band.class then
			button.text:SetText(ns.ClassColored(band.class, band.label))
			button.text:SetTextColor(1, 1, 1)
		else
			button.text:SetText(band.label)
			button.text:SetTextColor(W.C.muted[1], W.C.muted[2], W.C.muted[3])
		end
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", track, "TOPLEFT", -LANE_LABEL_W, y)
		button:SetHeight(math.min(height - GAP, OUTER))
		y = y - height
	end
	shownBands = bands
	track:SetHeight(-y)
	DrawDamageBands(y)
	Editor.FitWindow()

	-- Grid: only the steps in view.
	local length = ViewLength()
	local step = TickStep()
	local i = 0
	-- The steps fall on whole steps of the clock that is shown.
	local offset = Offset()
	for t = math.floor((scrollX / pps + offset) / step) * step - offset, length, step do
		local x = TimeToX(t)
		if x > trackW + 0.5 then break end
		if x >= -0.5 then
			i = i + 1
			local tick = GetTick(i)
			tick.line:ClearAllPoints()
			tick.line:SetPoint("TOP", track, "TOPLEFT", x, -RULER_H)
			tick.line:SetPoint("BOTTOM", track, "BOTTOMLEFT", x, 0)
			tick.label:ClearAllPoints()
			tick.label:SetPoint("TOP", track, "TOPLEFT", x, -2)
			tick.label:SetText(ns.FormatTime(t + offset))
		end
	end

	for index, entry in ipairs(entries) do
		local band = entryBand[index]
		local marker = GetMarker(index)
		marker.entry = entry
		marker.lane = band.lane
		marker.band = band
		marker.row = rowOf[index] or 1
		marker.mini = band.collapsed
		marker.top = band.top - (marker.row - 1) * ROW_H
		local tag, plain = SetEntryIcon(marker.icon, entry)
		marker.icon:SetShown(not marker.mini)
		-- "Def" / "Big" / "CDs" on a call: in the middle of the plain tile, at the foot of
		-- a spell icon.
		if tag and not marker.tag then
			marker.tag = marker:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			local font = marker.tag:GetFont()
			if font then marker.tag:SetFont(font, 9, "OUTLINE") end
		end
		if marker.tag then
			marker.tag:SetShown(tag ~= nil and not marker.mini)
			if tag then
				marker.tag:SetText(tag)
				marker.tag:ClearAllPoints()
				marker.tag:SetPoint(plain and "CENTER" or "BOTTOM", marker, plain and "CENTER" or "BOTTOM", 0, plain and 0 or 1)
			end
		end
		if marker.mini then
			-- Collapsed lane: just a dash at the entry's time.
			marker:SetSize(MINI_W, COLLAPSED_H - GAP - 2 * BORDER)
		else
			marker:SetSize(MARKER, MARKER)
		end
		if entry == selectedEntry then
			marker.border:SetColorTexture(0.949, 0.722, 0.294, 1)
		else
			-- (An external somebody casts on this player stands out from the others'.)
			local laneColor = ns.Notes.IsOnMe(entry) and W.C.on or LaneColor(band.lane)
			marker.border:SetColorTexture(laneColor[1], laneColor[2], laneColor[3], 1)
		end
		marker:SetFrameLevel(track:GetFrameLevel() + (entry == selectedEntry and 10 or 2))
		PositionMarker(marker)
	end
	RefreshViewBar()
end

--- Scroll the track sideways (pixels of content from the left).
local function ScrollTo(x)
	x = ns.Clamp(x, 0, math.max(0, contentW - trackW))
	if x == scrollX then return end
	scrollX = x
	RefreshTrack()
end

function Editor.SetZoom(zoom)
	-- Keep the selected entry, or else the middle of the view, in the middle.
	local anchor = selectedEntry and selectedEntry.time or (scrollX + trackW / 2) / pps
	ns.db.editor.zoom = zoom ~= 0 and zoom or nil
	if not selectedTimeline then return end
	UpdateScale()
	scrollX = anchor * pps - trackW / 2
	Editor:Refresh()
end

--- One zoom step in (1) or out (-1).
function Editor.StepZoom(direction)
	for i, zoom in ipairs(ZOOMS) do
		if zoom == Zoom() then
			local nextZoom = ZOOMS[i + direction]
			if nextZoom then Editor.SetZoom(nextZoom) end
			return
		end
	end
	Editor.SetZoom(0)
end

--------------------------------------------------------------------------------
-- Entry list
--

local function GetListRow(index)
	local row = listRows[index]
	if not row then
		row = CreateFrame("Button", nil, listContent)
		row:SetSize(listW, LIST_ROW_H)
		row.bg = row:CreateTexture(nil, "BACKGROUND")
		row.bg:SetAllPoints()
		row.bg:SetColorTexture(W.C.selected[1], W.C.selected[2], W.C.selected[3], 1)
		local hl = row:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, 0.08)
		row.time = W.Label(row, "", "GameFontNormal")
		row.time:SetPoint("LEFT", 4, 0)
		row.time:SetWidth(40)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(18, 18)
		row.icon:SetPoint("LEFT", 46, 0)
		row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		-- On the right: what kind of entry it is and its warnings.
		row.info = W.Label(row, "", "GameFontDisableSmall")
		row.info:SetPoint("RIGHT", -6, 0)
		row.info:SetJustifyH("RIGHT")
		row.info:SetWidth(250)
		row.info:SetWordWrap(false)
		row.name = W.Label(row, "")
		row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
		row.name:SetPoint("RIGHT", row.info, "LEFT", -8, 0)
		row.name:SetWordWrap(false)
		row:SetScript("OnClick", function(self)
			Editor:SelectEntry(self.entry)
		end)
		listRows[index] = row
	end
	row:Show()
	return row
end

--- For the list: "Defensive - early 10 s, countdown 5 s"; raid notes name who it is for.
local function EntryInfo(entry)
	local early, warn = ns.EarlySeconds(entry), ns.WarnSeconds(entry)
	local parts = {}
	if early > 0 then table.insert(parts, "early " .. early .. " s") end
	if warn > 0 then table.insert(parts, "countdown " .. warn .. " s") end
	local first = EntryKindLabel(entry)
	if selectedTimeline.kind == "note" then first = ns.Notes.WhoLabel(entry) end
	return first .. " - " .. (#parts > 0 and table.concat(parts, ", ") or "no warning")
end

local function RefreshList()
	for _, r in ipairs(listRows) do r:Hide() end
	if not selectedTimeline then return end
	local entries = ViewEntries()
	listContent:SetWidth(listW)
	for index, entry in ipairs(entries) do
		local row = GetListRow(index)
		row.entry = entry
		row:SetWidth(listW)
		row.info:SetText(EntryInfo(entry))
		row:SetPoint("TOPLEFT", listContent, "TOPLEFT", 0, -(index - 1) * LIST_ROW_H)
		row.time:SetText(ns.FormatTime(entry.time + Offset()))
		SetEntryIcon(row.icon, entry)
		local _, name = ns.GetEntryDisplay(entry)
		row.name:SetText(name)
		if entry.kind == "text" and entry.color then
			row.name:SetTextColor(unpack(entry.color))
		else
			row.name:SetTextColor(1, 1, 1)
		end
		row.bg:SetShown(entry == selectedEntry)
	end
	listContent:SetHeight(math.max(1, #entries * LIST_ROW_H))
end

--------------------------------------------------------------------------------
-- Detail panel (selected entry)
--

-- Everything about the selected entry is edited here, and applies at once. What the
-- entry IS (which spell, item, cooldown...) is chosen in a picker window ("Change...").
local detailError, detailErrorEntry -- message under the warnings, for the entry it is about

local function DetailError(text)
	detailError, detailErrorEntry = text, selectedEntry
end

--- Seconds typed in a warning box, or nil.
local function Seconds(text, max)
	local n = tonumber(text)
	if not n or n < 1 then return nil end
	return ns.Clamp(math.floor(n + 0.5), 1, max)
end

local function SetEarly(entry, seconds)
	local countdown = ns.WarnSeconds(entry)
	if seconds and countdown > 0 and seconds <= countdown then
		DetailError("The early warning must come before the countdown (more than " .. countdown .. " s).")
	else
		entry.early = seconds
		DetailError(nil)
	end
	Editor:Refresh()
end

--- `seconds`: 0 = no countdown, nil = the default from the settings.
local function SetWarn(entry, seconds)
	local own = entry.warn
	entry.warn = nil
	local usual = ns.WarnSeconds(entry) -- from the Cooldowns tab
	entry.warn = own
	local countdown = seconds or usual
	if entry.early and countdown > 0 and entry.early <= countdown then
		DetailError("The countdown must be shorter than the early warning (less than " .. entry.early .. " s).")
	else
		entry.warn = seconds
		DetailError(nil)
	end
	Editor:Refresh()
end

local function RefreshDetail()
	local entry = selectedEntry
	detail.frame:SetShown(entry ~= nil)
	detail.none:SetShown(selectedTimeline ~= nil and entry == nil)
	Block(detail.frame, ns.Notes.Locked(selectedTimeline))
	if not entry then return end
	local isNote = selectedTimeline.kind == "note"
	local ownSpell = not isNote and entry.kind == "spell"
	local auto = entry.auto == true
	local isDef = not isNote and ns.IsDefensive(entry)

	local _, name = ns.GetEntryDisplay(entry)
	SetEntryIcon(detail.icon, entry)
	detail.name:SetText(name)
	local kindText = EntryKindLabel(entry)
	if isNote then
		kindText = kindText .. " - for " .. ns.Notes.WhoLabel(entry)
	end
	detail.kind:SetText(kindText)

	-- Rows are stacked top to bottom; a hidden row takes no room.
	local y = -36
	local function Row(widget, shown, height, gap)
		widget:SetShown(shown)
		if not shown then return end
		y = y - (gap or 10)
		widget:ClearAllPoints()
		widget:SetPoint("TOPLEFT", detail.frame, "TOPLEFT", 0, y)
		y = y - height
	end

	-- A defensive has its list of spells below instead of one spell to change.
	Row(detail.change, not isDef, 20, 10)
	-- Which row of the track a spell belongs to. An automatic entry is not on the track.
	Row(detail.roleRow, ownSpell and not auto, 22)
	if ownSpell then
		local tab = ns.EntryDialog.TabOf(entry)
		for key, button in pairs(detail.roles) do
			button:SetSelected(key == tab)
			-- A defensive without a spell cannot become a spell entry of another kind.
			button:SetEnabled(key == "def" or entry.spellID ~= nil)
		end
	end
	-- Only offensive spells can be tracked automatically.
	Row(detail.defRow, isDef, 92, 12)
	if isDef then
		local list = ns.Defensives(entry)
		for i, slot in ipairs(detail.slots) do
			local id = list[i]
			slot.spellID = id
			slot.icon:SetShown(id ~= nil)
			slot.plus:SetShown(id == nil)
			if id then slot.icon:SetTexture((ns.DefDisplay(id))) end
			slot:SetAlpha(i <= #list + 1 and 1 or 0.4)
		end
	end

	-- A raid note's Defensive / Big defensive / Use CDs that applies to this player: their
	-- own order for this one event (never sent). It stays open in a locked note.
	local event = isNote and entry.kind == "event" and ns.Notes.GetEvent(entry.event)
	local mine = event and event.category and not event.fixed -- (Healthstone / Health potion: no choice)
		and ns.Notes.AppliesTo(entry, ns.PlayerName(), ns.Notes.MyRole()) and event.category or nil
	Row(detail.mineRow, mine ~= nil, 104, 12)
	if mine then
		detail.mineRow:SetFrameLevel(detail.frame:GetFrameLevel() + 70) -- above the lock's cover
		local own = ns.Notes.OwnOrder(selectedTimeline, entry) or {}
		for i, slot in ipairs(detail.mineSlots) do
			local id = own[i]
			slot.spellID = id
			slot.icon:SetShown(id ~= nil)
			slot.plus:SetShown(id == nil)
			if id then slot.icon:SetTexture((ns.DefDisplay(id))) end
			slot:SetAlpha(i <= #own + 1 and 1 or 0.4)
		end
		local usual = ns.DefOrder(mine)
		detail.mineLabel:SetText(mine == "offensive" and "Your cooldown for this Use CDs:" or "Your defensive for this event:")
		detail.mineHint:SetText(#own > 0 and "These first, then your usual order (the Cooldowns tab). Right-click takes one away."
			or (#usual > 0 and ("Nothing chosen here: your usual order, first " .. (select(2, ns.DefDisplay(usual[1])) or "?")
				.. " (the Cooldowns tab).")
			or "Nothing chosen and nothing on the Cooldowns tab: you are shown the text."))
	end

	-- A row of a raid note that applies to this player: a time of their own for it (never
	-- sent with the note). It stays open in a locked note.
	local ownRow = isNote and ns.Notes.IsMine(entry)
	Row(detail.ownTimeRow, ownRow, 62, 12)
	if ownRow then
		detail.ownTimeRow:SetFrameLevel(detail.frame:GetFrameLevel() + 70) -- above the lock's cover
		local own = ns.Notes.OwnTime(selectedTimeline, entry)
		detail.ownTime:SetValue(own and ns.FormatTime(own + Offset()) or "")
		detail.ownTimeReset:SetEnabled(own ~= nil)
		detail.ownTimeHint:SetText((own and ("The note says " .. ns.FormatTime(entry.time + Offset()) .. ". ") or "Empty: the note's time. ")
			.. (entry.kind == "cd" and "Only you are reminded at your time; the note's authors are told at the next ready check."
				or "Only you see it: it is never sent."))
	end

	Row(detail.timeRow, not auto, 22, 12)
	if not auto then detail.time:SetValue(ns.FormatTime(entry.time + Offset())) end
	Row(detail.autoInfo, auto, 54, 12)
	if auto then
		detail.autoInfo:SetText("No fixed time: you are reminded each time it is ready.\n" .. ns.Tracker.Describe(entry.spellID))
	end

	Row(detail.earlyRow, true, 20, 14)
	detail.earlyCheck:Refresh()
	detail.earlyBox:SetValue(tostring(entry.early or 10))
	detail.earlyBox:SetShown(entry.early ~= nil)
	detail.earlyHint:SetShown(entry.early ~= nil)
	Row(detail.warnRow, true, 20, 6)
	detail.warnCheck:Refresh()
	detail.warnBox:SetValue((entry.warn and entry.warn > 0) and tostring(entry.warn) or "")
	detail.warnBox:SetShown(entry.warn ~= 0)
	detail.warnHint:SetShown(entry.warn ~= 0)
	detail.warnHint:SetText("s, empty: default")
	local hasError = detailError ~= nil and detailErrorEntry == entry
	Row(detail.error, hasError, 28, 6)
	if hasError then detail.error:SetText(detailError) end

	Row(detail.soundRow, true, 22, 14)
	detail.sound:Refresh()
	-- Own spells and items can have a voice and a phrase of their own.
	local ownVoice = not isNote and (entry.kind == "spell" or entry.kind == "item")
	Row(detail.voiceRow, ownVoice, 22, 8)
	Row(detail.phraseRow, ownVoice, 22, 6)
	if ownVoice then
		detail.voice:Refresh()
		detail.phrase:Refresh()
	end

	local hasText = entry.kind ~= "cd" and not isDef
	Row(detail.textRow, hasText, 44, 12)
	if entry.kind == "text" then
		detail.textLabel:SetText("Text to show:")
		detail.text:SetValue(entry.text or "")
	elseif entry.kind == "event" then
		detail.textLabel:SetText("Custom text (optional):")
		detail.text:SetValue(entry.text or "")
	else
		detail.textLabel:SetText("Custom display text (optional):")
		detail.text:SetValue(entry.label or "")
	end
	Row(detail.color, entry.kind == "text", 20, 10)
	if entry.kind == "text" then detail.color:Refresh() end

	-- An automatic entry stays quiet while a use planned by hand is close, and shows this.
	Row(detail.holdRow, auto, 60, 12)
	if auto then
		detail.hold:SetValue((entry.holdText and entry.holdText ~= "") and entry.holdText
			or ns.Tracker.DefaultHoldText(entry.spellID))
	end

	Row(detail.remove, true, 22, 18)
	detail.remove:SetText(auto and "Stop tracking" or "Remove")
end

local function BuildDetail(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(DETAIL_W, 520)
	detail.frame = f
	local function RowFrame(height)
		local row = CreateFrame("Frame", nil, f)
		row:SetSize(DETAIL_W, height)
		return row
	end
	local function Tip(widget, title, body)
		widget:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(title, 1, 1, 1)
			GameTooltip:AddLine(body, 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		widget:HookScript("OnLeave", GameTooltip_Hide)
	end

	detail.icon = f:CreateTexture(nil, "ARTWORK")
	detail.icon:SetSize(36, 36)
	detail.icon:SetPoint("TOPLEFT", 0, 0)
	detail.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	detail.name = W.Label(f, "", "GameFontHighlightLarge")
	detail.name:SetPoint("TOPLEFT", detail.icon, "TOPRIGHT", 8, -2)
	detail.name:SetWidth(DETAIL_W - 44)
	detail.name:SetWordWrap(false)
	detail.kind = W.Label(f, "", "GameFontDisableSmall")
	detail.kind:SetPoint("TOPLEFT", detail.name, "BOTTOMLEFT", 0, -2)
	detail.kind:SetWidth(DETAIL_W - 44)
	detail.kind:SetWordWrap(false)
	-- Opens the picker window: another spell, item or text, or for a raid note another
	-- cooldown, event or target.
	detail.change = W.Button(f, "Change...", 90, 20, function()
		if not selectedEntry then return end
		if selectedTimeline.kind == "note" then
			ns.NoteDialog:Open(selectedTimeline, selectedEntry.kind, selectedEntry)
		else
			ns.EntryDialog:Open(selectedTimeline, nil, selectedEntry)
		end
	end)
	Tip(detail.change, "Change", "Choose another spell, item or text for this event. For a raid note: another cooldown, event or who it is for.")

	-- Own spells: which row of the track it belongs to.
	detail.roleRow = RowFrame(22)
	detail.roles = {}
	local roleW = math.floor((DETAIL_W - 8) / 3)
	for i, key in ipairs({ "off", "def", "item" }) do
		local info = ns.EntryDialog.TABS[key]
		local button = W.Button(detail.roleRow, info.label, roleW, 22, function()
			if not selectedEntry then return end
			selectedEntry.role = ns.EntryDialog.RoleOf(key)
			if key ~= "def" then selectedEntry.alts = nil end
			Editor:Refresh()
		end)
		button:SetPoint("LEFT", (i - 1) * (roleW + 4), 0)
		Tip(button, info.label, info.help)
		detail.roles[key] = button
	end

	-- A defensive: up to three spells in order of preference. In the fight the first one
	-- that is ready is shown.
	detail.defRow = RowFrame(92)
	local defLabel = W.Label(detail.defRow, "Use the first one that is ready:")
	defLabel:SetPoint("TOPLEFT")
	detail.slots = {}
	for i = 1, ns.MAX_DEFENSIVES do
		local number = W.Label(detail.defRow, tostring(i), "GameFontNormal")
		number:SetPoint("TOPLEFT", (i - 1) * 62, -30)
		local slot = W.IconButton(detail.defRow, 32)
		slot:SetPoint("TOPLEFT", (i - 1) * 62 + 14, -22)
		W.Fill(slot, W.C.field)
		W.Border(slot)
		slot.plus = W.Label(slot, "+", "GameFontDisableLarge")
		slot.plus:SetPoint("CENTER")
		slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		slot:SetScript("OnClick", function(self, button)
			local entry = selectedEntry
			if not entry then return end
			GameTooltip:Hide()
			if button == "RightButton" then
				if not self.spellID then return end
				local list = ns.Defensives(entry)
				table.remove(list, i)
				ns.SetDefensives(entry, list)
				Editor:Refresh()
			else
				ns.EntryDialog:Open(selectedTimeline, "def", entry, nil, i)
			end
		end)
		slot:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			if self.spellID then
				GameTooltip:AddLine(select(2, ns.DefDisplay(self.spellID)), 1, 1, 1)
				GameTooltip:AddLine("Click to choose another, right-click to remove", 0.7, 0.7, 0.7)
			else
				GameTooltip:AddLine("Choose defensive " .. i, 1, 1, 1)
			end
			GameTooltip:Show()
		end)
		slot:SetScript("OnLeave", GameTooltip_Hide)
		detail.slots[i] = slot
	end
	-- A raid note's Defensive / Big defensive / Use CDs: this player's own order for the
	-- one event (ns.Notes.OwnOrder), in place of their usual order (CD priority).
	detail.mineRow = RowFrame(104)
	detail.mineLabel = W.Label(detail.mineRow, "")
	detail.mineLabel:SetPoint("TOPLEFT")
	detail.mineSlots = {}
	for i = 1, ns.MAX_DEFENSIVES do
		local number = W.Label(detail.mineRow, tostring(i), "GameFontNormal")
		number:SetPoint("TOPLEFT", (i - 1) * 62, -30)
		local slot = W.IconButton(detail.mineRow, 32)
		slot:SetPoint("TOPLEFT", (i - 1) * 62 + 14, -22)
		W.Fill(slot, W.C.field)
		W.Border(slot)
		slot.plus = W.Label(slot, "+", "GameFontDisableLarge")
		slot.plus:SetPoint("CENTER")
		slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		slot:SetScript("OnClick", function(self, button)
			local entry, note = selectedEntry, selectedTimeline
			local event = entry and ns.Notes.GetEvent(entry.event)
			if not event or not event.category then return end
			GameTooltip:Hide()
			local own = {}
			for _, id in ipairs(ns.Notes.OwnOrder(note, entry) or {}) do table.insert(own, id) end
			local function Save()
				ns.Notes.SetChoice(note, entry, #own > 0 and own or nil)
				Editor:Refresh()
			end
			if button == "RightButton" then
				if own[i] then
					table.remove(own, i)
					Save()
				end
				return
			end
			MenuUtil.CreateContextMenu(self, function(_, root)
				ns.Choices.Menu(root, event.category, event.category ~= "offensive", function(id)
					for _, other in ipairs(own) do
						if other == id then return true end
					end
					return false
				end, function(id)
					own[math.min(i, #own + 1)] = id
					Save()
				end)
			end)
		end)
		slot:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			if self.spellID then
				GameTooltip:AddLine(select(2, ns.DefDisplay(self.spellID)), 1, 1, 1)
				GameTooltip:AddLine("Click to choose another, right-click to take it away", 0.7, 0.7, 0.7)
			else
				GameTooltip:AddLine("Choose a spell for this event only", 1, 1, 1)
				GameTooltip:AddLine("Yours alone: it is never sent, and it is kept when an updated note arrives.", 0.7, 0.7, 0.7, true)
			end
			GameTooltip:Show()
		end)
		slot:SetScript("OnLeave", GameTooltip_Hide)
		detail.mineSlots[i] = slot
	end
	detail.mineHint = W.Label(detail.mineRow, "", "GameFontDisableSmall")
	detail.mineHint:SetPoint("TOPLEFT", 0, -62)
	detail.mineHint:SetWidth(DETAIL_W)
	detail.mineHint:SetJustifyH("LEFT")

	local defHint = W.Label(detail.defRow, "If none is ready you are told \"" .. ns.NO_DEFENSIVE_TEXT .. "\".", "GameFontDisableSmall")
	defHint:SetPoint("TOPLEFT", 0, -64)
	defHint:SetWidth(DETAIL_W)

	detail.ownTimeRow = RowFrame(62)
	local ownTimeLabel = W.Label(detail.ownTimeRow, "Your own time (m:ss):")
	ownTimeLabel:SetPoint("TOPLEFT", 0, -4)
	detail.ownTime = W.EditBox(detail.ownTimeRow, 60, function(text)
		if selectedEntry and selectedTimeline then
			local t = ns.ParseTime(text)
			ns.Notes.SetOwnTime(selectedTimeline, selectedEntry, t and ns.Clamp(t - Offset(), 0, ViewLength()) or nil)
		end
		Editor:Refresh()
	end)
	detail.ownTime:SetPoint("LEFT", ownTimeLabel, "RIGHT", 12, 0)
	detail.ownTimeReset = W.Button(detail.ownTimeRow, "Reset", 60, 22, function()
		if selectedEntry and selectedTimeline then ns.Notes.SetOwnTime(selectedTimeline, selectedEntry, nil) end
		Editor:Refresh()
	end)
	detail.ownTimeReset:SetPoint("LEFT", detail.ownTime, "RIGHT", 8, 0)
	detail.ownTimeHint = W.Label(detail.ownTimeRow, "", "GameFontDisableSmall")
	detail.ownTimeHint:SetPoint("TOPLEFT", 0, -30)
	detail.ownTimeHint:SetWidth(DETAIL_W)
	detail.ownTimeHint:SetJustifyH("LEFT")
	Tip(detail.ownTime, "Your own time", "When YOU want to be reminded of this row, if the note has it a little off for how you play. It changes nothing in the note and is kept when the note is updated, until its author moves the row. A call (Defensive, Use CDs, a text) is yours alone. A cooldown planned for you matters to the plan: the note's authors are told of your time at the next ready check and can take it into the note or keep theirs.")
	Tip(detail.ownTimeReset, "Reset", "Takes your own time away: you are reminded at the note's time again.")

	detail.timeRow = RowFrame(22)
	local timeLabel = W.Label(detail.timeRow, "Time (m:ss):")
	timeLabel:SetPoint("LEFT")
	detail.time = W.EditBox(detail.timeRow, 60, function(text)
		local t = ns.ParseTime(text)
		if t and selectedEntry then
			selectedEntry.time = ns.Clamp(t - Offset(), 0, ViewLength())
			ns.SortEntries(selectedTimeline)
		end
		Editor:Refresh()
	end)
	detail.time:SetPoint("LEFT", timeLabel, "RIGHT", 12, 0)
	local dragHint = W.Label(detail.timeRow, "or drag the icon", "GameFontDisableSmall")
	dragHint:SetPoint("LEFT", detail.time, "RIGHT", 10, 0)

	detail.autoInfo = W.Label(f, "", "GameFontDisableSmall")
	detail.autoInfo:SetWidth(DETAIL_W)
	detail.autoInfo:SetJustifyV("TOP")
	detail.autoInfo:SetHeight(54)

	-- Two warnings, each with its own checkbox and seconds before the time.
	detail.earlyRow = RowFrame(20)
	detail.earlyCheck = W.Checkbox(detail.earlyRow, "Early warning", function()
		return selectedEntry ~= nil and selectedEntry.early ~= nil
	end, function(on)
		if not selectedEntry then return end
		local seconds
		if on then
			seconds = math.min(ns.MAX_EARLY, math.max(10, ns.WarnSeconds(selectedEntry) + 5))
		end
		SetEarly(selectedEntry, seconds)
	end)
	detail.earlyCheck:SetPoint("LEFT")
	Tip(detail.earlyCheck, "Early warning", "A heads-up well before the time: the name is shown and spoken as \"Name in 10\".")
	detail.earlyBox = W.EditBox(detail.earlyRow, 40, function(text)
		local seconds = Seconds(text, ns.MAX_EARLY)
		if selectedEntry and seconds then SetEarly(selectedEntry, seconds) else Editor:Refresh() end
	end)
	detail.earlyBox:SetPoint("LEFT", 124, 0)
	detail.earlyHint = W.Label(detail.earlyRow, "s before", "GameFontDisableSmall")
	detail.earlyHint:SetPoint("LEFT", detail.earlyBox, "RIGHT", 6, 0)

	detail.warnRow = RowFrame(20)
	detail.warnCheck = W.Checkbox(detail.warnRow, "Countdown", function()
		return selectedEntry ~= nil and selectedEntry.warn ~= 0
	end, function(on)
		if not selectedEntry then return end
		if on then SetWarn(selectedEntry, nil) else SetWarn(selectedEntry, 0) end
	end)
	detail.warnCheck:SetPoint("LEFT")
	Tip(detail.warnCheck, "Countdown", "The last seconds before the time are counted down on screen and spoken. With the box empty it is as long as the spell's settings on the Cooldowns tab say (its own, or Default).")
	detail.warnBox = W.EditBox(detail.warnRow, 40, function(text)
		if not selectedEntry then return end
		if text == "" then
			SetWarn(selectedEntry, nil)
		else
			local seconds = Seconds(text, ns.MAX_WARN)
			if seconds then SetWarn(selectedEntry, seconds) else Editor:Refresh() end
		end
	end)
	detail.warnBox:SetPoint("LEFT", 124, 0)
	detail.warnHint = W.Label(detail.warnRow, "", "GameFontDisableSmall")
	detail.warnHint:SetPoint("LEFT", detail.warnBox, "RIGHT", 6, 0)

	detail.error = W.Label(f, "", "GameFontRedSmall")
	detail.error:SetWidth(DETAIL_W)
	detail.error:SetJustifyV("TOP")
	detail.error:SetHeight(28)

	detail.soundRow = RowFrame(22)
	local soundLabel = W.Label(detail.soundRow, "Sound at 0:")
	soundLabel:SetPoint("LEFT")
	detail.sound = W.MenuButton(detail.soundRow, 170, function()
		return selectedEntry and ns.GetSoundName(selectedEntry.sound) or ""
	end, function(_, root)
		local function isSel(key) return selectedEntry.sound == key end
		local function set(key)
			selectedEntry.sound = key
			ns.PlaySoundKey(key)
			detail.sound:Refresh()
		end
		root:CreateRadio("Default (as on the Cooldowns tab)", function() return selectedEntry.sound == nil end,
			function() selectedEntry.sound = nil detail.sound:Refresh() end)
		for _, sound in ipairs(ns.GetSounds()) do
			root:CreateRadio(sound.name, isSel, set, sound.key)
		end
	end)
	detail.sound:SetPoint("LEFT", soundLabel, "RIGHT", 10, 0)

	detail.voiceRow = RowFrame(22)
	local voiceLabel = W.Label(detail.voiceRow, "Voice:")
	voiceLabel:SetPoint("LEFT")
	local function VoiceText(key)
		if key == "tts" then return "Text-to-speech" end
		return ns.Voice.GetRecordedVoiceName(key)
	end
	detail.voice = W.MenuButton(detail.voiceRow, 170, function()
		local entry = selectedEntry
		if not entry then return "" end
		return entry.voice and VoiceText(entry.voice) or "Default"
	end, function(_, root)
		local function isSel(key) return selectedEntry.voice == key end
		local function set(key)
			selectedEntry.voice = key
			detail.voice:Refresh()
			ns.Voice.OnFire(selectedEntry) -- hear it
		end
		root:CreateRadio("Default (Preferences, Audio)", function() return selectedEntry.voice == nil end, function()
			selectedEntry.voice = nil
			detail.voice:Refresh()
		end)
		for _, voice in ipairs(ns.Voice.GetRecordedVoices()) do
			root:CreateRadio(voice.name .. " (" .. voice.gender .. ")", isSel, set, voice.id)
		end
		root:CreateRadio("Text-to-speech", isSel, set, "tts")
	end)
	detail.voice:SetPoint("LEFT", 84, 0)

	detail.phraseRow = RowFrame(22)
	local phraseLabel = W.Label(detail.phraseRow, "Says:")
	phraseLabel:SetPoint("LEFT")
	detail.phrase = W.MenuButton(detail.phraseRow, 170, function()
		local entry = selectedEntry
		if not entry then return "" end
		local _, name = ns.GetEntryDisplay(entry)
		local prefix = ns.Voice.PrefixFor(entry)
		return (prefix == "cast" and "Cast " or prefix == "use" and "Use " or "") .. name
	end, function(_, root)
		local function isSel(key) return selectedEntry.phrase == key end
		local function set(key)
			selectedEntry.phrase = key
			detail.phrase:Refresh()
			ns.Voice.OnFire(selectedEntry) -- hear it
		end
		root:CreateRadio("Default (Preferences, Audio)", function() return selectedEntry.phrase == nil end, function()
			selectedEntry.phrase = nil
			detail.phrase:Refresh()
		end)
		for _, phrase in ipairs(ns.Voice.PHRASES) do
			if phrase.key ~= "auto" then root:CreateRadio(phrase.name, isSel, set, phrase.key) end
		end
	end)
	detail.phrase:SetPoint("LEFT", 84, 0)

	detail.textRow = RowFrame(44)
	detail.textLabel = W.Label(detail.textRow, "")
	detail.textLabel:SetPoint("TOPLEFT")
	detail.text = W.EditBox(detail.textRow, DETAIL_W - 4, function(text)
		if not selectedEntry then return end
		if selectedEntry.kind == "text" then
			if text ~= "" then selectedEntry.text = text end
		elseif selectedEntry.kind == "event" then
			selectedEntry.text = (text ~= "") and text or nil
		else
			selectedEntry.label = (text ~= "") and text or nil
		end
		Editor:Refresh()
	end)
	detail.text:SetPoint("TOPLEFT", 2, -20)

	detail.color = W.ColorSwatch(f, "Text color", function()
		-- Called once while building, before any entry is selected.
		if not selectedEntry or selectedEntry.kind ~= "text" then return nil end
		selectedEntry.color = selectedEntry.color or { 1, 1, 1 }
		return selectedEntry.color
	end, function()
		RefreshList()
	end)


	detail.holdRow = RowFrame(60)
	local holdLabel = W.Label(detail.holdRow, "Shown instead while it is saved for a\nuse planned at a fixed time:", "GameFontHighlightSmall")
	holdLabel:SetPoint("TOPLEFT")
	holdLabel:SetWidth(DETAIL_W)
	detail.hold = W.EditBox(detail.holdRow, DETAIL_W - 4, function(text)
		local entry = selectedEntry
		if not entry or not entry.auto then return end
		entry.holdText = (text ~= "" and text ~= ns.Tracker.DefaultHoldText(entry.spellID)) and text or nil
		Editor:Refresh()
	end)
	detail.hold:SetPoint("TOPLEFT", 2, -36)

	detail.remove = W.Button(f, "Remove", 110, 22, function()
		local entry = selectedEntry
		if not entry then return end
		selectedEntry = nil
		if entry.auto then
			ns.Tracker.Remove(entry.spellID)
		else
			ns.RemoveEntry(selectedTimeline, entry)
		end
		Editor:Refresh()
	end, "danger")

	detail.none = W.Label(parent, "Select an event in the list or on the timeline to edit it here, or add one with the buttons under the timeline.", "GameFontDisable")
	detail.none:SetWidth(DETAIL_W)
	return f
end

--------------------------------------------------------------------------------
-- Header (selected timeline)
--

--------------------------------------------------------------------------------
-- Phase tabs (raid timelines and notes)
--

local PHASE_TABS_W = 380

local function RefreshPhaseBar()
	local tl = selectedTimeline
	local phased = tl and ns.IsPhased(tl)
	phaseBar.frame:SetShown(phased and true or false)
	if not phased then return end
	local phases = ns.GetPhases(tl)
	if selectedPhase > #phases then selectedPhase = #phases end
	local width = math.min(110, math.floor(PHASE_TABS_W / #phases))
	for i, tab in ipairs(phaseBar.tabs) do
		local p = phases[i]
		if p then
			tab:SetWidth(width)
			tab:ClearAllPoints()
			tab:SetPoint("LEFT", phaseBar.frame, "LEFT", (i - 1) * width, 0)
			tab:SetText(i .. " " .. p.name)
			tab:SetSelected(i == selectedPhase)
			tab:Show()
		else
			tab:Hide()
		end
	end
	phaseBar.add:ClearAllPoints()
	phaseBar.add:SetPoint("LEFT", phaseBar.frame, "LEFT", #phases * width + 4, 0)
	phaseBar.add:SetEnabled(#phases < ns.MAX_PHASES)
	phaseBar.name:SetValue(phases[selectedPhase].name)
	phaseBar.remove:SetEnabled(#phases > 1)
end

local function Phase_OnEnter(tab)
	local tl = selectedTimeline
	local p = tl and ns.GetPhases(tl)[tab.index]
	if not p then return end
	GameTooltip:SetOwner(tab, "ANCHOR_TOP")
	GameTooltip:AddLine(p.name, 1, 1, 1)
	GameTooltip:AddLine("Expected start " .. ns.FormatTime(ns.PhaseStart(tl, tab.index))
		.. ", length " .. ns.FormatTime(p.length), 0.8, 0.8, 0.8)
	GameTooltip:AddLine("Times in this tab count from the start of the phase. In the fight, BigWigs or DBM "
		.. "starts the next phase; without them the expected start is used. A phase on a timer starts by the fight's clock.", 0.7, 0.7, 0.7, true)
	GameTooltip:Show()
end

StaticPopupDialogs["CRITREMINDER_DELETE_PHASE"] = {
	text = "Remove phase \"%s\" and its events?",
	button1 = "Remove",
	button2 = "Cancel",
	OnAccept = function(_, timeline)
		ns.RemovePhase(timeline, selectedPhase)
		selectedEntry = nil
		Editor:Refresh()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

local function BuildPhaseBar(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetPoint("TOPLEFT", 12, -76)
	f:SetSize(trackW + LANE_LABEL_W, 22)
	phaseBar.frame = f
	phaseBar.tabs = {}
	for i = 1, ns.MAX_PHASES do
		local tab = W.Button(f, "", 100, 22, function(self)
			selectedPhase = self.index
			selectedEntry = nil
			scrollX = 0
			Editor:Refresh()
		end)
		tab.index = i
		tab:SetScript("OnEnter", Phase_OnEnter)
		tab:SetScript("OnLeave", GameTooltip_Hide)
		phaseBar.tabs[i] = tab
	end
	phaseBar.add = W.Button(f, "+", 24, 22, function()
		local index = ns.AddPhase(selectedTimeline, selectedPhase)
		if index then
			selectedPhase, selectedEntry = index, nil
			Editor:Refresh()
		end
	end)
	phaseBar.remove = W.Button(f, "Remove", 70, 22, function()
		local p = ns.GetPhases(selectedTimeline)[selectedPhase]
		StaticPopup_Show("CRITREMINDER_DELETE_PHASE", p.name, nil, selectedTimeline)
	end, "danger")
	phaseBar.remove:SetPoint("RIGHT", f, "RIGHT", 0, 0)
	phaseBar.name = W.EditBox(f, 100, function(text)
		if text ~= "" and selectedTimeline then
			ns.GetPhases(selectedTimeline)[selectedPhase].name = text
		end
		Editor:Refresh()
	end)
	phaseBar.name:SetPoint("RIGHT", phaseBar.remove, "LEFT", -8, 0)
end

local function RefreshHeader()
	local tl = selectedTimeline
	timelinesPanel.right:SetShown(tl ~= nil)
	emptyHint:SetShown(tl == nil)
	if not tl then return end
	local isRaid = tl.kind == "raid" or tl.kind == "note"
	local kindText = ns.KIND_LABELS[tl.kind]
	if isRaid then
		local boss = ns.GetBoss(tl.encounterID)
		kindText = kindText .. " - " .. (boss and boss.name or "?")
		if tl.kind == "note" and tl.author and tl.author ~= ns.PlayerName() then
			kindText = kindText .. "  |cff888888(from " .. tl.author .. ")|r"
		end
	end
	header.kind:SetText(kindText)
	header.name:SetValue(tl.name)
	header.spec:Refresh()
	header.difficulty:Refresh()
	header.difficulty:SetShown(isRaid)
	header.spec:SetShown(tl.kind ~= "note")
	header.spec:ClearAllPoints()
	header.spec:SetPoint("LEFT", isRaid and header.difficulty or header.name, "RIGHT", 10, 0)
	header.enabled:ClearAllPoints()
	header.enabled:SetPoint("LEFT", tl.kind == "note" and header.difficulty or header.spec, "RIGHT", 10, 0)
	for _, b in ipairs(header.timelineButtons) do b:SetShown(tl.kind ~= "note") end
	local locked = ns.Notes.Locked(tl)
	-- A raid note has two rows of buttons above the list, an own timeline one.
	list:SetPoint("TOPLEFT", header.addSpell, "BOTTOMLEFT", 0, tl.kind == "note" and -40 or -12)
	-- A note that is not the player's: the buttons are there, but cannot be clicked.
	for _, b in ipairs(header.noteButtons) do
		b:SetShown(tl.kind == "note")
		b:SetEnabled(not locked)
		Block(b, locked)
	end
	-- Anyone may look at who the authors are; adding defensives needs the boss's data.
	header.authors:SetEnabled(true)
	Block(header.authors, false)
	header.battleRes:SetEnabled(true)
	Block(header.battleRes, false)
	header.groups:SetEnabled(true)
	Block(header.groups, false)
	header.backup:SetEnabled(true)
	Block(header.backup, false)
	header.addDefensives:SetEnabled(not locked and #ns.Notes.DamageCalls(tl, true) > 0)
	header.send:SetShown(tl.kind == "note")
	header.send:SetEnabled(not locked)
	Block(header.send, locked)
	header.copy:SetShown(locked)
	local issues = tl.kind == "note" and ns.ImportExport.IssueCount(tl) or 0
	header.errors:SetShown(issues > 0)
	header.errors:SetText("Errors (" .. issues .. ")")
	header.length:SetValue(ns.FormatTime(ViewLength()))
	header.lengthLabel:SetText(isRaid and "Phase length:" or "Length (m:ss):")
	RefreshPhaseBar()
	Block(header.name, locked)
	Block(header.difficulty, locked)
	Block(header.length, locked)
	Block(phaseBar.add, locked)
	Block(phaseBar.remove, locked)
	Block(phaseBar.name, locked)
	header.enabled:SetShown(tl.kind ~= "custom")
	header.enabled:Refresh()
	Block(header.enabled, locked) -- a raider cannot switch the raid's note off,
	Block(header.delete, locked) -- nor delete it
	local running = ns.Engine:IsTimelineRunning(tl)
	-- A custom timeline is started for real: the window steps aside (Control.lua).
	header.play:SetText(running and "Stop" or (tl.kind == "custom" and "Start" or "Play"))
	header.play:SetEnabled(ns.Engine.HasContent(tl) or running)
end

local function BuildHeader(parent)
	header.kind = W.Label(parent, "", "GameFontNormalSmall")
	header.kind:SetPoint("TOPLEFT", 2, 0)

	header.name = W.EditBox(parent, 170, function(text)
		if not selectedTimeline then return end
		if text ~= "" then selectedTimeline.name = text end
		ns:Send("TIMELINES_CHANGED")
		Editor:Refresh()
	end)
	header.name:SetPoint("TOPLEFT", 6, -14)

	header.spec = W.MenuButton(parent, 110, function()
		return selectedTimeline and ns.GetSpecName(selectedTimeline.specID) or ""
	end, function(_, root)
		local function isSel(id) return selectedTimeline.specID == id end
		local function set(id) selectedTimeline.specID = id header.spec:Refresh() end
		root:CreateRadio("All specs", function() return selectedTimeline.specID == nil end, function()
			selectedTimeline.specID = nil
			header.spec:Refresh()
		end)
		for _, spec in ipairs(ns.GetPlayerSpecs()) do
			root:CreateRadio(spec.name, isSel, set, spec.id)
		end
	end)
	header.spec:SetPoint("LEFT", header.name, "RIGHT", 10, 0)

	-- Difficulty as a segmented control.
	local SEG_W = 50
	header.difficulty = CreateFrame("Frame", nil, parent)
	header.difficulty:SetSize(SEG_W * #ns.DIFFICULTIES, 22)
	local segments = {}
	for i, d in ipairs(ns.DIFFICULTIES) do
		local seg = W.Button(header.difficulty, d.name, SEG_W, 22, function()
			selectedTimeline.difficultyID = d.id
			ns.db.editor.difficulty = d.id
			-- Keep one active timeline per boss and difficulty.
			if selectedTimeline.enabled then ns.SetActive(selectedTimeline, true) end
			Editor:Refresh()
		end)
		seg:SetPoint("LEFT", (i - 1) * SEG_W, 0)
		seg.difficultyID = d.id
		segments[i] = seg
	end
	-- A raid note has Heroic and Mythic only: nobody plans a raid for LFR or Normal.
	function header.difficulty:Refresh()
		local isNote = selectedTimeline ~= nil and selectedTimeline.kind == "note"
		local shown = 0
		for _, seg in ipairs(segments) do
			local offered = not isNote or seg.difficultyID == 15 or seg.difficultyID == 16
			seg:SetShown(offered)
			if offered then
				seg:ClearAllPoints()
				seg:SetPoint("LEFT", shown * SEG_W, 0)
				shown = shown + 1
			end
			seg:SetSelected(selectedTimeline ~= nil and selectedTimeline.difficultyID == seg.difficultyID)
		end
		self:SetWidth(SEG_W * shown)
	end
	header.difficulty.segments = segments
	Editor.difficulty = header.difficulty -- for the UI smoke test
	header.difficulty:SetPoint("LEFT", header.name, "RIGHT", 10, 0)

	header.enabled = W.Checkbox(parent, "Active", function()
		return selectedTimeline and selectedTimeline.enabled
	end, function(value)
		ns.SetActive(selectedTimeline, value)
		RefreshSidebar()
	end)
	header.enabled:SetPoint("LEFT", header.spec, "RIGHT", 10, 0)

	local lengthLabel = W.Label(parent, "Length (m:ss):")
	header.lengthLabel = lengthLabel
	lengthLabel:SetPoint("TOPLEFT", header.name, "BOTTOMLEFT", -4, -10)
	header.length = W.EditBox(parent, 50, function(text)
		local t = ns.ParseTime(text)
		if t and selectedTimeline then
			local phased = ns.IsPhased(selectedTimeline)
			local minLength = phased and 5 or 30
			for _, e in ipairs(ViewEntries()) do
				if e.time > minLength then minLength = e.time end
			end
			if phased then
				ns.GetPhases(selectedTimeline)[selectedPhase].length = ns.Clamp(t, minLength, 1800)
				ns.SyncLength(selectedTimeline)
			else
				selectedTimeline.length = ns.Clamp(t, minLength, 1800)
			end
		end
		Editor:Refresh()
	end)
	header.length:SetPoint("LEFT", lengthLabel, "RIGHT", 10, 0)

	header.play = W.Button(parent, "Play", 90, 22, nil, "primary")
	header.play:SetScript("OnClick", function()
		if ns.Engine:IsTimelineRunning(selectedTimeline) then
			ns.Engine:Stop("manual")
		elseif selectedTimeline.kind == "custom" then
			ns.Control:Start(selectedTimeline)
		else
			ns.Engine:Start(selectedTimeline, "custom")
		end
	end)
	header.play:SetPoint("LEFT", header.length, "RIGHT", 16, 0)

	header.send = W.Button(parent, "Send to raid", 110, 22, function()
		ns.Comms:SendNote(selectedTimeline)
	end)
	header.send:SetPoint("LEFT", header.play, "RIGHT", 6, 0)
	-- Shown only while something is wrong with the note: look before sending.
	header.errors = W.Button(parent, "", 100, 22, function()
		ns.ImportExport.ShowIssues(selectedTimeline)
	end, "danger")
	header.errors:SetPoint("LEFT", header.send, "RIGHT", 6, 0)

	-- Export/delete share the second row with length/play, clear of the
	-- spec/active/control widgets on the first row.
	local delete = W.Button(parent, "Delete", 70, 22, function()
		StaticPopup_Show("CRITREMINDER_DELETE_TIMELINE", selectedTimeline.name, nil, selectedTimeline)
	end, "danger")
	delete:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
	header.delete = delete
	delete:SetPoint("TOP", header.play, "TOP", 0, 0)

	local export = W.Button(parent, "Export", 80, 22, function()
		ns.ImportExport.ShowExport(selectedTimeline)
	end)
	export:SetPoint("RIGHT", delete, "LEFT", -4, 0)
	header.export = export

	-- Anchored next to the add buttons in BuildTimelinesPanel.
	local hint = W.Label(parent, "", "GameFontDisableSmall")
	hint:SetWidth(240)
	header.hint = hint
end

StaticPopupDialogs["CRITREMINDER_DELETE_TIMELINE"] = {
	text = "Delete timeline \"%s\"?",
	button1 = "Delete",
	button2 = "Cancel",
	OnAccept = function(_, timeline)
		if ns.Notes.Locked(timeline) then return end -- joined a raid while the question was up
		if selectedTimeline == timeline then
			selectedTimeline, selectedEntry = nil, nil
		end
		ns.DeleteTimeline(timeline)
		Editor:Refresh()
	end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
}

--------------------------------------------------------------------------------
-- Adding entries
--

function NextFreeTime()
	local entries = ViewEntries()
	local t
	if selectedEntry and not selectedEntry.auto
		and (not ns.IsPhased(selectedTimeline) or (selectedEntry.phase or 1) == selectedPhase) then
		t = selectedEntry.time + 10
	elseif #entries > 0 then
		t = entries[#entries].time + 10
	else
		t = ns.IsPhased(selectedTimeline) and selectedPhase > 1 and 5 or 30
	end
	return ns.Clamp(t, 0, ViewLength())
end

local function OpenAddDialog(kind)
	ns.EntryDialog:Open(selectedTimeline, kind, nil, NextFreeTime())
end

--------------------------------------------------------------------------------
-- Build
--

local function UpdateHint()
	local tl = selectedTimeline
	if not tl then return end
	if tl.kind == "dummy" then
		header.hint:SetText("Starts when you enter combat outside instances, if the timeline is active.")
	elseif tl.kind == "custom" then
		header.hint:SetText("Started by hand with Start: this window steps aside and a small box has pause, stop and start over.")
	elseif tl.kind == "raid" then
		header.hint:SetText("Starts at the pull of this boss on this difficulty, if active.")
	else
		header.hint:SetText("")
	end
end

local function Tip(button, title, body)
	button:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(title, 1, 1, 1)
		GameTooltip:AddLine(body, W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
		GameTooltip:Show()
	end)
	button:HookScript("OnLeave", GameTooltip_Hide)
end
Editor.Tip = Tip

--- Under the track: scroll strip, cooldown row mode (raid notes) and zoom.
local function BuildViewBar(parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetPoint("TOPLEFT", track, "BOTTOMLEFT", 0, -4)
	bar:SetPoint("TOPRIGHT", track, "BOTTOMRIGHT", 0, -4)
	bar:SetHeight(VIEW_BAR_H)
	viewBar.frame = bar

	viewBar.zoomIn = W.Button(bar, "+", 22, 20, function() Editor.StepZoom(1) end)
	viewBar.zoomIn:SetPoint("RIGHT")
	Tip(viewBar.zoomIn, "Zoom in", "15, 10 or 5 seconds per step. Shift + mouse wheel on the track does the same.")
	viewBar.zoomLabel = W.Button(bar, "Fit", 46, 20, function() Editor.SetZoom(0) end, "ghost")
	viewBar.zoomLabel:SetPoint("RIGHT", viewBar.zoomIn, "LEFT", -4, 0)
	Tip(viewBar.zoomLabel, "Zoom", "Click to fit the whole phase in the window.")
	viewBar.zoomOut = W.Button(bar, "-", 22, 20, function() Editor.StepZoom(-1) end)
	viewBar.zoomOut:SetPoint("RIGHT", viewBar.zoomLabel, "LEFT", -4, 0)
	Tip(viewBar.zoomOut, "Zoom out", "Shift + mouse wheel on the track does the same.")

	viewBar.rows = W.Button(bar, "", 116, 20, function()
		ns.db.editor.cdRows = ns.db.editor.cdRows ~= "player" and "player" or nil
		Editor:Refresh()
	end)
	viewBar.rows:SetPoint("RIGHT", viewBar.zoomOut, "LEFT", -10, 0)
	Tip(viewBar.rows, "Cooldown rows", "Stacked: cooldowns at the same time go under each other, whoever they belong to.\nPer healer: every healer with a cooldown gets rows of their own, everybody else shares \"Others\".")

	viewBar.boss = W.Button(bar, "", 96, 20, function()
		local e = ns.db.editor
		e.bossRow = e.bossRow or {}
		if selectedTimeline.kind == "note" then
			if e.bossRow.note == false then e.bossRow.note = nil else e.bossRow.note = false end
		else
			if e.bossRow.my == false then e.bossRow.my = true else e.bossRow.my = false end
		end
		Editor:Refresh()
	end)
	Tip(viewBar.boss, "Boss abilities", "Shows or hides the row with what the boss casts and when. Remembered apart for raid notes and for your own timelines; it starts shown in both.")
	viewBar.bossHidden = W.Button(bar, "", 114, 20, function()
		showHiddenBoss = not showHiddenBoss
		Editor:Refresh()
	end)
	viewBar.bossHidden:SetPoint("RIGHT", viewBar.boss, "LEFT", -6, 0)
	Tip(viewBar.bossHidden, "Hidden boss abilities", "You hide an ability with a right-click on its icon (Shift + right-click: that cast only). This shows the hidden ones dimmed; right-click one to bring it back. Hidden abilities are yours alone, per boss and difficulty.")

	-- Scroll strip with a thumb to drag; a click beside the thumb jumps there.
	local strip = CreateFrame("Button", nil, bar)
	strip:SetPoint("LEFT")
	strip:SetHeight(8)
	local stripBg = strip:CreateTexture(nil, "BACKGROUND")
	stripBg:SetAllPoints()
	stripBg:SetColorTexture(W.C.field[1], W.C.field[2], W.C.field[3], 1)
	viewBar.strip = strip
	local thumb = CreateFrame("Button", nil, strip)
	thumb:SetHeight(8)
	local thumbFill = thumb:CreateTexture(nil, "ARTWORK")
	thumbFill:SetAllPoints()
	thumbFill:SetColorTexture(W.C.accent[1], W.C.accent[2], W.C.accent[3], 0.6)
	local thumbHl = thumb:CreateTexture(nil, "HIGHLIGHT")
	thumbHl:SetAllPoints()
	thumbHl:SetColorTexture(1, 1, 1, 0.25)
	viewBar.thumb = thumb
	local function CursorX()
		return GetCursorPosition() / strip:GetEffectiveScale()
	end
	thumb:SetScript("OnMouseDown", function(self)
		local startCursor, startScroll = CursorX(), scrollX
		self:SetScript("OnUpdate", function()
			if viewBar.travel and viewBar.travel > 0 then
				ScrollTo(startScroll + (CursorX() - startCursor) * (contentW - trackW) / viewBar.travel)
			end
		end)
	end)
	thumb:SetScript("OnMouseUp", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	strip:SetScript("OnMouseDown", function(self)
		local at = (CursorX() - (self:GetLeft() or 0)) / math.max(1, self:GetWidth())
		ScrollTo(at * contentW - trackW / 2)
	end)
end

--- Window size and what is shown: the boss list can be hidden and the window can
--- fill the screen; the track takes the width that is left.
local function ApplyLayout()
	local e = ns.db.editor
	local frameW = e.maximized and UIParent:GetWidth() or WINDOW_W
	frame:SetWidth(frameW)
	if e.maximized then
		frame:ClearAllPoints()
		frame:SetPoint("CENTER")
		frame:SetHeight(UIParent:GetHeight())
	end
	sidebar:SetShown(not e.sidebarHidden)
	rightPanel:ClearAllPoints()
	if e.sidebarHidden then
		rightPanel:SetPoint("TOPLEFT", timelinesPanel, "TOPLEFT", 0, 0)
	else
		rightPanel:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", SIDEBAR_GAP, 0)
	end
	rightPanel:SetPoint("BOTTOMRIGHT")
	-- 20 = panel margins, 24 = space around the track inside its card.
	local used = 20 + 24 + LANE_LABEL_W + INSPECTOR_W + INSPECTOR_GAP + (e.sidebarHidden and 0 or SIDEBAR_W + SIDEBAR_GAP)
	trackW = math.max(300, frameW - used)
	track:SetWidth(trackW)
	-- The entry list is as wide as the card of the track, less its scroll bar.
	listW = trackW + LANE_LABEL_W - 8
	list:SetWidth(listW)
	phaseBar.frame:SetWidth(trackW + LANE_LABEL_W)
	frame.maximize:SetText(e.maximized and "Restore" or "Maximize")
	frame.hideList:SetText(e.sidebarHidden and "Show boss list" or "Hide boss list")
end

local function BuildTimelinesPanel(parent)
	local panel = CreateFrame("Frame", nil, parent)
	panel:SetPoint("TOPLEFT", 10, -40)
	panel:SetPoint("BOTTOMRIGHT", -10, 10)
	timelinesPanel = panel

	sidebar = CreateFrame("Frame", nil, panel)
	sidebar:SetPoint("TOPLEFT")
	sidebar:SetPoint("BOTTOMLEFT")
	sidebar:SetWidth(SIDEBAR_W)
	local sbBg = sidebar:CreateTexture(nil, "BACKGROUND")
	sbBg:SetAllPoints()
	sbBg:SetColorTexture(W.C.panel[1], W.C.panel[2], W.C.panel[3], 1)
	local import = W.Button(sidebar, "Import from text...", SIDEBAR_W - 16, 22, function()
		ns.ImportExport.ShowImport()
	end, "ghost")
	import:SetPoint("BOTTOM", 0, 8)
	local roster = W.Button(sidebar, "Raid roster...", SIDEBAR_W - 16, 22, function()
		ns.Roster:Toggle()
	end)
	roster:SetPoint("BOTTOM", import, "TOP", 0, 4)
	sidebar.roster, sidebar.import = roster, import

	local scroll = CreateFrame("ScrollFrame", nil, sidebar, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -24, 64)
	sidebarContent = CreateFrame("Frame", nil, scroll)
	sidebarContent:SetSize(ROW_W, 10)
	scroll:SetScrollChild(sidebarContent)
	sidebar.raidTitle = W.Caption(sidebarContent, "Raid - " .. ns.GameData.raid.name)

	local right = CreateFrame("Frame", nil, panel)
	right:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", SIDEBAR_GAP, 0)
	right:SetPoint("BOTTOMRIGHT")
	panel.right = right
	rightPanel = right

	emptyHint = W.Label(panel, "Create a timeline with \"+ New\" on the left, or click a boss.\n\nTarget dummy: starts automatically when you enter combat.\nCustom: started by hand from the control frame.\nBoss: your own timeline, or a raid note for the whole raid.", "GameFontDisable")
	emptyHint:SetPoint("CENTER", panel, "CENTER", SIDEBAR_W / 2, 40)

	-- Right column: the panel that edits the selected entry. Everything else of the
	-- selected timeline is in the middle column.
	local inspector = CreateFrame("Frame", nil, right)
	inspector:SetPoint("TOPRIGHT")
	inspector:SetPoint("BOTTOMRIGHT")
	inspector:SetWidth(INSPECTOR_W)
	local inspectorBg = inspector:CreateTexture(nil, "BACKGROUND")
	inspectorBg:SetAllPoints()
	inspectorBg:SetColorTexture(W.C.panel[1], W.C.panel[2], W.C.panel[3], 1)
	local center = CreateFrame("Frame", nil, right)
	center:SetPoint("TOPLEFT")
	center:SetPoint("BOTTOMRIGHT", inspector, "BOTTOMLEFT", -INSPECTOR_GAP, 0)

	BuildHeader(center)

	-- Track
	track = CreateFrame("Frame", nil, center)
	track:SetSize(trackW, RULER_H + LANES * ROW_H)
	track:SetPoint("TOPLEFT", 12 + LANE_LABEL_W, -106)
	-- Markers live in a clipping frame, so those scrolled out of view are cut off.
	track.clip = CreateFrame("Frame", nil, track)
	track.clip:SetAllPoints()
	track.clip:SetClipsChildren(true)
	track.bands = {}
	BuildPhaseBar(center)
	BuildViewBar(center)
	-- Card behind the phase tabs, the track and its scroll bar.
	local card = center:CreateTexture(nil, "BACKGROUND")
	card:SetPoint("TOPLEFT", center, "TOPLEFT", 0, -68)
	card:SetPoint("BOTTOMRIGHT", track, "BOTTOMRIGHT", 12, -8 - VIEW_BAR_H - 4)
	card:SetColorTexture(W.C.panel[1], W.C.panel[2], W.C.panel[3], 1)
	-- Empty track: click deselects, dragging moves the view when zoomed in.
	track:EnableMouse(true)
	track:SetScript("OnMouseDown", function(self, button)
		Editor:SelectEntry(nil)
		if button == "LeftButton" and contentW > trackW then
			self.panCursor = GetCursorPosition() / self:GetEffectiveScale()
			self.panScroll = scrollX
			self:SetScript("OnUpdate", function()
				local cursorX = GetCursorPosition() / self:GetEffectiveScale()
				ScrollTo(self.panScroll - (cursorX - self.panCursor))
			end)
		end
	end)
	track:SetScript("OnMouseUp", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	-- Mouse wheel moves the view; with Shift it zooms.
	track:EnableMouseWheel(true)
	track:SetScript("OnMouseWheel", function(_, delta)
		if IsShiftKeyDown() then
			Editor.StepZoom(delta > 0 and 1 or -1)
		else
			ScrollTo(scrollX - delta * TICK_PX)
		end
	end)

	dragLabel = CreateFrame("Frame", nil, track, "BackdropTemplate")
	dragLabel:SetHeight(18)
	dragLabel:SetFrameLevel(track:GetFrameLevel() + 30)
	dragLabel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
	dragLabel:SetBackdropColor(W.C.bar[1], W.C.bar[2], W.C.bar[3], 0.95)
	dragLabel.text = W.Label(dragLabel, "", "GameFontNormal")
	dragLabel.text:SetPoint("CENTER")
	dragLabel:Hide()

	-- Add buttons
	local addSpell = W.Button(center, "+ Offensive", 90, 22, function() OpenAddDialog("off") end)
	addSpell:SetPoint("TOPLEFT", track, "BOTTOMLEFT", -LANE_LABEL_W - 6, -18 - VIEW_BAR_H - 4)
	local addDef = W.Button(center, "+ Defensive", 90, 22, function()
		-- A moment for a defensive; which spells is chosen in the panel on the right.
		local entry = ns.AddEntry(selectedTimeline, { kind = "spell", role = "def", time = NextFreeTime(),
			phase = Editor:GetPhase(selectedTimeline) })
		Editor:SelectEntry(entry)
	end)
	addDef:SetPoint("LEFT", addSpell, "RIGHT", 6, 0)
	local addItem = W.Button(center, "+ Utility", 90, 22, function() OpenAddDialog("item") end)
	addItem:SetPoint("LEFT", addDef, "RIGHT", 6, 0)
	local addText = W.Button(center, "+ Text", 90, 22, function() OpenAddDialog("text") end)
	addText:SetPoint("LEFT", addItem, "RIGHT", 6, 0)
	header.hint:SetPoint("LEFT", addText, "RIGHT", 14, 0)
	header.timelineButtons = { addSpell, addDef, addItem, addText }
	-- What each kind is for, as on the tabs of the entry dialog.
	for tab, button in pairs({ off = addSpell, def = addDef, item = addItem, text = addText }) do
		button:HookScript("OnEnter", function(self)
			local info = ns.EntryDialog.TABS[tab]
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(info.label, 1, 1, 1)
			GameTooltip:AddLine(info.help, 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		button:HookScript("OnLeave", GameTooltip_Hide)
	end

	-- Raid notes have their own entry kinds, same place.
	local addCd = W.Button(center, "+ Cooldown", 100, 22, function()
		ns.NoteDialog:Open(selectedTimeline, "cd", nil, NextFreeTime())
	end)
	addCd:SetPoint("TOPLEFT", track, "BOTTOMLEFT", -LANE_LABEL_W - 6, -18 - VIEW_BAR_H - 4)
	local addSupport = W.Button(center, "+ Ext / Utility", 110, 22, function()
		ns.NoteDialog:Open(selectedTimeline, "util", nil, NextFreeTime())
	end)
	addSupport:SetPoint("LEFT", addCd, "RIGHT", 6, 0)
	local function Tip(button, title, text)
		button:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(title, 1, 1, 1)
			GameTooltip:AddLine(text, 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		button:HookScript("OnLeave", GameTooltip_Hide)
	end
	Tip(addCd, "Cooldown", "A healing or raid cooldown of one of the note's players.")
	Tip(addSupport, "External / Utility", "An external (one player casts it on another: Ironbark on the tank) or a utility spell (Stampeding Roar), for one of the note's players. They get a row of their own. The target's raid frame lights up for the caster 3 seconds before.")
	local addEvent = W.Button(center, "+ Raid event", 100, 22, function()
		ns.NoteDialog:Open(selectedTimeline, "event", nil, NextFreeTime())
	end)
	addEvent:SetPoint("LEFT", addSupport, "RIGHT", 6, 0)
	local addNoteText = W.Button(center, "+ Note text", 100, 22, function()
		ns.NoteDialog:Open(selectedTimeline, "text", nil, NextFreeTime())
	end)
	addNoteText:SetPoint("LEFT", addEvent, "RIGHT", 6, 0)
	-- The note's own players (sent with the note); added from a raid roster.
	local players = W.Button(center, "Players...", 90, 22, function()
		ns.Roster:Open(selectedTimeline)
	end)
	-- A second row: the buttons about the note as a whole.
	players:SetPoint("TOPLEFT", addCd, "BOTTOMLEFT", 0, -6)
	-- Who may change and send the note.
	local authors = W.Button(center, "Authors...", 90, 22, function()
		ns.Authors:Open(selectedTimeline)
	end)
	authors:SetPoint("LEFT", players, "RIGHT", 6, 0)
	-- The boss's big damage that has no defensive call yet.
	local addDefensives = W.Button(center, "Defensives...", 100, 22, function()
		ns.AddDefensives:Open(selectedTimeline)
	end)
	addDefensives:SetPoint("LEFT", authors, "RIGHT", 6, 0)
	-- Who resurrects in combat, in order.
	local battleRes = W.Button(center, "Battle res...", 100, 22, function()
		ns.BattleRes:Open(selectedTimeline)
	end)
	battleRes:SetPoint("LEFT", addDefensives, "RIGHT", 6, 0)
	Tip(battleRes, "Battle res", "The order in which players resurrect in combat. When someone dies in the fight, the first living player of the list is told \"Res <name>\" at once. Sent with the note. Anyone can look; the note's authors change it.")
	header.battleRes = battleRes
	-- Where the raid splits into groups, and who goes where.
	local groups = W.Button(center, "Groups...", 80, 22, function()
		ns.Groups:Open(selectedTimeline)
	end)
	groups:SetPoint("LEFT", battleRes, "RIGHT", 6, 0)
	Tip(groups, "Groups", "Where the raid splits into groups for a while: when, and which player goes to which group. Where the groups cannot reach each other, a battle res stays inside its group. Sent with the note. Anyone can look; the note's authors change it.")
	header.groups = groups
	-- The plan worked out again when a healer dies.
	local backup = W.Button(center, "Healer backup...", 116, 22, function()
		ns.Backup:Open(selectedTimeline)
	end)
	backup:SetPoint("LEFT", groups, "RIGHT", 6, 0)
	Tip(backup, "Healer backup", "When a healer dies in the fight and will not be back in time, every player's addon works the rest of the plan out again so that the damage events stay covered. Off until you switch it on for the note. Sent with the note. Anyone can look; the note's authors change it.")
	header.backup = backup
	header.noteButtons = { addCd, addSupport, addEvent, addNoteText, players, authors, addDefensives, battleRes, groups, backup }
	header.addSupport, header.authors, header.addDefensives = addSupport, authors, addDefensives
	Tip(authors, "Authors", "Who may change and send this note: its owner and the co-authors the owner has ticked, for this note or for all of the owner's notes. Raid leader or assist is not enough.")
	Tip(addDefensives, "Defensives for the boss's damage", "Lists the boss's windows of big damage, ticked where this note has a Defensive or Big defensive for everyone. Tick to add one, untick to take it away. Only for bosses with damage data.")
	-- For a note that is someone else's: a copy that is the player's own.
	header.copy = W.Button(center, "My own copy", 110, 22, function()
		local copy = ns.Notes.CopyAsOwn(selectedTimeline)
		ns.Print("\"" .. copy.name .. "\" is your own note now: change it and send it as you like. It is not active until you activate it.")
		ns:Send("TIMELINES_CHANGED")
		Editor:SelectTimeline(copy)
	end)
	header.copy:SetPoint("LEFT", backup, "RIGHT", 6, 0)
	header.copy:Hide()
	Tip(header.copy, "My own copy", "This note belongs to someone else, so you cannot change it. This makes a copy that is yours: another note to everyone, with you as its owner.")


	-- Entry list: full width under the add buttons.
	list = CreateFrame("ScrollFrame", nil, center, "UIPanelScrollFrameTemplate")
	list:SetPoint("TOPLEFT", addSpell, "BOTTOMLEFT", 0, -12)
	list:SetPoint("BOTTOM", frame, "BOTTOM", 0, 14) -- down to the window's bottom
	list:SetWidth(listW)
	header.addSpell = addSpell
	local listBg = center:CreateTexture(nil, "BACKGROUND")
	listBg:SetPoint("TOPLEFT", list, "TOPLEFT", -2, 2)
	listBg:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 2, -2)
	listBg:SetColorTexture(W.C.panel[1], W.C.panel[2], W.C.panel[3], 1)
	listContent = CreateFrame("Frame", nil, list)
	listContent:SetSize(listW, 10)
	list:SetScrollChild(listContent)

	-- The selected entry, edited in the panel on the right.
	local caption = W.Caption(inspector, "Selected event")
	caption:SetPoint("TOPLEFT", 12, -10)
	local d = BuildDetail(inspector)
	d:SetPoint("TOPLEFT", 12, -32)
	detail.none:SetPoint("TOPLEFT", 12, -36)
	frame.detail = detail -- for /dump debugging and the UI smoke test
	frame.header, frame.blockers = header, blockers
	-- Joining or leaving a raid, or getting assist, locks and unlocks raid notes.
	ns:On("GROUP_ROSTER_UPDATE", function() Editor:Refresh() end)
	ns:On("PARTY_LEADER_CHANGED", function() Editor:Refresh() end)
end

--- Who made the addon and its voice clips, so everyone can choose what they use.
local function BuildAboutPanel(parent)
	local panel = CreateFrame("Frame", nil, parent)
	local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("CritReminder", "Version")
	local sections = {
		{ "Crit Reminder" .. (version and (" " .. version) or ""),
			"Timeline reminders for every class, and raid notes the raid leader builds and sends to the group." },
		{ "Written by an AI",
			"The code of this addon was written by Claude, an AI model made by Anthropic, directed and tested by the addon's author." },
		{ "AI voices",
			"The recorded voice clips that come with this addon were generated with xAI's text-to-speech service. They are AI voices, not recordings of people.\n\nUsing them is your choice: under Preferences, \"Audio\", you can pick a BigWigs voice for the countdown or the game's own text-to-speech instead, or turn the voice off." },
		{ "Game data",
			"Spell, talent and boss lists are generated from the game client's own data. Nothing is copied from other addons; BigWigs and DBM are only listened to for phase changes when you have them installed." },
	}
	local previous
	for _, section in ipairs(sections) do
		local title = W.Label(panel, section[1], "GameFontNormalLarge")
		if previous then
			title:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -22)
		else
			title:SetPoint("TOPLEFT", 14, -10)
		end
		local body = W.Label(panel, section[2])
		body:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
		body:SetWidth(640)
		body:SetSpacing(3)
		previous = body
	end
	-- The guided tour a new player gets, again.
	panel.tour = W.Button(panel, "Take the tour", 130, 24, function() ns.Tour:Start() end)
	panel.tour:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -22)
	Tip(panel.tour, "Take the tour", "A short guided walk through the addon's pages, read out by a voice: what each page is for. It is shown by itself the first time the addon is opened.")
	return panel
end

local PREFS_TOP = 72 -- the sections' pages start under their row of small tabs
local PREFS = { settings = true, audio = true, death = true, about = true }
local shownTab

--- Pages: "cooldowns" (Cooldowns.lua), "my" and "note" (the editor, with the list on the
--- left filtered), "generate" (GenerateTab.lua) and the sections of Preferences:
--- "settings", "audio", "death", "about" ("prefs" = the section last looked at).
ShowTab = function(name)
	if name == "prefs" then
		-- (A section that is gone, such as the ones that became the Cooldowns tab: the first.)
		name = PREFS[ns.db.editor.prefs] and ns.db.editor.prefs or "settings"
	end
	if PREFS[name] then ns.db.editor.prefs = name end
	if name == "cooldowns" or name == "my" or name == "note" then ns.db.editor.opened = name end
	local editor = name == "my" or name == "note"
	if editor and name ~= sidebarMode then
		-- Each of the two tabs remembers what was selected in it.
		sidebarMode = name
		ns.db.editor.tab = name
		local saved = ns.db.editor.tabSelected
		local tl = saved and ns.GetTimelineById(saved[name])
		if tl and ModeOf(tl) ~= name then tl = nil end
		expandedBoss = tl and tl.encounterID or expandedBoss
		Editor:SelectTimeline(tl)
	end
	shownTab = name
	frame.help:SetShown(ns.Help.Has(name))
	frame.maximize:ClearAllPoints()
	if ns.Help.Has(name) then
		frame.maximize:SetPoint("RIGHT", frame.help, "LEFT", -12, 0)
	else
		frame.maximize:SetPoint("RIGHT", frame.close, "LEFT", -6, 0)
	end
	timelinesPanel:SetShown(editor)
	settingsPanel:SetShown(name == "settings")
	audioPanel:SetShown(name == "audio")
	deathPanel:SetShown(name == "death")
	cooldownsPanel:SetShown(name == "cooldowns")
	aboutPanel:SetShown(name == "about")
	generatePanel:SetShown(name == "generate")
	frame.tabCooldowns.line:SetShown(name == "cooldowns")
	frame.tabMy.line:SetShown(name == "my")
	frame.tabNote.line:SetShown(name == "note")
	frame.tabGen.line:SetShown(name == "generate")
	frame.tabPrefs.line:SetShown(PREFS[name] == true)
	for key, button in pairs(frame.prefButtons) do
		button:SetShown(PREFS[name] == true)
		button:SetSelected(key == name)
	end
	if editor then Editor:Refresh() end
	if name == "cooldowns" then ns.Cooldowns:Refresh() end
	if name == "audio" then ns.Audio:Refresh() end
	if name == "settings" then ns.Settings:Refresh() end
	if name == "death" then deathPanel:Refresh() end
	if name == "generate" then ns.GenerateTab:Refresh() end
end

--- The window is as tall as the track needs; the top edge stays where it is.
--- Maximized, the window keeps its size and the entry list takes what is left.
function Editor.FitWindow()
	local trackH = track:GetHeight()
	if ns.db.editor.maximized then return end
	local height = WINDOW_BASE_H + trackH
	if math.abs(frame:GetHeight() - height) < 0.5 then return end
	local left, top = frame:GetLeft(), frame:GetTop()
	frame:SetHeight(height)
	if left and top then
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
	end
end

function Editor.SetMaximized(on)
	ns.db.editor.maximized = on and true or nil
	if not on then
		-- Back to the size and the place the window had. The height first: the saved
		-- place is an anchor, and the top edge is worked out from it and the height.
		frame:SetHeight(WINDOW_BASE_H + track:GetHeight())
		local p = ns.db.editor.point
		frame:ClearAllPoints()
		if p and p[1] then
			frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
		else
			frame:SetPoint("CENTER")
		end
	end
	Editor:Refresh()
end

function Editor.SetSidebarHidden(hidden)
	ns.db.editor.sidebarHidden = hidden and true or nil
	Editor:Refresh()
end

--- For tests: the view, the lanes (rows, collapsed), the bands and each marker.
--- For the UI smoke test: the boss that is open in the list.
function Editor.ExpandedBoss() return expandedBoss end

function Editor.TrackState()
	local state = {
		height = track:GetHeight(), trackW = trackW, contentW = contentW, pps = pps, scrollX = scrollX,
		step = TickStep(), lanes = {}, bands = {}, markers = {}, offset = Offset(),
		boss = { count = bossState.count, rows = bossState.rows, collapsed = bossState.collapsed, marks = {},
			hidden = bossState.hidden, shown = bossState.shown },
	}
	for _, mark in ipairs(bossMarks) do
		if mark:IsShown() then
			table.insert(state.boss.marks, { time = mark.ability.time, name = mark.ability.name, left = mark.left,
				line = mark.line, approx = mark.ability.approx, mark = mark })
		end
	end
	for _, band in ipairs(shownBands) do
		local lane = state.lanes[band.lane] or { rows = 0 }
		lane.rows = math.max(lane.rows, band.rows)
		lane.collapsed = band.collapsed
		state.lanes[band.lane] = lane
		table.insert(state.bands, { lane = band.lane, label = band.label, rows = band.rows })
	end
	for _, m in ipairs(markers) do
		if m:IsShown() then
			state.markers[m.entry] = { lane = m.lane, row = m.row, left = m.left, mini = m.mini, band = m.band.label, frame = m }
		end
	end
	return state
end

Editor.ToggleLane = ToggleLane

local function Build()
	W = ns.W
	frame = W.Window("CritReminderEditor", "Crit Reminder", WINDOW_W, WINDOW_BASE_H + RULER_H + LANES * ROW_H)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		if ns.db.editor.maximized then return end -- keep the place to restore to
		ns.db.editor.point = ns.db.editor.point or {}
		ns.SavePoint(self, ns.db.editor.point)
	end)
	-- Closing mid-drag means the marker never gets OnMouseUp; end the drag here.
	frame:HookScript("OnHide", function()
		for _, m in ipairs(markers) do
			m:SetScript("OnUpdate", nil)
		end
		if track then track:SetScript("OnUpdate", nil) end
		if viewBar.thumb then viewBar.thumb:SetScript("OnUpdate", nil) end
		if dragLabel then dragLabel:Hide() end
	end)
	local p = ns.db.editor.point
	if p and p[1] then
		frame:ClearAllPoints()
		frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	end

	-- Title bar: name in the accent colour, tabs, and the frame controls on the right.
	frame.title:SetTextColor(W.C.accent[1], W.C.accent[2], W.C.accent[3])
	local function Tab(text, width, name)
		local tab = W.Button(frame, text, width, 24, function() ShowTab(name) end, "ghost")
		tab.line = tab:CreateTexture(nil, "OVERLAY")
		tab.line:SetPoint("BOTTOMLEFT", 0, -3)
		tab.line:SetPoint("BOTTOMRIGHT", 0, -3)
		tab.line:SetHeight(2)
		tab.line:SetColorTexture(W.C.accent[1], W.C.accent[2], W.C.accent[3], 1)
		return tab
	end
	frame.tabCooldowns = Tab("Cooldowns", 90, "cooldowns")
	frame.tabCooldowns:SetPoint("LEFT", frame.titleBar, "LEFT", 130, 0)
	Tip(frame.tabCooldowns, "Cooldowns", "Your offensive cooldowns, big defensives and defensives for this spec, in your own order, and how each spell is shown and read out. The offensive ones are tracked: you are reminded when they come back. The lists also decide which spell you are shown when a raid note calls Use CDs, Big defensive or Defensive.")
	frame.tabMy = Tab("My Timeline", 100, "my")
	frame.tabMy:SetPoint("LEFT", frame.tabCooldowns, "RIGHT", 4, 0)
	Tip(frame.tabMy, "My Timeline", "Your own reminders: target dummy, custom and boss timelines. Only you see them; nothing here is sent to anyone.")
	frame.tabNote = Tab("Raid Note", 90, "note")
	frame.tabNote:SetPoint("LEFT", frame.tabMy, "RIGHT", 4, 0)
	Tip(frame.tabNote, "Raid Note", "The raid leader's plan per boss: who uses which cooldown and when. It is sent to the group, and each player sees only their own part. Raid rosters and the import from a raid planner are here too.")
	frame.tabGen = Tab("Generate Note", 110, "generate")
	frame.tabGen:SetPoint("LEFT", frame.tabNote, "RIGHT", 4, 0)
	Tip(frame.tabGen, "Generate Note", "For the raid leader: a first draft of a raid note for a boss, planned from how ordinary raids that killed it place their healing and raid cooldowns. You choose the players and, where the raid splits up, who is in which group.")
	frame.tabPrefs = Tab("Preferences", 100, "prefs")
	frame.tabPrefs:SetPoint("LEFT", frame.tabGen, "RIGHT", 4, 0)
	Tip(frame.tabPrefs, "Preferences", "How reminders look on screen, the voices and their loudness, the window that opens when you die, the whole raid's deaths after a pull, and about the addon.")
	-- The sections of Preferences: a row of small tabs under the title bar while it is open.
	frame.prefButtons = {}
	local before
	for _, def in ipairs({ { "settings", "Appearance", 100 }, { "audio", "Audio", 70 }, { "death", "Deaths", 70 }, { "about", "About", 70 } }) do
		local button = W.Button(frame, def[2], def[3], 22, function() ShowTab(def[1]) end)
		if before then
			button:SetPoint("LEFT", before, "RIGHT", 4, 0)
		else
			button:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -PREFS_TOP + 30)
		end
		frame.prefButtons[def[1]] = button
		before = button
	end

	-- The window steps aside and leaves a small box with "Open" (Control.lua).
	local showControl = W.Button(frame, "Minimize", 80, 22, function()
		ns.Control:Minimize()
	end)
	frame.maximize = W.Button(frame, "Maximize", 80, 22, function()
		Editor.SetMaximized(not ns.db.editor.maximized)
	end)
	showControl:SetPoint("RIGHT", frame.maximize, "LEFT", -6, 0)
	-- A walk through the whole page that is open (Help.lua), for pages that have one.
	frame.help = W.Button(frame, "?", 26, 22, function()
		ns.Help:Open(shownTab)
	end)
	-- It stands a little apart, between Maximize and the "x" (twice the usual gap).
	frame.help:SetPoint("RIGHT", frame.close, "LEFT", -12, 0)
	Tip(frame.help, "How this page works", "Opens a thorough walk through everything on this page: what it is for, what each part does and how the parts hang together.")
	-- The window is back: the small box has done its job, unless it runs a timeline.
	frame:HookScript("OnShow", function()
		local tl = ns.GetTimelineById(ns.db.control.selected)
		if ns.Control:IsShown() and ns.db.display.locked and not (tl and ns.Engine:IsTimelineRunning(tl)) then
			ns.Control:SetShown(false)
		end
	end)

	local lock = W.Button(frame, "", 130, 22, function()
		ns.Display:SetLocked(not ns.db.display.locked)
	end)
	lock:SetPoint("RIGHT", showControl, "LEFT", -6, 0)
	local function RefreshLock()
		lock:SetText(ns.db.display.locked and "Unlock & move" or "Lock position")
	end
	RefreshLock()
	ns:Listen("DISPLAY_LOCK_CHANGED", RefreshLock)

	-- While the frames on screen are unlocked the window makes room: it hides and leaves a
	-- small box with one button, which locks again and brings the window back. Closing
	-- the window locks too, so nothing is left movable by accident.
	local moveBox, reopen, hidingToMove
	local function MoveBox()
		if moveBox then return moveBox end
		moveBox = W.Panel(UIParent)
		moveBox:SetFrameStrata("DIALOG")
		moveBox:SetSize(300, 78)
		moveBox:SetPoint("TOP", UIParent, "TOP", 0, -90)
		moveBox:EnableMouse(true)
		local text = W.Label(moveBox, "Drag the text, the queue and the control frame where you want them.", "GameFontHighlightSmall")
		text:SetPoint("TOPLEFT", 12, -10)
		text:SetWidth(276)
		local done = W.Button(moveBox, "Lock position", 130, 24, function() ns.Display:SetLocked(true) end, "primary")
		done:SetPoint("BOTTOM", 0, 10)
		moveBox.done = done
		frame.moveBox = moveBox -- for the UI smoke test
		return moveBox
	end
	ns:Listen("DISPLAY_LOCK_CHANGED", function(locked)
		if not locked then
			reopen = frame:IsShown()
			if reopen then
				hidingToMove = true
				frame:Hide()
				hidingToMove = false
			end
			MoveBox():Show()
		else
			if moveBox then moveBox:Hide() end
			if reopen then
				reopen = false
				frame:Show()
				Editor:Refresh()
			end
		end
	end)
	-- A test ("Play") does not run on behind a closed window: its reminders would come out of
	-- nowhere, minutes later (a tester, 2026-12-31). Minimize keeps it, with its controls.
	-- (Still "shown" when the game's whole interface is hidden, Alt+Z.)
	frame:HookScript("OnHide", function(self)
		if self:IsShown() or hidingToMove or ns.Control.minimizing then return end
		local test = ns.Engine:GetTest()
		if not test then return end
		ns.Engine:Stop("window closed")
		ns.Print(("The test of \"%s\" was stopped, since the window was closed. \"Minimize\" hides the window and keeps the test running."):format(test.name or "timeline"))
	end)
	frame:HookScript("OnHide", function()
		if not hidingToMove and not ns.db.display.locked then
			reopen = false -- closed by hand: it stays closed
			ns.Display:SetLocked(true)
		end
	end)

	-- Hides the boss list on the left, so the track gets the whole width.
	frame.hideList = W.Button(frame, "Hide boss list", 110, 22, function()
		Editor.SetSidebarHidden(not ns.db.editor.sidebarHidden)
	end)
	frame.hideList:SetPoint("RIGHT", lock, "LEFT", -6, 0)

	BuildTimelinesPanel(frame)
	settingsPanel = ns.Settings:Build(frame)
	settingsPanel:SetPoint("TOPLEFT", 10, -PREFS_TOP)
	settingsPanel:SetPoint("BOTTOMRIGHT", -10, 10)
	cooldownsPanel = ns.Cooldowns:Build(frame)
	cooldownsPanel:SetPoint("TOPLEFT", 10, -40)
	cooldownsPanel:SetPoint("BOTTOMRIGHT", -10, 10)
	audioPanel = ns.Audio:Build(frame)
	audioPanel:SetPoint("TOPLEFT", 10, -PREFS_TOP)
	audioPanel:SetPoint("BOTTOMRIGHT", -10, 10)
	deathPanel = ns.DeathWindow:BuildPreferences(frame)
	deathPanel:SetPoint("TOPLEFT", 10, -PREFS_TOP)
	deathPanel:SetPoint("BOTTOMRIGHT", -10, 10)
	generatePanel = ns.GenerateTab:Build(frame)
	generatePanel:SetPoint("TOPLEFT", 10, -40)
	generatePanel:SetPoint("BOTTOMRIGHT", -10, 10)
	aboutPanel = BuildAboutPanel(frame)
	aboutPanel:SetPoint("TOPLEFT", 10, -PREFS_TOP)
	aboutPanel:SetPoint("BOTTOMRIGHT", -10, 10)

	-- What the buttons are for.
	Tip(showControl, "Minimize", "Hides this window and leaves a small box on screen with \"Open\", which brings the window back: to look at your screen without closing the addon. Drag the box where you want it.")
	Tip(frame.maximize, "Maximize", "Makes the window as large as the screen, so more of the fight fits on the track. Restore brings back its own size and place.")
	Tip(lock, "Unlock & move", "Shows where the reminder text, the icon queue and the control frame are on screen, so you can drag them. This window steps aside meanwhile; \"Lock position\" in the small box that takes its place locks them and brings the window back.")
	Tip(frame.hideList, "Boss list", "Hides the list on the left, so the track gets the whole width. Click again to show it.")
	Tip(sidebar.import, "Import from text", "Paste a timeline or raid note that somebody exported from this addon, or a plan exported as text from a raid planner such as Viserio (it becomes a raid note).")
	Tip(sidebar.roster, "Raid roster", "Your own lists of raiders (name, class, role). A new raid note starts with the players of the active roster. Rosters stay on this account; only a note's own player list is sent.")
	Tip(header.enabled, "Active", "An active timeline or note runs by itself when its fight starts. Switch it off to keep it without using it. It also has to be for your current spec. For a boss and difficulty one of your own timelines can be active, and one raid note: making another one active switches the earlier one off.")
	Tip(header.play, "Play / Start", "Play runs the timeline now, as a test; click again to stop it. Closing the window stops it too; \"Minimize\" keeps it running. On a custom timeline the button is Start: it starts the timeline for real, this window steps aside, and a small box on screen has pause, stop, start over and \"Open\" to bring the window back.")
	Tip(header.send, "Send to raid", "Sends this note to everyone in your group who has the addon. It replaces their copy; their own spell choices are kept. Must be done before the pull: the game blocks addon messages during a boss fight.")
	Tip(header.errors, "Errors", "Something in this note does not add up: a cooldown planned again before it is ready, a cooldown planned for a player who cannot cast it in their role, or (in a group) a player who is not there. Click to see what, and to tick a talent that explains it. Worth a look before you send the note.")
	Tip(header.export, "Export", "Shows the timeline as text to copy, for somebody to paste into Import from text. A raid note comes in the format raid planners and raid note addons read, with the addon's own format one click away.")
	Tip(header.delete, "Delete", "Deletes this timeline or note for good, after a question.")
	Tip(header.spec, "Spec", "The spec this timeline is for. It runs only while you are in that spec; \"All specs\" runs always.")
	Tip(header.noteButtons[3], "Raid event", "A call for the whole raid, a role or one player: Defensive, Big defensive, Use CDs, Healthstone, Health potion or \"Don't use ... CDs\" (1.5, 2 or 3 minutes). Each player is shown their own spell for it, by their order on the Cooldowns tab (Healthstone and Health potion are fixed).")
	Tip(header.noteButtons[4], "Note text", "A free text shown at a time, to everyone, a role or one player.")
	Tip(header.noteButtons[5], "Players", "The players of this note (sent with it): add them from a raid roster, set spec and talents that change a cooldown, or swap one player for another.")
	Tip(phaseBar.add, "Add a phase", "Splits the fight after the phase on screen. Each phase has its own clock from 0:00 and starts when the boss mod reports the next stage (a phase on a timer starts by the fight's clock instead).")
	Tip(phaseBar.remove, "Remove the phase", "Removes the phase on screen and what is planned in it, after a question.")

	-- The tab that was open last time; Cooldowns the first time.
	sidebarMode = ns.db.editor.tab == "note" and "note" or "my"
	local opened = ns.db.editor.opened or "cooldowns"
	ShowTab(sidebarMode)
	if opened == "cooldowns" then ShowTab("cooldowns") end
end

--------------------------------------------------------------------------------
-- Public
--

--- The phase new entries go into (raid timelines and notes), else nil.
function Editor:GetPhase(timeline)
	if timeline and ns.IsPhased(timeline) and timeline == selectedTimeline then return selectedPhase end
	return nil
end

function Editor:SelectTimeline(timeline)
	if timeline ~= selectedTimeline then selectedPhase, scrollX = 1, 0 end
	selectedTimeline = timeline
	selectedEntry = nil
	ns.db.editor.selected = timeline and timeline.id or nil
	if timeline then
		-- A raid note belongs to the Raid Note tab, anything else to My Timeline.
		sidebarMode = ModeOf(timeline)
		ns.db.editor.tab = sidebarMode
		-- Its boss opens in the list, so that what was selected (or just imported) is in view.
		if timeline.encounterID then expandedBoss = timeline.encounterID end
		-- (A note saved from the Generate tab opens under Raid Note.)
		if frame and (shownTab == "my" or shownTab == "note" or shownTab == "generate") and shownTab ~= sidebarMode then
			ShowTab(sidebarMode)
		end
	end
	ns.db.editor.tabSelected = ns.db.editor.tabSelected or {}
	ns.db.editor.tabSelected[sidebarMode] = timeline and timeline.id or nil
	self:Refresh()
end

--- Select an entry. While dragging (fromDrag) only cheap updates run, so the
--- marker being dragged is not rebuilt under the cursor.
function Editor:SelectEntry(entry, fromDrag)
	selectedEntry = entry
	if entry and not entry.auto and selectedTimeline and ns.IsPhased(selectedTimeline) then
		selectedPhase = entry.phase or 1
	end
	if not fromDrag then revealEntry = entry end
	if fromDrag then
		RefreshDetail()
		RefreshList()
		for _, m in ipairs(markers) do
			if m:IsShown() then
				if m.entry == entry then
					m.border:SetColorTexture(0.949, 0.722, 0.294, 1)
				else
					local laneColor = LaneColor(m.lane)
					m.border:SetColorTexture(laneColor[1], laneColor[2], laneColor[3], 1)
				end
			end
		end
	else
		self:Refresh()
	end
end

function Editor:Refresh()
	if not frame or not frame:IsShown() then return end
	if selectedTimeline and not ns.GetTimelineById(selectedTimeline.id) then
		selectedTimeline, selectedEntry = nil, nil
	end
	-- The selected entry may be gone: removed, or replaced by an updated note.
	local tl = selectedTimeline
	if selectedEntry and tl then
		local found = false
		for _, e in ipairs(tl.entries) do
			if e == selectedEntry then found = true end
		end
		for _, e in ipairs(tl.autos or {}) do
			if e == selectedEntry then found = true end
		end
		if not found then selectedEntry = nil end
	end
	ApplyLayout()
	RefreshSidebar()
	RefreshHeader()
	UpdateHint()
	RefreshTrack()
	RefreshList()
	RefreshDetail()
end

function Editor:IsShown()
	return frame ~= nil and frame:IsShown()
end

function Editor:Toggle()
	if not frame then Build() end
	if frame:IsShown() then
		frame:Hide()
		return
	end
	if not selectedTimeline then
		selectedTimeline = ns.GetTimelineById(ns.db.editor.selected)
		if selectedTimeline and ModeOf(selectedTimeline) ~= sidebarMode then
			sidebarMode = ModeOf(selectedTimeline)
			if shownTab == "my" or shownTab == "note" then ShowTab(sidebarMode) end
		end
	end
	frame:Show()
	self:Refresh()
	ns.Tour.Offer() -- the first time only
end

--- Shows a tab of the window by its name ("cooldowns", "my", "note", "generate",
--- "settings", "audio", "about"); for the tour.
function Editor.ShowTab(name)
	if frame then ShowTab(name) end
end

ns:OnInit(function()
	ns:Listen("RUN_STARTED", function() Editor:Refresh() end)
	ns:Listen("RUN_STOPPED", function() Editor:Refresh() end)
	ns:Listen("TIMELINES_CHANGED", function() Editor:Refresh() end)
	-- Item names arrive asynchronously; redraw so "Item 12345" becomes the real name.
	ns:On("GET_ITEM_INFO_RECEIVED", function() Editor:Refresh() end)
end)
