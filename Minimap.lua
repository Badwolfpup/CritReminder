-- Minimap button: left-click opens the editor, right-click shows or hides the control
-- frame. Can be switched off under "Appearance".
--
-- When another addon has loaded LibDataBroker and LibDBIcon (most do), the button is
-- registered through them, so button collectors (ElvUI, Ellesmere UI and the like) pick
-- it up like any other addon's. Without those libraries a plain button of our own is
-- used. The same click also sits in Blizzard's addon menu at the minimap (see the TOC).
local _, ns = ...

local MM = {}
ns.Minimap = MM

local NAME = "CritReminder"
local ICON = "Interface\\AddOns\\CritReminder\\Media\\icon"
local dbIcon -- LibDBIcon, when it is used
local button -- our own button otherwise

local function OnClick(_, mouseButton)
	if mouseButton == "RightButton" then
		ns.Control:SetShown(not ns.Control:IsShown())
	else
		ns.Editor:Toggle()
	end
end

local function FillTooltip(tooltip)
	tooltip:AddLine("Crit Reminder", 1, 1, 1)
	tooltip:AddLine("Left-click: open the editor", 0.7, 0.7, 0.7)
	tooltip:AddLine("Right-click: show or hide the small box (Open, and a custom timeline's controls)", 0.7, 0.7, 0.7)
end

--- Blizzard's addon menu at the minimap (AddonCompartmentFunc in the TOC).
function CritReminder_OnAddonCompartmentClick(_, mouseButton)
	OnClick(nil, mouseButton)
end

--------------------------------------------------------------------------------
-- Own button (no LibDBIcon around)
--

local function PlaceOwn()
	local angle = math.rad(ns.db.minimap.minimapPos or 215)
	local radius = Minimap:GetWidth() / 2 + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function Own_OnDrag(self)
	local centreX, centreY = Minimap:GetCenter()
	local scale = Minimap:GetEffectiveScale()
	local x, y = GetCursorPosition()
	ns.db.minimap.minimapPos = math.deg(math.atan2(y / scale - centreY, x / scale - centreX)) % 360
	PlaceOwn()
end

local function CreateOwn()
	button = CreateFrame("Button", "CritReminderMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetSize(20, 20)
	background:SetPoint("TOPLEFT", 7, -5)
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", 7, -6)
	icon:SetTexture(ICON)
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	button:SetScript("OnClick", OnClick)
	button:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", Own_OnDrag) end)
	button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		FillTooltip(GameTooltip)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", GameTooltip_Hide)
	PlaceOwn()
end

--------------------------------------------------------------------------------
-- Setup
--

--- Show or hide the button after the setting changed.
function MM.Apply()
	local hide = ns.db.minimap.hide
	if dbIcon then
		if hide then dbIcon:Hide(NAME) else dbIcon:Show(NAME) end
	elseif button then
		button:SetShown(not hide)
	end
end

function MM.IsShown()
	return not ns.db.minimap.hide
end

function MM.SetShown(shown)
	ns.db.minimap.hide = not shown
	MM.Apply()
end

--- Create the button. Runs at login, when the other addons' libraries are loaded.
function MM.Setup()
	if dbIcon or button then return end
	local libStub = rawget(_G, "LibStub")
	local broker = libStub and libStub("LibDataBroker-1.1", true)
	local icons = libStub and libStub("LibDBIcon-1.0", true)
	if broker and icons then
		local object = broker:NewDataObject(NAME, {
			type = "launcher",
			text = "Crit Reminder",
			icon = ICON,
			OnClick = OnClick,
			OnTooltipShow = FillTooltip,
		})
		-- LibDBIcon keeps "hide" and "minimapPos" in the table it is given.
		icons:Register(NAME, object, ns.db.minimap)
		dbIcon = icons
	else
		CreateOwn()
	end
	MM.Apply()
end

ns:OnInit(function()
	ns:On("PLAYER_LOGIN", MM.Setup)
end)
