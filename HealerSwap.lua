-- Healer swap (docs/plan-healer-change.html, step 2): a healer of a raid note is replaced
-- by a healer of another class or spec. The note's author chooses between proposals and
-- sees each one before anything is saved (the user, 2026-12-15):
--   Straight swap      the new healer's cooldowns where the old one's were (Cover.Straight);
--                      shown as the old healer's row over the new healer's, with a line of
--                      text for every place that could not be matched.
--   Re-arrange         every damage event keeps its number of healing cooldowns, by moving
--                      others' cooldowns where needed (Cover.Rearranged); so much can
--                      change that it is shown as the whole plan twice: new over old.
--   Generate new plan  the generator's rules with the new healer (Cover.Generated).
--   By hand            the old healer's healing cooldowns are taken out and the author
--                      builds the rest in the window: the new healer's cooldowns are
--                      dragged from a row of icons onto the plan, any healer's row can be
--                      dragged to another time, right-click takes a row away (Cover.ByHand).
local _, ns = ...

local HealerSwap = {}
ns.HealerSwap = HealerSwap

local WIDTH, HEIGHT = 1000, 600
local LABEL_W = 150
local TRACK_W = WIDTH - LABEL_W - 40
local ROW_H, ICON = 22, 18
local MODES = {
	{ key = "straight", label = "Straight swap", tip = "The new healer's healing cooldowns where the old healer's were, the ones on a damage event first. Nobody else's rows are touched." },
	{ key = "rearranged", label = "Re-arrange", tip = "Every damage event keeps as many healing cooldowns as it had. Where the new healer cannot cover one, a healing cooldown of another healer that is on no event is moved there, or one from an event that has more than before. Much can change: the new plan is shown over the old." },
	{ key = "generated", label = "Generate new plan", tip = "A new plan of healing and raid cooldowns by the rules of Generate Note, with the new healer. The note's calls, texts and externals are kept." },
	{ key = "hand", label = "By hand", tip = "The old healer's healing cooldowns are taken out and you build the rest here. Drag one of the new healer's cooldowns from the row of icons onto the plan. Drag any healer's cooldown to another time. Right-click takes a cooldown away. A red frame: the cooldown is used again before it is back." },
}

local win, note, oldName, newPlayer, mode, proposal
local hand -- the by-hand proposal, kept while the window is open
local dragging -- { entry } or { spellID }: what the mouse holds
local pools = {}

local function Take(kind, make)
	local pool = pools[kind]
	if not pool then
		pool = { used = 0 }
		pools[kind] = pool
	end
	pool.used = pool.used + 1
	local item = pool[pool.used]
	if not item then
		item = make()
		pool[pool.used] = item
	end
	item:Show()
	return item
end

local function Release()
	for _, pool in pairs(pools) do
		for i = 1, #pool do pool[i]:Hide() end
		pool.used = 0
	end
end

local function Length()
	local phases = ns.GetPhases(note)
	return math.max(60, ns.PhaseStart(note, #phases) + (ns.PhaseLength(note, #phases) or 0))
end

local function X(phase, time)
	return (ns.PhaseStart(note, phase or 1) + time) / Length() * TRACK_W
end

local function Shown(phase, time)
	return ns.FormatTime(time + ns.PhaseOffset(note, phase or 1))
end

--- Seconds into the fight -> phase and seconds into it.
local function PhaseAt(seconds)
	local phases = ns.GetPhases(note)
	local phase = 1
	for i = 1, #phases do
		if ns.PhaseStart(note, i) <= seconds then phase = i end
	end
	return phase, math.max(0, math.floor(seconds - ns.PhaseStart(note, phase) + 0.5))
end

--- By hand: a row to another time, a new row for the new healer, a row away.
function HealerSwap.Place(entry, seconds)
	entry.movedFrom, entry.movedPhase = entry.movedFrom or entry.time, entry.movedPhase or entry.phase
	entry.phase, entry.time = PhaseAt(math.max(0, math.min(Length() - 1, seconds)))
	HealerSwap:Refresh()
end

function HealerSwap.Add(spellID, seconds)
	if not hand then return end
	local phase, time = PhaseAt(math.max(0, math.min(Length() - 1, seconds)))
	local entry = { kind = "cd", spellID = spellID, who = newPlayer.name, phase = phase, time = time, new = true }
	table.insert(hand.entries, entry)
	HealerSwap:Refresh()
	return entry
end

function HealerSwap.Remove(entry)
	if not hand then return end
	for i, e in ipairs(hand.entries) do
		if e == entry then table.remove(hand.entries, i) end
	end
	HealerSwap:Refresh()
end

--- Where the mouse is on the track, in seconds into the fight; nil outside it.
local function CursorSeconds()
	local x = GetCursorPosition() / win.track:GetEffectiveScale()
	local left = win.track:GetLeft()
	if not left or x < left - 4 or x > left + TRACK_W + 4 then return nil end
	return (x - left) / TRACK_W * Length()
end

local function Drop()
	local held = dragging
	dragging = nil
	if not held or mode ~= "hand" then return end
	local seconds = CursorSeconds()
	if not seconds then return end
	if held.entry then HealerSwap.Place(held.entry, seconds) else HealerSwap.Add(held.spellID, seconds) end
end

--- The proposal for the chosen kind, or nil and why not.
function HealerSwap.Proposal(forNote, old, new, kind)
	if kind == "rearranged" then return ns.Cover.Rearranged(forNote, old, new) end
	if kind == "generated" then return ns.Cover.Generated(forNote, old, new) end
	return ns.Cover.Straight(forNote, old, new)
end

--- The healers' rows of a set of entries: { { name, entries } } in the note's player order.
local function Rows(entries, only)
	local by, order = {}, {}
	for _, e in ipairs(entries) do
		if e.kind == "cd" and e.who and ns.Cover.IsHealing(e.spellID) then
			local short = ns.Notes.ShortName(e.who)
			if not only or only == short then
				if not by[short] then
					by[short] = {}
					table.insert(order, short)
				end
				table.insert(by[short], e)
			end
		end
	end
	table.sort(order)
	local rows = {}
	for _, short in ipairs(order) do table.insert(rows, { name = short, entries = by[short] }) end
	return rows
end

local function DrawRow(y, label, entries, dim, live)
	local W = ns.W
	local text = Take("label", function()
		local fs = W.Label(win.track, "")
		fs:SetWidth(LABEL_W - 8)
		fs:SetWordWrap(false)
		return fs
	end)
	text:ClearAllPoints()
	text:SetPoint("TOPLEFT", win.track, "TOPLEFT", -LABEL_W, -y - 3)
	text:SetText(label)
	for _, e in ipairs(entries) do
		local icon = Take("icon", function()
			local button = W.IconButton(win.track, ICON)
			button.mark = W.Border(button, W.C.accent)
			button:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:AddLine(self.tipTitle, 1, 1, 1)
				GameTooltip:AddLine(self.tipBody, W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
				GameTooltip:Show()
			end)
			button:SetScript("OnLeave", GameTooltip_Hide)
			button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			button:SetScript("OnMouseDown", function(self, mouse)
				if mouse == "LeftButton" and (self.live or self.kit) then dragging = self.live and { entry = self.entry } or { spellID = self.kit } end
			end)
			button:SetScript("OnMouseUp", function(self, mouse)
				if mouse == "RightButton" and self.live then HealerSwap.Remove(self.entry) else Drop() end
			end)
			return button
		end)
		icon:ClearAllPoints()
		icon:SetPoint("TOPLEFT", win.track, "TOPLEFT", e.paletteX or X(e.phase, e.time), -y - 2)
		icon.icon:SetTexture(C_Spell.GetSpellTexture(e.spellID))
		icon:SetAlpha(dim and 0.45 or 1)
		icon.entry, icon.live, icon.kit = e, live and not e.paletteX or nil, e.paletteX and e.spellID or nil
		local changed = not dim and (e.new or e.movedFrom ~= nil)
		local clash = live and not e.paletteX and ns.Cover.Clash(note, proposal, e)
		icon.mark:SetColor(clash and W.C.danger or (changed and W.C.accent or W.C.border))
		icon.tipTitle = (C_Spell.GetSpellName(e.spellID) or "Spell") .. (e.paletteX and "" or ("  " .. Shown(e.phase, e.time)))
		icon.tipBody = (e.paletteX and "Drag it onto the plan." or ns.Notes.ShortName(e.who or "?"))
			.. (clash and "\nUsed again before it is back." or "")
			.. (live and not e.paletteX and "\nDrag to move. Right-click takes it away." or "")
			.. (e.new and not dim and "\nNew in this proposal." or "")
			.. (e.movedFrom and not dim and ("\nMoved from " .. Shown(e.movedPhase, e.movedFrom) .. ".") or "")
	end
	return y + ROW_H
end

local function DrawHeading(y, textValue)
	local fs = Take("heading", function() return ns.W.Label(win.track, "", "GameFontDisableSmall") end)
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", win.track, "TOPLEFT", -LABEL_W, -y - 4)
	fs:SetText(textValue)
	return y + ROW_H - 4
end

local function DrawEvents(height)
	local W = ns.W
	for _, event in ipairs(ns.Cover.Events(note)) do
		if not event.group or event.group == 1 then
			local band = Take("band", function()
				local frame = CreateFrame("Frame", nil, win.track)
				frame.fill = frame:CreateTexture(nil, "BACKGROUND")
				frame.fill:SetAllPoints()
				return frame
			end)
			local colour = event.level == "extreme" and W.C.danger or W.C.gold
			band.fill:SetColorTexture(colour[1], colour[2], colour[3], 0.18)
			band:ClearAllPoints()
			band:SetPoint("TOPLEFT", win.track, "TOPLEFT", X(event.phase, event.time), 0)
			band:SetSize(math.max(3, X(event.phase, event.stop) - X(event.phase, event.time)), height)
		end
	end
end

--- The lines under the buttons: what could not be matched and where an event is short.
function HealerSwap.Summary(forNote, p, kind)
	local lines = {}
	local new = ns.Notes.ShortName(p.newPlayer.name)
	local old = ns.Notes.ShortName(p.oldName)
	if kind == "straight" then
		for _, e in ipairs(p.unmatched) do
			table.insert(lines, ("%s: %s has no cooldown where %s had %s."):format(
				ns.FormatTime(e.time + ns.PhaseOffset(forNote, e.phase or 1)), new, old, C_Spell.GetSpellName(e.spellID) or "a cooldown"))
		end
	end
	if kind == "straight" then
		-- A major cooldown that could only be matched with a minor one.
		for _, e in ipairs(p.entries) do
			if e.lesser and e.instead then
				table.insert(lines, ("%s: %s (major) could only be matched with %s (minor)."):format(
					ns.FormatTime(e.time + ns.PhaseOffset(forNote, e.phase or 1)),
					C_Spell.GetSpellName(e.instead.spellID) or "a cooldown", C_Spell.GetSpellName(e.spellID) or "a cooldown"))
			end
		end
	else
		for _, s in ipairs(ns.Cover.Lesser(forNote, p.entries)) do
			table.insert(lines, ("%s%s: %d major healing %s before, %d now (a minor one in its place)."):format(
				ns.FormatTime(s.event.time + ns.PhaseOffset(forNote, s.event.phase)), s.event.group and (", group " .. s.event.group) or "",
				s.had, s.had == 1 and "cooldown" or "cooldowns", s.has))
		end
	end
	for _, s in ipairs(p.short) do
		table.insert(lines, ("%s%s: %d healing %s short (%d before, %d now)."):format(
			ns.FormatTime(s.event.time + ns.PhaseOffset(forNote, s.event.phase)), s.event.group and (", group " .. s.event.group) or "",
			s.had - s.has, (s.had - s.has) == 1 and "cooldown" or "cooldowns", s.had, s.has))
	end
	if kind == "hand" then
		for _, e in ipairs(p.entries) do
			if e.kind == "cd" and ns.Cover.IsHealing(e.spellID) and ns.Cover.Clash(forNote, p, e) then
				table.insert(lines, ("%s: %s uses %s before it is back."):format(
					ns.FormatTime(e.time + ns.PhaseOffset(forNote, e.phase or 1)), ns.Notes.ShortName(e.who or "?"), C_Spell.GetSpellName(e.spellID) or "a cooldown"))
			end
		end
	end
	if #lines == 0 then table.insert(lines, "Every damage event has as many healing cooldowns as before.") end
	return lines
end

function HealerSwap:Refresh()
	if not win or not win:IsShown() then return end
	local W = ns.W
	Release()
	local old, new = ns.Notes.ShortName(oldName), ns.Notes.ShortName(newPlayer.name)
	win.title:SetText(("Replace %s with %s - %s"):format(old, new, note.name))
	for _, button in ipairs(win.modes) do button:SetSelected(button.mode == mode) end
	local err
	if mode == "hand" then
		hand = hand or ns.Cover.ByHand(note, oldName, newPlayer)
		hand.short = ns.Cover.Short(note, hand.entries)
		proposal = hand
	else
		proposal, err = HealerSwap.Proposal(note, oldName, newPlayer, mode)
	end
	win.use:SetEnabled(proposal ~= nil)
	if not proposal then
		win.summary:SetText(err or "No proposal.")
		win.summary:SetTextColor(W.C.dangerText[1], W.C.dangerText[2], W.C.dangerText[3])
		return
	end
	local lines = HealerSwap.Summary(note, proposal, mode)
	local fine = #proposal.short == 0 and (mode ~= "straight" or #proposal.unmatched == 0) and (mode ~= "hand" or #lines == 1)
	if #lines > 6 then
		local more = #lines - 5
		for i = #lines, 6, -1 do table.remove(lines, i) end
		table.insert(lines, ("... and %d more."):format(more))
	end
	win.summary:SetText(table.concat(lines, "\n"))
	local colour = fine and W.C.text or W.C.dangerText
	win.summary:SetTextColor(colour[1], colour[2], colour[3])

	local y = 0
	if mode == "straight" then
		-- The old healer's row over the new healer's.
		local before = Rows(note.entries, old)[1]
		local after = Rows(proposal.entries, new)[1]
		y = DrawRow(y, old .. " (before)", before and before.entries or {}, true)
		y = DrawRow(y, new, after and after.entries or {}, false)
		y = DrawHeading(y, "The other healers are as they were:")
		for _, row in ipairs(Rows(proposal.entries)) do
			if row.name ~= new then y = DrawRow(y, row.name, row.entries, false) end
		end
	else
		-- The whole plan twice: the new one over the one in the note.
		local live = mode == "hand"
		y = DrawHeading(y, live and "New plan: drag a cooldown to move it, right-click takes it away." or "New plan (changed rows have a bright frame):")
		local rows, hasNew = Rows(proposal.entries), false
		for _, row in ipairs(rows) do
			if row.name == new then hasNew = true end
		end
		if live and not hasNew then table.insert(rows, 1, { name = new, entries = {} }) end
		for _, row in ipairs(rows) do y = DrawRow(y, row.name, row.entries, false, live) end
		if live then
			-- The new healer's cooldowns, to drag onto the plan.
			local kit = {}
			for i, spellID in ipairs(ns.Cover.Kit(note, newPlayer)) do
				table.insert(kit, { spellID = spellID, who = newPlayer.name, paletteX = (i - 1) * (ICON + 6), phase = 1, time = 0 })
			end
			y = DrawRow(y + 6, new .. "'s cooldowns:", kit, false, true)
		end
		y = DrawHeading(y + 6, "The note as it is:")
		for _, row in ipairs(Rows(note.entries)) do y = DrawRow(y, row.name, row.entries, true) end
	end
	DrawEvents(y)
	win.track:SetHeight(math.max(y, ROW_H))
end

function HealerSwap:Open(forNote, old, new)
	local W = ns.W
	note, oldName, newPlayer, mode = forNote, old, new, "straight"
	hand, dragging = nil, nil
	if not win then
		win = W.Window("CritReminderHealerSwap", "Replace healer", WIDTH, HEIGHT)
		W.Over(win)
		win:SetFrameStrata("DIALOG")
		win.info = W.Label(win, "A healer of another class or spec has other cooldowns. Look at each proposal; nothing is saved until \"Use this\". The gold and red bands are the boss's damage events.", "GameFontDisableSmall")
		win.info:SetPoint("TOPLEFT", 16, -36)
		win.info:SetWidth(WIDTH - 32)
		win.modes = {}
		for i, m in ipairs(MODES) do
			local button = W.Button(win, m.label, 150, 24, function()
				mode = m.key
				HealerSwap:Refresh()
			end)
			button.mode = m.key
			button:SetPoint("TOPLEFT", 16 + (i - 1) * 156, -62)
			button:SetWidth(150)
			ns.Editor.Tip(button, m.label, m.tip)
			win.modes[i] = button
		end
		win.summary = W.Label(win, "")
		win.summary:SetPoint("TOPLEFT", 16, -96)
		win.summary:SetWidth(WIDTH - 32)
		win.summary:SetJustifyV("TOP")
		win.summary:SetHeight(92)
		win.track = CreateFrame("Frame", nil, win)
		win.track:SetPoint("TOPLEFT", 16 + LABEL_W, -196)
		win.track:SetSize(TRACK_W, ROW_H)
		-- A drag that ends beside an icon still lands.
		win:HookScript("OnMouseUp", function() Drop() end)
		W.Footer(win)
		win.use = W.Button(win, "Use this", 110, 24, function()
			if not proposal or not ns.Notes.IsAuthor(note) then return end
			ns.Cover.Apply(note, proposal)
			ns:Send("TIMELINES_CHANGED")
			ns.Print(("\"%s\": %s has taken %s's place. \"Players...\" has a button to go back."):format(
				note.name, ns.Notes.ShortName(newPlayer.name), ns.Notes.ShortName(oldName)))
			win:Hide()
		end, "primary")
		win.use:SetPoint("BOTTOMRIGHT", -16, 14)
		ns.Editor.Tip(win.use, "Use this", "Saves the proposal that is shown into the note. The note as it was is kept: \"Players...\" has a button to go back to it. Send the note to the raid afterwards.")
		local cancel = W.Button(win, "Cancel", 90, 24, function() win:Hide() end)
		cancel:SetPoint("RIGHT", win.use, "LEFT", -8, 0)
	end
	win:Show()
	HealerSwap:Refresh()
end

--- Healers who can take `player`'s place by this window: healers of `pool` of another
--- class or spec (the same class and spec is an ordinary swap) with no rows of their own.
function HealerSwap.Candidates(forNote, player, pool)
	local list, seen = {}, {}
	if player.role ~= "HEALER" then return list end
	for _, p in ipairs(pool) do
		local short = ns.Notes.ShortName(p.name)
		local same = p.class == player.class and (p.specID == player.specID or not p.specID or not player.specID)
		if p.role == "HEALER" and not seen[short] and short ~= ns.Notes.ShortName(player.name) and not same
			and #ns.Notes.EntriesFor(forNote, p.name) == 0 then
			seen[short] = true
			table.insert(list, p)
		end
	end
	return list
end

ns:OnInit(function()
	ns:Listen("TIMELINES_CHANGED", function()
		if win and win:IsShown() and note and not ns.GetTimelineById(note.id) then win:Hide() end
	end)
end)
