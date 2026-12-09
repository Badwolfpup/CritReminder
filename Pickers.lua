-- Pickers: scrollable icon grid of spells (from the spellbook) or utility items
-- (on-use trinkets and potions). Embedded in the add/edit entry dialog.
local _, ns = ...

local Pickers = {}
ns.Pickers = Pickers

local ICON_SIZE = 34
local ICON_GAP = 4
local COLUMNS = 10

--------------------------------------------------------------------------------
-- Data sources
--

--- All active (non-passive) spells in the player's spellbook, spec lines first.
local function GetSpellbookSpells()
	local groups = {}
	local seen = {}
	for lineIndex = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local line = C_SpellBook.GetSpellBookSkillLineInfo(lineIndex)
		if line and not line.shouldHide and not line.offSpecID then
			local spells = {}
			for slot = line.itemIndexOffset + 1, line.itemIndexOffset + line.numSpellBookItems do
				local item = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
				if item and item.itemType == Enum.SpellBookItemType.Spell and item.spellID
					and not item.isPassive and not item.isOffSpec and not seen[item.spellID] then
					seen[item.spellID] = true
					table.insert(spells, item.spellID)
				end
			end
			if #spells > 0 then
				table.insert(groups, { title = line.name, ids = spells, specLine = line.specID ~= nil })
			end
		end
	end
	-- Spec lines first, the rest in spellbook order (stable, unlike table.sort).
	local ordered = {}
	for _, group in ipairs(groups) do
		if group.specLine then table.insert(ordered, group) end
	end
	for _, group in ipairs(groups) do
		if not group.specLine then table.insert(ordered, group) end
	end
	return ordered
end

local function GetSuggestedSpells()
	local known = {}
	for _, id in ipairs(ns.GetSuggestedSpellIDs()) do
		if C_SpellBook.IsSpellKnown(id) then table.insert(known, id) end
	end
	return known
end

local HEALTHSTONES = { [5512] = true, [224464] = true } -- consumables, but not of the potion subclass

--- Utility items the player has: on-use trinkets (equipped first, then in the bags) and
--- potions and healthstones in the bags. Passive trinkets have no use effect and are left out.
local function GetUtilityItems()
	local trinkets, potions, seen = {}, {}, {}
	local function Consider(itemID)
		if not itemID or seen[itemID] then return end
		seen[itemID] = true
		local _, _, _, equipLoc, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
		if equipLoc == "INVTYPE_TRINKET" then
			if C_Item.GetItemSpell(itemID) then table.insert(trinkets, itemID) end
		elseif classID == Enum.ItemClass.Consumable
			and (subClassID == Enum.ItemConsumableSubclass.Potion or HEALTHSTONES[itemID]) then
			table.insert(potions, itemID)
		end
	end
	for _, slot in ipairs(ns.TRINKET_SLOTS) do Consider(GetInventoryItemID("player", slot)) end
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			Consider(info and info.itemID)
		end
	end
	return trinkets, potions
end

local function ClassToken()
	local _, token = UnitClass("player")
	return token or "?"
end

--- Has the player hidden this spell from the picker? Saved per class.
function Pickers.IsHidden(spellID)
	local byClass = ns.db.hiddenSpells[ClassToken()]
	return byClass ~= nil and byClass[spellID] == true
end

function Pickers.SetHidden(spellID, hidden)
	local token = ClassToken()
	ns.db.hiddenSpells[token] = ns.db.hiddenSpells[token] or {}
	ns.db.hiddenSpells[token][spellID] = hidden and true or nil
end

--- Is the spell sorted under this role for the player's current spec? Roles: "o"
--- offensive, "d" defensive, "u" utility (GameData.spellRoles, sorted by hand).
function Pickers.HasRole(spellID, role)
	local roles = (ns.GameData.spellRoles or {})[spellID]
	if not roles or not roles:find(role, 1, true) then return false end
	local specs = (ns.GameData.spellRoleSpecs or {})[spellID]
	if not specs then return true end
	local current = ns.GetSpecID()
	for _, specID in ipairs(specs) do
		if specID == current then return true end
	end
	return false
end

--- Spells to choose from: suggestions first, then the spellbook by line.
--- opts.role ("o", "d" or "u") = only the spells sorted under that role for the current
--- spec; spells without a role are not offered. Without opts.role: the spells worth
--- planning (ns.GameData.combatSpells: class, spec, talent and racial spells with a real
--- cooldown). Never anything the player has hidden.
--- opts.all = also every other class, spec, talent and racial spell; never mounts,
--- professions, portals and the like. opts.hidden = include hidden spells
--- (group.dim[id] = true).
function Pickers.SpellGroups(opts)
	local showAll, showHidden, role = opts and opts.all, opts and opts.hidden, opts and opts.role
	local combat, other = ns.GameData.combatSpells or {}, ns.GameData.otherSpells or {}
	local function Wanted(id)
		if role then
			return Pickers.HasRole(id, role) or (showAll and (combat[id] or other[id]))
		end
		return combat[id] or (showAll and other[id])
	end
	local function Filter(ids, always)
		local kept, dim = {}, {}
		for _, id in ipairs(ids) do
			local hidden = Pickers.IsHidden(id)
			if (always or Wanted(id)) and (showHidden or not hidden) then
				table.insert(kept, id)
				if hidden then dim[id] = true end
			end
		end
		return kept, dim
	end

	local groups = {}
	if not role then
		-- With roles the tabs themselves are the suggestion.
		local suggested, suggestedDim = Filter(GetSuggestedSpells(), true)
		groups[1] = { title = "Suggestions", ids = suggested, dim = suggestedDim, empty = "none known" }
	end
	for _, group in ipairs(GetSpellbookSpells()) do
		local ids, dim = Filter(group.ids)
		if #ids > 0 then
			table.insert(groups, { title = group.title, ids = ids, dim = dim })
		end
	end
	return groups
end

function Pickers.IsItemHidden(itemID)
	return ns.db.hiddenItems[itemID] == true
end

function Pickers.SetItemHidden(itemID, hidden)
	ns.db.hiddenItems[itemID] = hidden and true or nil
end

--- Utility items to choose from. The first group is the two trinket slots themselves
--- (negative ids, see ns.ItemSlot): "whatever trinket I have equipped there".
--- opts.hidden = include items the player has hidden (group.dim[id] = true).
function Pickers.ItemGroups(opts)
	local showHidden = opts and opts.hidden
	local function Filter(ids)
		local kept, dim = {}, {}
		for _, id in ipairs(ids) do
			local hidden = Pickers.IsItemHidden(id)
			if showHidden or not hidden then
				table.insert(kept, id)
				if hidden then dim[id] = true end
			end
		end
		return kept, dim
	end
	local trinkets, potions = GetUtilityItems()
	local slots = {}
	for _, slot in ipairs(ns.TRINKET_SLOTS) do table.insert(slots, -slot) end
	local trinketIds, trinketDim = Filter(trinkets)
	local potionIds, potionDim = Filter(potions)
	return {
		{ title = "Trinket slots (whatever is equipped)", ids = slots },
		{ title = "Your on-use trinkets", ids = trinketIds, dim = trinketDim, empty = "none equipped or in bags" },
		{ title = "Potions in bags", ids = potionIds, dim = potionDim, empty = "none in bags", potions = true },
	}
end

--------------------------------------------------------------------------------
-- Grid widget
--

local Grid = {}
Grid.__index = Grid

--- Create an icon grid inside `parent`. onSelect(id, kind) runs when an icon is clicked.
--- Set grid.onRightClick(id, kind) and grid.rightClickHint(id, kind) (tooltip line) to
--- handle right-clicks.
--- Position it with grid.frame:SetPoint(...); width is fixed by the column count.
function Pickers.CreateGrid(parent, height, onSelect)
	local grid = setmetatable({ sections = {}, icons = {}, usedSections = 0, usedIcons = 0 }, Grid)
	grid.onSelect = onSelect

	local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	scroll:SetSize(COLUMNS * (ICON_SIZE + ICON_GAP) + 8, height)
	local bg = scroll:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", -4, 4)
	bg:SetPoint("BOTTOMRIGHT", 4, -4)
	bg:SetColorTexture(ns.W.C.panel[1], ns.W.C.panel[2], ns.W.C.panel[3], 1)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(COLUMNS * (ICON_SIZE + ICON_GAP), 10)
	scroll:SetScrollChild(content)

	grid.frame = scroll
	grid.content = content
	return grid
end

function Grid:GetSection()
	self.usedSections = self.usedSections + 1
	local fs = self.sections[self.usedSections]
	if not fs then
		fs = ns.W.Label(self.content, "", "GameFontNormal")
		self.sections[self.usedSections] = fs
	end
	fs:Show()
	return fs
end

local function Icon_OnEnter(button)
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	local slot = button.kind == "item" and ns.ItemSlot(button.id)
	local C = ns.W.C.muted
	if button.kind == "spell" then
		GameTooltip:SetSpellByID(button.id)
	elseif slot then
		GameTooltip:AddLine(ns.SlotName(slot), 1, 1, 1)
		GameTooltip:AddLine(select(2, ns.GetEntryDisplay({ kind = "item", itemID = button.id })), 1, 1, 1)
		GameTooltip:AddLine("Uses whatever trinket is in this slot when the fight starts.", C[1], C[2], C[3], true)
	else
		GameTooltip:SetItemByID(button.id)
	end
	local grid = button.grid
	local hint = grid.onRightClick and grid.rightClickHint and grid.rightClickHint(button.id, button.kind)
	if hint then GameTooltip:AddLine(hint, C[1], C[2], C[3]) end
	GameTooltip:Show()
end

function Grid:GetIcon()
	self.usedIcons = self.usedIcons + 1
	local button = self.icons[self.usedIcons]
	if not button then
		button = ns.W.IconButton(self.content, ICON_SIZE)
		button.selected = button:CreateTexture(nil, "OVERLAY")
		button.selected:SetPoint("TOPLEFT", -3, 3)
		button.selected:SetPoint("BOTTOMRIGHT", 3, -3)
		local gold = ns.W.C.gold
		button.selected:SetColorTexture(gold[1], gold[2], gold[3], 0.7)
		button.grid = self
		button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		button:SetScript("OnEnter", Icon_OnEnter)
		button:SetScript("OnLeave", GameTooltip_Hide)
		local grid = self
		button:SetScript("OnClick", function(b, mouseButton)
			if mouseButton == "RightButton" then
				if grid.onRightClick then grid.onRightClick(b.id, b.kind) end
				return
			end
			grid:SetSelected(b.id, b.kind)
			if grid.onSelect then grid.onSelect(b.id, b.kind) end
		end)
		self.icons[self.usedIcons] = button
	end
	button:Show()
	return button
end

--- Fill with `groups` ({ title, ids, empty, dim, kind }) of `kind` ("spell" or "item"; a
--- group's own kind wins, so spells and items can share the grid).
--- Ids in group.dim are drawn greyed out. keepScroll keeps the scroll position.
function Grid:Populate(kind, groups, keepScroll)
	for i = 1, self.usedSections do self.sections[i]:Hide() end
	for i = 1, self.usedIcons do self.icons[i]:Hide() end
	self.usedSections, self.usedIcons = 0, 0
	self.kind = kind

	local y = -4
	for _, group in ipairs(groups) do
		local groupKind = group.kind or kind
		local header = self:GetSection()
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", self.content, "TOPLEFT", 4, y)
		if #group.ids == 0 then
			header:SetText(group.title .. "  |cff888888(" .. (group.empty or "none") .. ")|r")
		else
			header:SetText(group.title)
		end
		y = y - 18
		for i, id in ipairs(group.ids) do
			local col = (i - 1) % COLUMNS
			local row = math.floor((i - 1) / COLUMNS)
			local button = self:GetIcon()
			button.kind = groupKind
			button.id = id
			local dimmed = group.dim ~= nil and group.dim[id] == true
			button.icon:SetDesaturated(dimmed)
			button.icon:SetAlpha(dimmed and 0.35 or 1)
			if groupKind == "spell" then
				button.icon:SetTexture(C_Spell.GetSpellTexture(id) or ns.QUESTION_ICON)
			else
				button.icon:SetTexture(ns.GetEntryDisplay({ kind = "item", itemID = id }) or ns.QUESTION_ICON)
			end
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", self.content, "TOPLEFT", 4 + col * (ICON_SIZE + ICON_GAP),
				y - row * (ICON_SIZE + ICON_GAP))
		end
		local rowsUsed = (#group.ids == 0) and 0 or math.ceil(#group.ids / COLUMNS)
		y = y - rowsUsed * (ICON_SIZE + ICON_GAP) - 8
	end
	self.content:SetHeight(-y + 4)
	if not keepScroll then self.frame:SetVerticalScroll(0) end
	self:SetSelected(self.selectedId, self.selectedKind)
end

--- Highlight the icon with this id (nil clears). `kind` tells a spell from an item when
--- both are listed; nil = either.
function Grid:SetSelected(id, kind)
	self.selectedId, self.selectedKind = id, kind
	for i = 1, self.usedIcons do
		local b = self.icons[i]
		b.selected:SetShown(id ~= nil and b.id == id and (kind == nil or b.kind == kind))
	end
end
