-- Spells: the "Spell pairs" tab of the editor. Rules about the player's spells that hold in
-- every timeline, saved per spec. For now: spells that are used together (ns.Pairs in
-- Core.lua; the tracker in Tracker.lua acts on them).
local _, ns = ...

local Spells = {}
ns.Spells = Spells

local MAX_ROWS = 10
local rows = {}
local panel, grid, addButton, cancelButton, stepLabel, errorLabel, emptyLabel, showAllCheck
local picking -- nil, or { main = spellID or nil }: choosing the two spells of a new pair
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
	local pairs = ns.Pairs()
	for i, row in ipairs(rows) do
		local pair = pairs[i]
		row.pair = pair
		row:SetShown(pair ~= nil)
		if pair then
			row.mainIcon:SetTexture(Icon(pair.main))
			row.mainName:SetText(SpellName(pair.main))
			row.withIcon:SetTexture(Icon(pair.with))
			row.withName:SetText(SpellName(pair.with))
			row.say:Refresh()
		end
	end
	emptyLabel:SetShown(#pairs == 0)
	addButton:SetShown(not picking and #pairs < MAX_ROWS)
	cancelButton:SetShown(picking ~= nil)
	stepLabel:SetShown(picking ~= nil)
	grid.frame:SetShown(picking ~= nil)
	showAllCheck:SetShown(picking ~= nil)
	if picking then
		stepLabel:SetText(picking.main
			and ("2. Click the spell that is used together with " .. SpellName(picking.main) .. " (tracked automatically).")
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

	local header = W.Label(panel, "Used together", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	local help = W.Label(panel, "Two spells you always cast together, for example Arcane Surge and Touch of the Magi. The main spell is planned at a fixed time (in your timeline or a raid note); the other one is tracked automatically. When the main spell is close, the tracked one is saved for it instead of being called out, and at the planned time only one of the two is shown and said. Set once here: it holds in every timeline of this spec.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(600)
	help:SetJustifyH("LEFT")

	local columns = W.Label(panel, "Main spell", "GameFontHighlightSmall")
	columns:SetPoint("TOPLEFT", help, "BOTTOMLEFT", 0, -18)
	local columns2 = W.Label(panel, "Used with it", "GameFontHighlightSmall")
	columns2:SetPoint("LEFT", columns, "LEFT", 190, 0)
	local columns3 = W.Label(panel, "Shown and said", "GameFontHighlightSmall")
	columns3:SetPoint("LEFT", columns, "LEFT", 380, 0)

	for i = 1, MAX_ROWS do
		local row = CreateFrame("Frame", nil, panel)
		row:SetSize(640, 26)
		row:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -6 - (i - 1) * 30)
		row.mainIcon = row:CreateTexture(nil, "ARTWORK")
		row.mainIcon:SetSize(22, 22)
		row.mainIcon:SetPoint("LEFT")
		row.mainName = W.Label(row, "")
		row.mainName:SetPoint("LEFT", row.mainIcon, "RIGHT", 6, 0)
		row.mainName:SetWidth(156)
		row.mainName:SetJustifyH("LEFT")
		row.withIcon = row:CreateTexture(nil, "ARTWORK")
		row.withIcon:SetSize(22, 22)
		row.withIcon:SetPoint("LEFT", 190, 0)
		row.withName = W.Label(row, "")
		row.withName:SetPoint("LEFT", row.withIcon, "RIGHT", 6, 0)
		row.withName:SetWidth(156)
		row.withName:SetJustifyH("LEFT")
		row.say = W.MenuButton(row, 170, function()
			local pair = row.pair
			if not pair then return "" end
			return SpellName(pair.say == "with" and pair.with or pair.main)
		end, function(_, root)
			local pair = row.pair
			local function set(value)
				pair.say = value or nil
				row.say:Refresh()
			end
			root:CreateRadio(SpellName(pair.main), function() return pair.say ~= "with" end, set, false)
			root:CreateRadio(SpellName(pair.with), function() return pair.say == "with" end, set, "with")
		end)
		row.say:SetPoint("LEFT", 380, 0)
		row.remove = W.Button(row, "Delete", 70, 22, function()
			ns.RemovePair(row.pair)
			Spells:Refresh()
		end, "ghost")
		row.remove:SetPoint("LEFT", row.say, "RIGHT", 8, 0)
		rows[i] = row
	end
	emptyLabel = W.Label(panel, "No pairs yet.", "GameFontDisableSmall")
	emptyLabel:SetPoint("TOPLEFT", columns, "BOTTOMLEFT", 0, -10)

	-- Adding a pair: two clicks in the icon grid on the right.
	addButton = W.Button(panel, "+ Add pair", 110, 22, function()
		picking = {}
		errorLabel:SetText("")
		Spells:Refresh()
	end, "primary")
	addButton:SetPoint("TOPLEFT", 680, -6)
	cancelButton = W.Button(panel, "Cancel pair", 110, 22, function()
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
