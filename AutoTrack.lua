-- Preferences > Auto tracking: the spells of the player's spec that are tracked
-- automatically (reminded when they come back after a use, Tracker.lua) and where that is
-- switched on: open world, and each dungeon and raid difficulty. Nothing else is set here:
-- own timelines and raid notes run wherever they belong, whatever is ticked.
local _, ns = ...

local AutoTrack = {}
ns.AutoTrack = AutoTrack

local ICON = 32
local MAX_ICONS = 16

local panel
local selected -- spell ID of the tracked spell whose options are shown

--- Offensive spells of the current spec that are not tracked yet, by name.
local function Candidates()
	local list, seen = {}, {}
	for _, group in ipairs(ns.Pickers.SpellGroups({ role = "o" })) do
		for _, id in ipairs(group.ids) do
			if not seen[id] and not ns.Tracker.IsTracked(id) then
				seen[id] = true
				table.insert(list, { id = id, name = C_Spell.GetSpellName(id) or ("Spell " .. id) })
			end
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

local function Entry()
	return selected and ns.Tracker.Find(selected) or nil
end

--- The main spell the tracked spell is used together with (Spell combos), or nil.
local function MainOf(spellID)
	local rule = ns.PairOf(spellID)
	return rule and rule.with == spellID and rule.main or nil
end

function AutoTrack:Build(parent)
	local W = ns.W
	local Tip = ns.Editor.Tip
	panel = CreateFrame("Frame", nil, parent)
	AutoTrack.panel = panel

	local header = W.Label(panel, "Auto tracking", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	local help = W.Label(panel, "Spells you want to use every time they are ready. In combat you are reminded when a tracked spell comes back after you used it. A use planned at a fixed time, in your own timeline or the raid note, comes first: the tracked spell is then held back for it. Your timelines and raid notes always run where they belong, whatever is ticked here.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(640)
	help:SetJustifyH("LEFT")

	-- Where tracking is on.
	local where = W.Caption(panel, "TRACK MY SPELLS IN")
	where:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -18)
	panel.checks = {}
	local y, group, x = -22, nil, 0
	for _, context in ipairs(ns.Tracker.CONTEXTS) do
		if context.group ~= group then
			group = context.group
			y = y - 26
			x = 0
			if group then
				local label = W.Label(panel, group .. ":", "GameFontHighlightSmall")
				label:SetPoint("TOPLEFT", where, "TOPLEFT", 0, y - 2)
				x = 80
			end
		end
		local check = W.Checkbox(panel, context.label, function() return ns.Tracker.IsOn(context.key) end, function(on)
			ns.Tracker.SetOn(context.key, on)
		end)
		check:SetPoint("TOPLEFT", where, "TOPLEFT", x, y)
		check.key = context.key
		table.insert(panel.checks, check)
		x = x + 110
	end

	-- The tracked spells of the spec.
	panel.listCaption = W.Caption(panel, "TRACKED SPELLS")
	panel.listCaption:SetPoint("TOPLEFT", where, "TOPLEFT", 0, y - 44)
	panel.icons = {}
	for i = 1, MAX_ICONS do
		local icon = W.IconButton(panel, ICON)
		icon:SetPoint("TOPLEFT", panel.listCaption, "BOTTOMLEFT", (i - 1) * (ICON + 4), -6)
		icon.border = icon:CreateTexture(nil, "BACKGROUND")
		icon.border:SetPoint("TOPLEFT", -2, 2)
		icon.border:SetPoint("BOTTOMRIGHT", 2, -2)
		icon:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		icon:SetScript("OnClick", function(self, button)
			if button == "RightButton" then
				ns.Tracker.Remove(self.spellID)
				if selected == self.spellID then selected = nil end
			else
				selected = self.spellID
			end
			AutoTrack:Refresh()
		end)
		icon:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(C_Spell.GetSpellName(self.spellID) or "Spell", 1, 1, 1)
			GameTooltip:AddLine("Click for its options. Right-click to stop tracking it.", W.C.muted[1], W.C.muted[2], W.C.muted[3], true)
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", GameTooltip_Hide)
		panel.icons[i] = icon
	end
	panel.add = W.MenuButton(panel, 120, function() return "+ Add spell" end, function(_, root)
		local list = Candidates()
		if #list == 0 then root:CreateTitle("No more offensive spells for this spec") end
		for _, spell in ipairs(list) do
			root:CreateButton(spell.name, function()
				if ns.Tracker.Add(spell.id) then selected = spell.id end
				AutoTrack:Refresh()
			end)
		end
	end)
	panel.add:SetPoint("TOPLEFT", panel.listCaption, "BOTTOMLEFT", 0, -(ICON + 14))
	Tip(panel.add, "Add spell", "The offensive spells of your spec. A tracked spell is reminded of when it comes back after you used it; the first time its cooldown is measured, after that it can also count down.")
	panel.none = W.Label(panel, "Nothing is tracked for this spec yet.", "GameFontDisableSmall")
	panel.none:SetPoint("LEFT", panel.add, "RIGHT", 10, 0)

	-- Options of the selected spell.
	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", panel.add, "BOTTOMLEFT", 0, -18)
	box:SetSize(640, 170)
	panel.box = box
	box.name = W.Label(box, "", "GameFontNormal")
	box.name:SetPoint("TOPLEFT")
	box.about = W.Label(box, "", "GameFontDisableSmall")
	box.about:SetPoint("TOPLEFT", box.name, "BOTTOMLEFT", 0, -4)
	box.about:SetWidth(640)
	box.about:SetJustifyH("LEFT")
	box.early = W.Stepper(box, "Early warning", 0, 30, 5, function()
		local entry = Entry()
		return entry and ns.EarlySeconds(entry) or 0
	end, function(value)
		local entry = Entry()
		if entry then entry.early = value > 0 and value or nil end
	end, function(value) return value == 0 and "Off" or (value .. " s") end)
	box.early:SetPoint("TOPLEFT", box.about, "BOTTOMLEFT", 0, -12)
	box.warn = W.Stepper(box, "Countdown", 0, 10, 1, function()
		local entry = Entry()
		return entry and ns.WarnSeconds(entry) or 0
	end, function(value)
		local entry = Entry()
		if entry then entry.warn = value end
	end, function(value) return value == 0 and "Off" or (value .. " s") end)
	box.warn:SetPoint("TOPLEFT", box.early, "BOTTOMLEFT", 0, -6)
	local labelText = W.Label(box, "Shown as:", "GameFontHighlightSmall")
	labelText:SetPoint("TOPLEFT", box.warn, "BOTTOMLEFT", 0, -12)
	box.label = W.EditBox(box, 260, function(text)
		local entry = Entry()
		if entry then entry.label = text ~= "" and text or nil end
	end)
	box.label:SetPoint("LEFT", labelText, "LEFT", 110, 0)
	local holdText = W.Label(box, "\"Don't use\" text:", "GameFontHighlightSmall")
	holdText:SetPoint("TOPLEFT", labelText, "BOTTOMLEFT", 0, -14)
	box.hold = W.EditBox(box, 260, function(text)
		local entry = Entry()
		if not entry then return end
		local default = ns.Tracker.DefaultHoldText(entry.spellID, MainOf(entry.spellID))
		entry.holdText = (text ~= "" and text ~= default) and text or nil
	end)
	box.hold:SetPoint("LEFT", holdText, "LEFT", 110, 0)
	box.remove = W.Button(box, "Stop tracking", 110, 22, function()
		if selected then ns.Tracker.Remove(selected) end
		selected = nil
		AutoTrack:Refresh()
	end, "danger")
	box.remove:SetPoint("TOPLEFT", holdText, "BOTTOMLEFT", 0, -16)
	return panel
end

function AutoTrack:Refresh()
	if not panel then return end
	for _, check in ipairs(panel.checks) do check:Refresh() end
	local list = ns.Tracker.List()
	local specID = ns.GetSpecID()
	panel.listCaption:SetText("TRACKED SPELLS" .. (specID and (" (" .. ns.GetSpecName(specID):upper() .. ")") or ""))
	if selected and not ns.Tracker.Find(selected) then selected = nil end
	for i, icon in ipairs(panel.icons) do
		local entry = list[i]
		icon:SetShown(entry ~= nil)
		if entry then
			icon.spellID = entry.spellID
			icon.icon:SetTexture(C_Spell.GetSpellTexture(entry.spellID) or ns.QUESTION_ICON)
			local c = entry.spellID == selected and ns.W.C.gold or ns.W.C.bar
			icon.border:SetColorTexture(c[1], c[2], c[3], 1)
		end
	end
	panel.none:SetShown(#list == 0)
	local entry = Entry()
	local box = panel.box
	box:SetShown(entry ~= nil)
	if entry then
		box.name:SetText(C_Spell.GetSpellName(entry.spellID) or ("Spell " .. entry.spellID))
		local main = MainOf(entry.spellID)
		box.about:SetText(ns.Tracker.Describe(entry.spellID) .. (main and ("\nUsed together with " .. (C_Spell.GetSpellName(main) or "another spell")
			.. " (Spell combos): saved for its planned use, and only one of the two is shown and said then.") or ""))
		box.early.Refresh()
		box.warn.Refresh()
		box.label:SetValue(entry.label or "")
		box.hold:SetValue(entry.holdText or ns.Tracker.DefaultHoldText(entry.spellID, main))
	end
end
