-- Spells: "Spell combos" in the editor. Rules about the player's spells that hold in every
-- timeline, saved per spec: spells that are used together (ns.Combos in Core.lua; the
-- tracker in Tracker.lua acts on them). A combo is a main spell, planned at a fixed time,
-- and the spells used with it, which are tracked automatically.
local _, ns = ...

local Spells = {}
ns.Spells = Spells

local MAX_ROWS = 10
local ICON, STEP = 22, 24
local rows = {}
local panel, grid, addButton, cancelButton, stepLabel, errorLabel, emptyLabel, showAllCheck
local picking -- nil, or { main = spellID or nil }: choosing the spells of a combo
local showAll = false

local function SpellName(id)
	return C_Spell.GetSpellName(id) or ("Spell " .. id)
end

local function Icon(id)
	return (ns.GetEntryDisplay({ kind = "spell", spellID = id })) or ns.QUESTION_ICON
end

local function PopulateGrid()
	local groups = ns.Pickers.SpellGroups({ all = showAll, role = "o" })
	for _, group in ipairs(groups) do group.kind = "spell" end
	grid:Populate("spell", groups)
end

function Spells:Refresh()
	if not panel then return end
	local combos = ns.Combos()
	for i, row in ipairs(rows) do
		local combo = combos[i]
		row.combo = combo
		row:SetShown(combo ~= nil)
		if combo then
			row.mainIcon:SetTexture(Icon(combo.main))
			row.mainName:SetText(SpellName(combo.main))
			for j, button in ipairs(row.with) do
				local pair = combo.pairs[j]
				button.pair = pair
				button:SetShown(pair ~= nil)
				if pair then button.icon:SetTexture(Icon(pair.with)) end
			end
			row.more:ClearAllPoints()
			row.more:SetPoint("LEFT", row, "LEFT", 150 + #combo.pairs * STEP, 0)
			row.more:SetShown(not picking and #combo.pairs + 1 < ns.MAX_COMBO)
			row.say:Refresh()
		end
	end
	emptyLabel:SetShown(#combos == 0)
	addButton:SetShown(not picking and #combos < MAX_ROWS)
	cancelButton:SetShown(picking ~= nil)
	stepLabel:SetShown(picking ~= nil)
	grid.frame:SetShown(picking ~= nil)
	showAllCheck:SetShown(picking ~= nil)
	if picking then
		stepLabel:SetText(picking.main
			and ("Click a spell that is used together with " .. SpellName(picking.main) .. " (tracked automatically).")
			or "1. Click the main spell: the one you put on the timeline at a fixed time.")
		PopulateGrid()
	else
		grid:Populate("spell", {}) -- no icons left behind in the hidden grid
	end
end

local function Choose(id)
	if not picking then return end
	errorLabel:SetText("")
	if not picking.main then
		picking.main = id
	else
		local pair, problem = ns.AddPair(picking.main, id)
		if not pair then
			errorLabel:SetText(problem)
			return
		end
		picking = nil
	end
	Spells:Refresh()
end

function Spells:Build(parent)
	local W = ns.W
	panel = CreateFrame("Frame", nil, parent)

	local header = W.Label(panel, "Spell combos", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	local help = W.Label(panel, "Spells you always cast together, for example Arcane Surge and Touch of the Magi. The main spell is planned at a fixed time (in your timeline or a raid note); the others are tracked automatically. When the main spell is close, the tracked ones are saved for it instead of being called out, and at the planned time only one spell of the combo is shown and said. Set once here: it holds in every timeline of this spec.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(600)
	help:SetJustifyH("LEFT")

	local columns = W.Label(panel, "Main spell", "GameFontHighlightSmall")
	columns:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -18)
	local columns2 = W.Label(panel, "Used with it", "GameFontHighlightSmall")
	columns2:SetPoint("LEFT", columns, "LEFT", 150, 0)
	local columns3 = W.Label(panel, "Shown and said", "GameFontHighlightSmall")
	columns3:SetPoint("LEFT", columns, "LEFT", 400, 0)

	for i = 1, MAX_ROWS do
		local row = CreateFrame("Frame", nil, panel)
		row:SetSize(640, 26)
		row:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -6 - (i - 1) * 30)
		row.mainIcon = row:CreateTexture(nil, "ARTWORK")
		row.mainIcon:SetSize(ICON, ICON)
		row.mainIcon:SetPoint("LEFT")
		row.mainName = W.Label(row, "")
		row.mainName:SetPoint("LEFT", row.mainIcon, "RIGHT", 6, 0)
		row.mainName:SetWidth(116)
		row.mainName:SetJustifyH("LEFT")
		row.mainName:SetWordWrap(false)
		-- The spells used with it: icons, the name in the tooltip; right-click takes one out.
		row.with = {}
		for j = 1, ns.MAX_COMBO - 1 do
			local button = W.IconButton(row, ICON)
			button:SetPoint("LEFT", row, "LEFT", 150 + (j - 1) * STEP, 0)
			button:RegisterForClicks("RightButtonUp")
			button:SetScript("OnClick", function(self)
				GameTooltip:Hide()
				ns.RemovePair(self.pair)
				Spells:Refresh()
			end)
			button:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:AddLine(SpellName(self.pair.with), 1, 1, 1)
				GameTooltip:AddLine("Tracked automatically and saved for " .. SpellName(self.pair.main) .. ".", 0.7, 0.7, 0.7, true)
				GameTooltip:AddLine("Right-click to take it out of the combo.", 0.7, 0.7, 0.7)
				GameTooltip:Show()
			end)
			button:SetScript("OnLeave", GameTooltip_Hide)
			row.with[j] = button
		end
		row.more = W.Button(row, "+", ICON, ICON, function()
			picking = { main = row.combo.main }
			errorLabel:SetText("")
			Spells:Refresh()
		end)
		row.more:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("One more spell in this combo", 1, 1, 1)
			GameTooltip:AddLine("Up to " .. ns.MAX_COMBO .. " spells, the main one included.", 0.7, 0.7, 0.7, true)
			GameTooltip:Show()
		end)
		row.more:SetScript("OnLeave", GameTooltip_Hide)
		row.say = W.MenuButton(row, 150, function()
			local combo = row.combo
			if not combo then return "" end
			return SpellName(ns.ComboSay(combo.main))
		end, function(_, root)
			local combo = row.combo
			local function isSel(id) return ns.ComboSay(combo.main) == id end
			local function set(id)
				ns.SetComboSay(combo.main, id)
				row.say:Refresh()
			end
			root:CreateRadio(SpellName(combo.main), isSel, set, combo.main)
			for _, pair in ipairs(combo.pairs) do
				root:CreateRadio(SpellName(pair.with), isSel, set, pair.with)
			end
		end)
		row.say:SetPoint("LEFT", 400, 0)
		row.remove = W.Button(row, "Delete", 70, 22, function()
			ns.RemoveCombo(row.combo.main)
			Spells:Refresh()
		end, "ghost")
		row.remove:SetPoint("LEFT", row.say, "RIGHT", 8, 0)
		rows[i] = row
	end
	emptyLabel = W.Label(panel, "No combos yet.", "GameFontDisableSmall")
	emptyLabel:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -10)

	-- Adding: clicks in the icon grid on the right, the main spell first.
	addButton = W.Button(panel, "+ Add combo", 110, 22, function()
		picking = {}
		errorLabel:SetText("")
		Spells:Refresh()
	end, "primary")
	addButton:SetPoint("TOPLEFT", 680, -6)
	cancelButton = W.Button(panel, "Cancel combo", 110, 22, function()
		picking = nil
		errorLabel:SetText("")
		Spells:Refresh()
	end)
	cancelButton:SetPoint("TOPLEFT", 680, -6)
	stepLabel = W.Label(panel, "", "GameFontHighlight")
	stepLabel:SetPoint("TOPLEFT", addButton, "BOTTOMLEFT", 0, -10)
	stepLabel:SetWidth(500)
	stepLabel:SetJustifyH("LEFT")
	grid = ns.Pickers.CreateGrid(panel, 300, Choose)
	grid.frame:SetPoint("TOPLEFT", addButton, "BOTTOMLEFT", 2, -50)
	showAllCheck = W.Checkbox(panel, "Show all spells", function() return showAll end, function(v)
		showAll = v
		PopulateGrid()
	end)
	showAllCheck:SetPoint("TOPLEFT", grid.frame, "BOTTOMLEFT", -2, -10)
	errorLabel = W.Label(panel, "", "GameFontRedSmall")
	errorLabel:SetPoint("TOPLEFT", showAllCheck, "BOTTOMLEFT", 0, -8)
	errorLabel:SetWidth(500)
	errorLabel:SetJustifyH("LEFT")

	Spells.rows, Spells.grid, Spells.add = rows, grid, addButton
	Spells:Refresh()
	return panel
end
