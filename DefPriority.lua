-- Preferences > CD priority: the player's own order of big defensives, of defensives and
-- of the offensive cooldowns for "Use CDs", for the spec, set once (ns.DefLists in
-- Core.lua). A raid note's "Big defensive", "Defensive" and "Use CDs", and an own
-- Defensive moment without spells of its own, show the first one of the order that is ready. For a single event of one raid note another
-- order can be set in the editor's panel.
local _, ns = ...

local DefPriority = {}
ns.DefPriority_UI = DefPriority

local MAX_ROWS = 10
local ROW_H = 26
local COLUMN_W = 330
local TITLES = { big = "BIG DEFENSIVE", defensive = "DEFENSIVE", offensive = "USE CDS" }

local panel

local function Row(column, index)
	local W = ns.W
	local row = column.rows[index]
	if row then return row end
	row = CreateFrame("Frame", nil, column)
	row:SetSize(COLUMN_W, ROW_H)
	row:SetPoint("TOPLEFT", 0, -22 - (index - 1) * (ROW_H + 2))
	row.number = W.Label(row, index .. ".", "GameFontDisableSmall")
	row.number:SetPoint("LEFT", 0, 0)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(22, 22)
	row.icon:SetPoint("LEFT", 22, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	row.name = W.Label(row, "")
	row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
	row.name:SetWidth(170)
	row.name:SetWordWrap(false)
	row.up = W.Button(row, "Up", 36, 20, function()
		ns.DefAdd(column.category, row.id, index - 1)
		DefPriority:Refresh()
	end)
	row.up:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
	row.down = W.Button(row, "Down", 46, 20, function()
		ns.DefAdd(column.category, row.id, index + 1)
		DefPriority:Refresh()
	end)
	row.down:SetPoint("LEFT", row.up, "RIGHT", 2, 0)
	row.remove = W.Button(row, "x", 22, 20, function()
		ns.DefRemove(row.id, column.category)
		DefPriority:Refresh()
	end, "danger")
	row.remove:SetPoint("LEFT", row.down, "RIGHT", 4, 0)
	column.rows[index] = row
	return row
end

local function Column(category, x, anchor)
	local W = ns.W
	local column = CreateFrame("Frame", nil, panel)
	column:SetSize(COLUMN_W, 22 + MAX_ROWS * (ROW_H + 2) + 30)
	column:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x, -18)
	column.category, column.rows = category, {}
	local caption = W.Caption(column, TITLES[category])
	caption:SetPoint("TOPLEFT")
	column.add = W.MenuButton(column, 130, function() return "+ Add" end, function(_, root)
		-- Any defensive may go in either list; items (healthstone, potions) in Defensive only.
		ns.Choices.Menu(root, category, category == "defensive", function(id)
			if category == "offensive" then
				for _, other in ipairs(ns.DefPriority("offensive")) do
					if other == id then return true end
				end
				return false
			end
			return ns.DefListOf(id) == category
		end, function(id)
			ns.DefAdd(category, id)
			DefPriority:Refresh()
		end)
	end)
	column.none = W.Label(column, "Nothing here yet.", "GameFontDisableSmall")
	column.none:SetPoint("TOPLEFT", 0, -26)
	return column
end

function DefPriority:Build(parent)
	local W = ns.W
	panel = CreateFrame("Frame", nil, parent)
	DefPriority.panel = panel
	local header = W.Label(panel, "CD priority", "GameFontNormalLarge")
	header:SetPoint("TOPLEFT", 10, -6)
	local help = W.Label(panel, "Which of your spells you are shown when a raid note calls for one, in the order you want to use them, strongest first. \"Big defensive\": the first big one that is ready; when all are on cooldown, the first of your defensives. \"Defensive\": the first defensive that is ready; when all are on cooldown, the last of your big ones. \"Use CDs\": the first of these offensive cooldowns that is ready; with none here it is the plain text. A Defensive moment in your own timeline with no spells of its own works like \"Defensive\". Set it once here; for a single event of a raid note you can set another order in the note, in the panel on the right.", "GameFontDisableSmall")
	help:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
	help:SetWidth(900)
	help:SetJustifyH("LEFT")
	panel.columns = {
		big = Column("big", 0, help),
		defensive = Column("defensive", COLUMN_W + 30, help),
		offensive = Column("offensive", 2 * (COLUMN_W + 30), help),
	}
	ns.Editor.Tip(panel.columns.offensive.add, "Add an offensive cooldown", "The offensive spells of your spec. When the raid leader calls \"Use CDs\" you are shown the first one of this list that is ready.")
	ns.Editor.Tip(panel.columns.big.add, "Add a big defensive", "Your defensives, the ones sorted as big first. Any of them can be put here: you decide what counts as big for you. A spell is in one of the two lists only.")
	ns.Editor.Tip(panel.columns.defensive.add, "Add a defensive", "Your defensives, the smaller ones first, and the healthstone and the potions in your bags. A spell is in one of the two lists only.")
	return panel
end

function DefPriority:Refresh()
	if not panel then return end
	local lists = ns.DefLists()
	for category, column in pairs(panel.columns) do
		local list = lists[category]
		local shown = math.min(#list, MAX_ROWS)
		for i = 1, math.max(shown, #column.rows) do
			local row = Row(column, i)
			local id = i <= shown and list[i] or nil
			row.id = id
			row:SetShown(id ~= nil)
			if id then
				local icon, name = ns.DefDisplay(id)
				row.icon:SetTexture(icon or ns.QUESTION_ICON)
				row.name:SetText(name or ("Spell " .. id))
				row.up:SetEnabled(i > 1)
				row.down:SetEnabled(i < #list)
			end
		end
		column.none:SetShown(#list == 0)
		column.add:ClearAllPoints()
		column.add:SetPoint("TOPLEFT", 0, -26 - math.max(shown, 1) * (ROW_H + 2))
	end
end
