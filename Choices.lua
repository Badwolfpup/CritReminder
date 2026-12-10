-- Choices: "My spells" window for a raid note. Each player picks which of their own
-- spells a Defensive / Big defensive / Use CDs call means, per call or as a default
-- for their class. Choices are stored per note key and entry id, so they survive an
-- updated note from the raid leader.
local _, ns = ...

local Choices = {}
ns.Choices = Choices

local TEXT_ONLY = -1 -- a per-call choice meaning "show the text, no spell"
local ROW_H = 26
local CATEGORIES = { "defensive", "big", "offensive" }

local win, content, emptyText, defaultButtons
local rows = {}
local note
local showAll = false -- menus list only spells with a real cooldown unless ticked

local function ClassToken()
	local _, token = UnitClass("player")
	return token
end

local function CategoryLabel(category)
	for _, e in ipairs(ns.Notes.EVENTS) do
		if e.category == category then return e.label end
	end
	return category
end

local function SpellName(spellID)
	if ns.DefItem(spellID) then return select(2, ns.DefDisplay(spellID)) end
	return C_Spell.GetSpellName(spellID) or ("Spell " .. spellID)
end

--- Known spells suggested for a category, then the spellbook by line (filtered like the
--- spell picker: spells with a real cooldown, minus the ones the player has hidden).
local function Candidates(category)
	local suggested = {}
	local personal = ns.GameData.personal[ClassToken()]
	for _, id in ipairs(personal and personal[category] or {}) do
		if IsPlayerSpell(id) then table.insert(suggested, id) end
	end
	return suggested, ns.Pickers.SpellGroups({ all = showAll })
end

--- The player's own defensives for a Defensive or Big defensive call, in two lists: the
--- kind the call asks for first, the other kind after it (a player may want to save the
--- big one). Sorted by hand on the spell roles page: "s" small, "b" big, some are both.
function Choices.Defensives(category)
	local wanted, other = category == "big" and "b" or "s", category == "big" and "s" or "b"
	local first, second = {}, {}
	for _, group in ipairs(ns.Pickers.SpellGroups({ role = "d" })) do
		for _, id in ipairs(group.ids) do
			if ns.Pickers.HasRole(id, wanted) then
				table.insert(first, id)
			elseif ns.Pickers.HasRole(id, other) then
				table.insert(second, id)
			end
		end
	end
	return first, second
end

--- Fill a menu with spell radios for `category`. isSel(id) / set(id) as for CreateRadio.
local function SpellMenu(root, category, isSel, set)
	local suggested, groups = Candidates(category)
	if category == "defensive" or category == "big" then
		local first, second = Choices.Defensives(category)
		local big = category == "big"
		root:CreateTitle(big and "Big defensives: choose between these" or "Defensives: choose between these")
		if #first == 0 then root:CreateTitle("(none known)") end
		for _, id in ipairs(first) do
			root:CreateRadio(SpellName(id), isSel, set, id)
		end
		if #second > 0 then
			root:CreateTitle(big and "Smaller ones, to save the big" or "Big ones, if you would rather")
			for _, id in ipairs(second) do
				root:CreateRadio(SpellName(id), isSel, set, id)
			end
		end
	else
		root:CreateTitle("Suggested")
		if #suggested == 0 then root:CreateTitle("(none known)") end
		for _, id in ipairs(suggested) do
			root:CreateRadio(SpellName(id), isSel, set, id)
		end
	end
	if category == "defensive" or category == "big" then
		local items = root:CreateButton("Healthstone and potions")
		for _, code in ipairs(ns.DefensiveItems()) do
			items:CreateRadio(SpellName(code), isSel, set, code)
		end
	end
	for _, group in ipairs(groups) do
		if group.title ~= "Suggestions" and #group.ids > 0 then
			local sub = root:CreateButton(group.title)
			for _, id in ipairs(group.ids) do
				sub:CreateRadio(SpellName(id), isSel, set, id)
			end
		end
	end
end

local function DefaultText(category)
	local id = ns.Notes.GetDefault(category)
	return CategoryLabel(category) .. ": " .. (id and SpellName(id) or "text only")
end

local function ChoiceText(entry)
	local chosen = ns.Notes.GetChoice(note, entry)
	if chosen == TEXT_ONLY then return "Text only" end
	if chosen then return SpellName(chosen) end
	local category = ns.Notes.GetEvent(entry.event).category
	local default = ns.Notes.GetDefault(category)
	return "Default (" .. (default and SpellName(default) or "text") .. ")"
end

local function GetRow(index)
	local row = rows[index]
	if row then return row end
	local W = ns.W
	row = CreateFrame("Frame", nil, content)
	row:SetSize(440, ROW_H)
	row.time = W.Label(row, "", "GameFontNormal")
	row.time:SetPoint("LEFT", 4, 0)
	row.time:SetWidth(64)
	row.label = W.Label(row, "")
	row.label:SetPoint("LEFT", row.time, "RIGHT", 4, 0)
	row.label:SetWidth(180)
	row.label:SetWordWrap(false)
	row.spell = W.MenuButton(row, 180, function()
		return row.entry and ChoiceText(row.entry) or ""
	end, function(_, root)
		local entry = row.entry
		local category = ns.Notes.GetEvent(entry.event).category
		local function isSel(id) return ns.Notes.GetChoice(note, entry) == id end
		local function set(id)
			ns.Notes.SetChoice(note, entry, id)
			Choices:Refresh()
		end
		root:CreateRadio("Default", function() return ns.Notes.GetChoice(note, entry) == nil end, function()
			ns.Notes.SetChoice(note, entry, nil)
			Choices:Refresh()
		end)
		root:CreateRadio("Text only", isSel, set, TEXT_ONLY)
		SpellMenu(root, category, isSel, set)
	end)
	row.spell:SetPoint("LEFT", row.label, "RIGHT", 4, 0)
	rows[index] = row
	return row
end

function Choices:Refresh()
	if not win or not win:IsShown() or not note then return end
	for _, b in ipairs(defaultButtons) do b:Refresh() end
	for _, row in ipairs(rows) do row:Hide() end
	local list = ns.Notes.MyChoiceEntries(note)
	for i, entry in ipairs(list) do
		local row = GetRow(i)
		row.entry = entry
		row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_H)
		row.time:SetText(ns.FormatPhaseTime(note, entry.phase, entry.time))
		local event = ns.Notes.GetEvent(entry.event)
		local label = (entry.text and entry.text ~= "") and (event.label .. ": " .. entry.text) or event.label
		row.label:SetText(label .. " |cff888888(" .. ns.Notes.TargetLabel(entry.who) .. ")|r")
		row.spell:Refresh()
		row:Show()
	end
	content:SetHeight(math.max(1, #list * ROW_H))
	emptyText:SetShown(#list == 0)
end

local function Build()
	local W = ns.W
	win = W.Window("CritReminderChoices", "", 480, 440)
	win:SetFrameStrata("DIALOG")

	local intro = W.Label(win, "Pick which of your spells each call means. Defaults apply to every note "
		.. "for your class; a choice per call wins over the default.", "GameFontHighlightSmall")
	intro:SetPoint("TOPLEFT", 16, -32)
	intro:SetWidth(448)

	local defaultsLabel = W.Label(win, "Defaults", "GameFontNormal")
	defaultsLabel:SetPoint("TOPLEFT", intro, "BOTTOMLEFT", 0, -12)
	local allCheck = W.Checkbox(win, "Show all spells in the menus", function() return showAll end, function(v)
		showAll = v
	end)
	allCheck:SetPoint("LEFT", defaultsLabel, "LEFT", 200, 0)
	win.showAllCheck = allCheck -- for the UI smoke test
	defaultButtons = {}
	local prev = defaultsLabel
	for _, category in ipairs(CATEGORIES) do
		local button = W.MenuButton(win, 300, function() return DefaultText(category) end, function(_, root)
			local function isSel(id) return ns.Notes.GetDefault(category) == id end
			local function set(id)
				ns.Notes.SetDefault(category, id)
				Choices:Refresh()
			end
			root:CreateRadio("None (text only)", function() return ns.Notes.GetDefault(category) == nil end, function()
				ns.Notes.SetDefault(category, nil)
				Choices:Refresh()
			end)
			SpellMenu(root, category, isSel, set)
		end)
		button:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -6)
		table.insert(defaultButtons, button)
		prev = button
	end

	local callsLabel = W.Label(win, "Calls in this note for you", "GameFontNormal")
	callsLabel:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -14)

	local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", callsLabel, "BOTTOMLEFT", 0, -6)
	scroll:SetPoint("BOTTOMRIGHT", -32, 16)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(440, 10)
	scroll:SetScrollChild(content)
	emptyText = W.Label(win, "No Defensive, Big defensive or Use CDs calls for you in this note.", "GameFontDisable")
	emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)
end

function Choices:Open(timeline)
	if not timeline or timeline.kind ~= "note" then return end
	if not win then Build() end
	note = timeline
	win.title:SetText("My spells - " .. note.name)
	win:Show()
	self:Refresh()
end

ns:OnInit(function()
	-- An updated note from the raid leader replaces the entries: redraw the rows.
	ns:Listen("TIMELINES_CHANGED", function() Choices:Refresh() end)
end)
