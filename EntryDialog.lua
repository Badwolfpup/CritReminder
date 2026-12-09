-- EntryDialog: the small window that chooses WHAT an entry of an own timeline is: an
-- offensive, defensive or utility spell, a utility item, or a text. Only icons in a grid
-- (the tooltip has the name); a click adds the entry, or changes the one being edited.
-- Everything else about an entry (time, fixed or automatic, warnings, sound, display
-- text) is edited in the panel on the right of the editor.
local _, ns = ...

local Dialog = {}
ns.EntryDialog = Dialog

-- Tabs. Offensive, defensive and utility spells are all spell entries; they differ in
-- entry.role ("def", "util") and in the lane of the track they sit on. The utility tab
-- also holds the items (on-use trinkets and potions). `spells` = the role letter of the
-- spells listed on the tab (GameData.spellRoles).
local KINDS = {
	{ key = "off", label = "Offensive", kind = "spell", spells = "o",
		help = "Spells that raise your damage. For healers: healing cooldowns and externals, cast to save others." },
	{ key = "def", label = "Defensive", kind = "spell", spells = "d",
		help = "A moment to use a defensive (a spell you cast to save yourself). You list up to three, in order; in the fight you are told the first one that is ready." },
	{ key = "item", label = "Utility", kind = "item", spells = "u",
		help = "Spells that help the group without raising damage or healing, on-use trinkets and potions." },
	{ key = "text", label = "Text", kind = "text",
		help = "A message of your own, shown at the time you set. For example \"Move to green\"." },
}
local TAB = {}
for _, k in ipairs(KINDS) do TAB[k.key] = k end

--- What each tab is for: { label, help } by tab key ("off", "def", "item", "text").
Dialog.TABS = TAB

--- Tab of an entry: "off", "def", "item" (utility spells and items) or "text".
function Dialog.TabOf(entry)
	if entry.kind == "spell" then
		return (entry.role == "def" and "def") or (entry.role == "util" and "item") or "off"
	end
	return entry.kind
end

--- entry.role of a spell entry on `tab`.
function Dialog.RoleOf(tab)
	return (tab == "def" and "def") or (tab == "item" and "util") or nil
end

local win, grid, kindButtons, idRow, idBox, textRow, textBox, colorSwatch
local addButton, errorText
local draft, editing, timeline
local spellOptions, showAllCheck, showHiddenCheck, autoCheck
local trackAuto = false -- "Track automatically" ticked: the spell is added without a time
local showAll, showHidden = false, false -- spell list filters; kept while the game runs

--------------------------------------------------------------------------------
-- Refresh
--

--- Fill the grid for the current tab: the spells sorted under it, and on the utility tab
--- the items first.
local function PopulateGrid(keepScroll)
	local groups = {}
	if draft.tab == "item" then
		for _, group in ipairs(ns.Pickers.ItemGroups({ hidden = showHidden })) do
			group.kind = "item"
			table.insert(groups, group)
		end
	end
	if draft.slot then
		-- A place in a defensive's list can also be a healthstone or a potion.
		local ids = {}
		for _, code in ipairs(ns.DefensiveItems()) do table.insert(ids, -code) end
		table.insert(groups, { title = "Healthstone and potions in bags", ids = ids, kind = "item" })
	end
	for _, group in ipairs(ns.Pickers.SpellGroups({ all = showAll, hidden = showHidden, role = TAB[draft.tab].spells })) do
		group.kind = "spell"
		table.insert(groups, group)
	end
	grid:Populate(TAB[draft.tab].kind, groups, keepScroll)
	if draft.kind == "spell" and ns.DefItem(draft.spellID) then
		grid:SetSelected(ns.DefItem(draft.spellID), "item")
	elseif draft.kind == "spell" then
		grid:SetSelected(draft.spellID, "spell")
	else
		grid:SetSelected(draft.itemID, "item")
	end
end

local function RefreshKind()
	for _, b in ipairs(kindButtons) do
		b:SetSelected(b.tab == draft.tab)
		b:SetShown(not draft.slot) -- a place in a defensive's list holds defensives only
	end
	local isText = draft.tab == "text"
	grid.frame:SetShown(not isText)
	idRow:SetShown(not isText)
	spellOptions:SetShown(not isText)
	textRow:SetShown(isText)
	addButton:SetShown(isText)
	-- Only a new offensive spell can be tracked automatically.
	autoCheck:SetShown(draft.tab == "off" and not editing)
	autoCheck:Refresh()
	if isText then
		draft.color = draft.color or { 1, 1, 1 }
		textBox:SetValue(draft.text or "")
		colorSwatch:Refresh()
	else
		PopulateGrid()
		idBox:SetText("")
	end
end

--------------------------------------------------------------------------------
-- Commit
--

--- Add the entry, or change what the edited entry is. `kind` is "spell", "item" or "text".
local function Commit(kind)
	local role = kind == "spell" and Dialog.RoleOf(draft.tab) or nil
	local entry = editing
	if entry and draft.slot then
		-- A place in the list of a defensive. A spell already in the list changes places.
		local list = ns.Defensives(entry)
		local slot = math.min(draft.slot, #list + 1)
		local at
		for i, id in ipairs(list) do
			if id == draft.spellID then at = i end
		end
		if at then
			if list[slot] then list[at], list[slot] = list[slot], list[at] end
		else
			list[slot] = draft.spellID
		end
		ns.SetDefensives(entry, list)
	elseif entry then
		if entry.auto then
			-- An automatic entry stays a spell, and each spell is tracked once.
			if kind ~= "spell" then
				errorText:SetText("Only spells can be tracked automatically.")
				return
			end
			local other = ns.Tracker.FindAuto(timeline, draft.spellID)
			if other and other ~= entry then
				errorText:SetText("This spell is already tracked automatically in this timeline.")
				return
			end
		end
		entry.kind, entry.role = kind, role
		if role ~= "def" then entry.alts = nil end
		if kind == "spell" then
			entry.spellID, entry.itemID, entry.text, entry.color = draft.spellID, nil, nil, nil
		elseif kind == "item" then
			entry.itemID, entry.spellID, entry.text, entry.color = draft.itemID, nil, nil, nil
		else
			entry.text, entry.color = draft.text, draft.color
			entry.spellID, entry.itemID, entry.label = nil, nil, nil
		end
	elseif trackAuto and draft.tab == "off" and kind == "spell" then
		-- No fixed time: reminded each time the cooldown is ready. One per spell.
		if ns.Tracker.FindAuto(timeline, draft.spellID) then
			errorText:SetText("This spell is already tracked automatically in this timeline.")
			return
		end
		entry = ns.Tracker.AddAuto(timeline, { spellID = draft.spellID })
	else
		entry = { kind = kind, time = draft.time, phase = draft.phase, role = role }
		if kind == "spell" then
			entry.spellID = draft.spellID
		elseif kind == "item" then
			entry.itemID = draft.itemID
		else
			entry.text, entry.color = draft.text, draft.color
		end
		ns.AddEntry(timeline, entry)
	end
	win:Hide()
	ns.Editor:SelectEntry(entry)
end

--- An icon was clicked (`kind` from the icon), or an ID typed (the tab's kind).
local function Choose(id, kind)
	kind = kind or TAB[draft.tab].kind
	if draft.slot and kind == "item" then
		id, kind = -id, "spell" -- an item in a defensive's list (ns.DefItem)
	end
	draft.kind = kind
	if kind == "spell" then draft.spellID = id else draft.itemID = id end
	Commit(kind)
end

local function AddText()
	draft.text = textBox:GetText()
	if draft.text == "" then
		errorText:SetText("Enter a text.")
		return
	end
	draft.kind = "text"
	Commit("text")
end

--------------------------------------------------------------------------------
-- Build
--

local function Build()
	local W = ns.W
	win = W.Window("CritReminderEntryDialog", "", 450, 452)
	win:SetFrameStrata("DIALOG")

	-- Type buttons
	kindButtons = {}
	local prev
	for _, k in ipairs(KINDS) do
		local b = W.Button(win, k.label, 90, 22, function(self)
			if draft.tab == self.tab then return end
			draft.tab = self.tab
			errorText:SetText("")
			RefreshKind()
		end)
		b.tab = k.key
		b:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(k.label, 1, 1, 1)
			GameTooltip:AddLine(k.help, 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		b:HookScript("OnLeave", GameTooltip_Hide)
		if prev then
			b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
		else
			b:SetPoint("TOPLEFT", 16, -40)
		end
		table.insert(kindButtons, b)
		prev = b
	end

	-- Icon grid: a click chooses.
	grid = ns.Pickers.CreateGrid(win, 250, Choose)
	grid.frame:SetPoint("TOPLEFT", 18, -76)

	idRow = CreateFrame("Frame", nil, win)
	idRow:SetSize(400, 24)
	idRow:SetPoint("TOPLEFT", grid.frame, "BOTTOMLEFT", -2, -8)
	local idLabel = W.Label(idRow, "Or ID:")
	idLabel:SetPoint("LEFT")
	idBox = W.EditBox(idRow, 90)
	idBox:SetNumeric(true)
	idBox:SetPoint("LEFT", idLabel, "RIGHT", 10, 0)
	local useId = W.Button(idRow, "Use ID", 90, 22, function()
		local id = tonumber(idBox:GetText())
		idBox:ClearFocus()
		if id then Choose(id) end
	end)
	useId:SetPoint("LEFT", idBox, "RIGHT", 6, 0)
	idBox:SetScript("OnEnterPressed", function() useId:Click() end)

	-- List filters. Right-click a spell (saved per class) or an item to hide it from the list.
	spellOptions = CreateFrame("Frame", nil, win)
	spellOptions:SetSize(400, 20)
	spellOptions:SetPoint("TOPLEFT", idRow, "BOTTOMLEFT", 0, -8)
	showAllCheck = W.Checkbox(spellOptions, "Show all spells", function() return showAll end, function(v)
		showAll = v
		PopulateGrid()
	end)
	showAllCheck:SetPoint("LEFT")
	showHiddenCheck = W.Checkbox(spellOptions, "Show hidden", function() return showHidden end, function(v)
		showHidden = v
		PopulateGrid()
	end)
	showHiddenCheck:SetPoint("LEFT", showAllCheck, "LEFT", 140, 0)
	local hideHint = W.Label(spellOptions, "Right-click hides", "GameFontDisableSmall")
	hideHint:SetPoint("LEFT", showHiddenCheck, "LEFT", 120, 0)
	grid.onRightClick = function(id, kind)
		if kind == "spell" then
			ns.Pickers.SetHidden(id, not ns.Pickers.IsHidden(id))
			PopulateGrid(true)
		elseif not ns.ItemSlot(id) then -- the trinket slots themselves always stay
			ns.Pickers.SetItemHidden(id, not ns.Pickers.IsItemHidden(id))
			PopulateGrid(true)
		end
	end
	grid.rightClickHint = function(id, kind)
		local hidden
		if kind == "spell" then
			hidden = ns.Pickers.IsHidden(id)
		elseif ns.ItemSlot(id) then
			return nil
		else
			hidden = ns.Pickers.IsItemHidden(id)
		end
		return hidden and "Right-click to show again" or "Right-click to hide from this list"
	end

	-- Text + color (text entries)
	textRow = CreateFrame("Frame", nil, win)
	textRow:SetSize(400, 120)
	textRow:SetPoint("TOPLEFT", 16, -80)
	local textLabel = W.Label(textRow, "Text to show (for example \"Move to green\"):")
	textLabel:SetPoint("TOPLEFT")
	textBox = W.EditBox(textRow, 390)
	textBox:SetPoint("TOPLEFT", textLabel, "BOTTOMLEFT", 4, -6)
	textBox:SetScript("OnEnterPressed", AddText)
	colorSwatch = W.ColorSwatch(textRow, "Text color", function()
		if not draft then return nil end
		draft.color = draft.color or { 1, 1, 1 }
		return draft.color
	end)
	colorSwatch:SetPoint("TOPLEFT", textBox, "BOTTOMLEFT", -4, -12)

	errorText = W.Label(win, "", "GameFontRedSmall")
	errorText:SetPoint("BOTTOMLEFT", 18, 58)
	errorText:SetWidth(414)

	-- Handles for /dump debugging and the UI smoke test.
	win.textBox, win.grid = textBox, grid
	win.showAllCheck, win.showHiddenCheck = showAllCheck, showHiddenCheck

	W.Footer(win)
	local cancel = W.Button(win, "Cancel", 90, 24, function() win:Hide() end)
	cancel:SetPoint("BOTTOMRIGHT", -16, 14)
	autoCheck = W.Checkbox(win, "Track automatically (no fixed time)", function() return trackAuto end, function(v)
		trackAuto = v
		errorText:SetText("")
	end)
	autoCheck:SetPoint("BOTTOMLEFT", 16, 16)
	autoCheck:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Track automatically", 1, 1, 1)
		GameTooltip:AddLine("Tick this before you click a spell: it is not put on the timeline. Instead you are reminded each time its cooldown is ready, counted from when you use it. Leave it off to put the spell on the timeline at a fixed time.", 0.7, 0.7, 0.7, true)
		GameTooltip:Show()
	end)
	autoCheck:HookScript("OnLeave", GameTooltip_Hide)
	win.autoCheck = autoCheck
	addButton = W.Button(win, "Add text", 110, 24, AddText, "primary")
	addButton:SetPoint("RIGHT", cancel, "LEFT", -6, 0)
end

--------------------------------------------------------------------------------
-- Public
--

--- Open to add an entry on tab `kind` ("off", "def", "item", "text"; "spell" = "off") at
--- `defaultTime` in `tl`, or to change what `entry` is (kind ignored). With `slot` (1-3):
--- to choose the spell at that place in the list of the defensive `entry`.
function Dialog:Open(tl, kind, entry, defaultTime, slot)
	if not win then Build() end
	timeline = tl
	editing = entry
	if entry and slot then
		draft = { tab = "def", kind = "spell", slot = slot, spellID = ns.Defensives(entry)[slot] }
	elseif entry then
		draft = { tab = Dialog.TabOf(entry), kind = entry.kind, spellID = entry.spellID, itemID = entry.itemID, text = entry.text }
		if entry.color then draft.color = { entry.color[1], entry.color[2], entry.color[3] } end
	else
		local tab = kind == "spell" and "off" or kind
		draft = { tab = tab, kind = TAB[tab].kind, time = defaultTime or 30, phase = ns.Editor:GetPhase(tl) }
	end
	win.title:SetText(slot and ("Choose defensive " .. slot) or entry and "Change what this event is" or "Add an event")
	addButton:SetText(entry and "Save text" or "Add text")
	errorText:SetText("")
	trackAuto = false
	win:Show()
	RefreshKind()
end

ns:OnInit(function()
	-- The timeline was deleted, or the entry being changed is gone.
	ns:Listen("TIMELINES_CHANGED", function()
		if not win or not win:IsShown() then return end
		if ns.GetTimelineById(timeline.id) ~= timeline then win:Hide() end
	end)
end)
