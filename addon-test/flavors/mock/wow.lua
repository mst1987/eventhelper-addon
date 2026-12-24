--[[
A stand-in for the WoW client API, just enough to load EventHelperSync outside
the game. Two flavours, picked by run.js through __FLAVOR:

  anniversary  TBC Anniversary (Classic style): global GetItemInfo and
               GetAddOnMetadata, UIDropDownMenu, FauxScrollFrame,
               GameTooltip:HookScript("OnTooltipSetItem").
  forever      WoW Forever (Retail/Midnight based, Interface 16001): no such
               globals, only C_Item / C_AddOns; TooltipDataProcessor and
               MenuUtil; unknown events throw on RegisterEvent; the classic
               templates are left out on purpose, so the fallbacks get run.

Deliberately explicit: a widget method or global the addon calls that is not
here fails with "attempt to call a nil value" - the signal to add it, and to
check that the real clients have it.
]]

WoWMock = {
    flavor = __FLAVOR or "anniversary",
    now = 1791240000,
    prints = {},
    frames = {},
    items = {},
    shift = false,
    reloaded = false,
    postCalls = {},
}
local FOREVER = WoWMock.flavor == "forever"

unpack = unpack or table.unpack
-- Lua 5.1 (the game) has math.atan2, fengari (5.3) only the two-argument math.atan
math.atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

-- Events both clients know. Forever throws on anything else; Anniversary
-- accepts it silently. COMBAT_LOG_EVENT_UNFILTERED is forbidden on Forever.
local KNOWN_EVENTS = {
    ADDON_LOADED = true, PLAYER_LOGIN = true, PLAYER_LOGOUT = true, PLAYER_ENTERING_WORLD = true,
    ZONE_CHANGED_NEW_AREA = true, ENCOUNTER_END = true, PLAYER_REGEN_DISABLED = true,
    PLAYER_REGEN_ENABLED = true,
    -- the guild bank on both (Forever has no GUILDBANKFRAME_*)
    PLAYER_INTERACTION_MANAGER_FRAME_SHOW = true, PLAYER_INTERACTION_MANAGER_FRAME_HIDE = true,
    GUILDBANKBAGSLOTS_CHANGED = true,
}

-- The client templates the addon may inherit. `true` = the template only has
-- to exist; a function builds the parts the real template brings (the
-- children and methods UIKit.lua checks for), called after CreateFrame.
local function stubText(frame, key, font)
    frame[key] = frame:CreateFontString(nil, "OVERLAY", font)
    return frame[key]
end
local function stubButton(frame)
    frame:SetFontString(stubText(frame, "Text", "GameFontNormal"))
    -- Button:SetText writes into its font string, as in the game.
    function frame:SetText(text) self.Text:SetText(text) end
    function frame:GetText() return self.Text:GetText() end
end
local function stubCloseButton(frame)
    frame:SetScript("OnClick", function(self) self:GetParent():Hide() end)
end

local TEMPLATES = {
    BasicFrameTemplateWithInset = true, InputBoxTemplate = true, UIPanelScrollFrameTemplate = true,
    BackdropTemplate = true,
    UIPanelButtonTemplate = stubButton,
    UICheckButtonTemplate = function(frame) stubText(frame, "Text", "GameFontNormalSmall") end,
    UIPanelCloseButton = stubCloseButton,
    -- the old options slider: its texts are named after the slider
    OptionsSliderTemplate = function(frame)
        local name = frame:GetName() or ""
        for _, key in ipairs({ "Low", "High", "Text" }) do
            frame[key] = WoWMock.newWidget("FontString", name ~= "" and (name .. key) or nil, frame)
        end
    end,
    -- the slider of the new options (Baganator builds it this way on both
    -- clients): Back / Forward arrows, a Slider, callbacks through
    -- RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged)
    MinimalSliderWithSteppersTemplate = function(frame)
        frame.Slider = WoWMock.newWidget("Slider", nil, frame)
        frame.Back = WoWMock.newWidget("Button", nil, frame)
        frame.Forward = WoWMock.newWidget("Button", nil, frame)
        frame.RightText = WoWMock.newWidget("FontString", nil, frame)
        frame.__callbacks = {}
        function frame:RegisterCallback(event, fn, owner)
            self.__callbacks[#self.__callbacks + 1] = { event = event, fn = fn, owner = owner }
        end
        function frame:TriggerEvent(event, ...)
            for _, cb in ipairs(self.__callbacks) do
                if cb.event == event then cb.fn(cb.owner, ...) end
            end
        end
        function frame:Init(value, min, max, steps, formatters)
            self.__min, self.__max, self.__steps, self.__formatters = min, max, steps, formatters
            self.Slider:SetMinMaxValues(min, max)
            self.Slider:SetValue(value)
            self.__inited = true
        end
        function frame:SetValue(value)
            local before = self.Slider:GetValue()
            self.Slider:SetValue(value)
            local now = self.Slider:GetValue()
            if now ~= before then self:TriggerEvent(MinimalSliderWithSteppersMixin.Event.OnValueChanged, now) end
        end
        function frame:GetValue() return self.Slider:GetValue() end
        -- the arrows step one notch (the addon replaces this with its own step)
        frame.Back:SetScript("OnClick", function() frame:SetValue(frame:GetValue() - 1) end)
        frame.Forward:SetScript("OnClick", function() frame:SetValue(frame:GetValue() + 1) end)
    end,
    InsetFrameTemplate = function(frame)
        frame.Bg = frame:CreateTexture(nil, "BACKGROUND")
    end,
    ButtonFrameTemplate = function(frame)
        frame.Bg = frame:CreateTexture(nil, "BACKGROUND")
        frame.TitleContainer = WoWMock.newWidget("Frame", nil, frame)
        stubText(frame.TitleContainer, "TitleText", "GameFontNormal")
        function frame:SetTitle(text) self.TitleContainer.TitleText:SetText(text) end
        frame.CloseButton = WoWMock.newWidget("Button", nil, frame)
        stubCloseButton(frame.CloseButton)
        frame.Inset = WoWMock.newWidget("Frame", nil, frame)
        frame.portrait = frame:CreateTexture(nil, "OVERLAY")
    end,
}
if FOREVER then
    -- The new dropdown (Blizzard_Menu). The real Anniversary client has it too
    -- (Baganator, Auctionator use it there), but this mock's Anniversary has
    -- no MenuUtil, so the flat fallback is what the Anniversary specs see.
    TEMPLATES.WowStyle1DropdownTemplate = function(frame)
        stubText(frame, "Text", "GameFontHighlightSmall")
        frame.generateCount = 0
        function frame:SetupMenu(generator) self.menuGenerator = generator end
        function frame:GenerateMenu() self.generateCount = self.generateCount + 1 end
        frame:SetScript("OnClick", function(self) MenuUtil.CreateContextMenu(self, self.menuGenerator) end)
    end
else
    TEMPLATES.UIDropDownMenuTemplate = true
    TEMPLATES.FauxScrollFrameTemplate = true
end
WoWMock.templates = TEMPLATES
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }
GREEN_FONT_COLOR = { r = 0.1, g = 1, b = 0.1 }
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }
NORMAL_FONT_COLOR = { r = 1, g = 0.82, b = 0 }
RED_FONT_COLOR = { r = 1, g = 0.1, b = 0.1 }

-- Template lookup as the client answers it (both clients have C_XMLUtil).
C_XMLUtil = {}
function C_XMLUtil.GetTemplateInfo(name)
    if TEMPLATES[name] then return { type = "Frame", width = 0, height = 0 } end
    return nil
end
function ButtonFrameTemplate_HidePortrait(frame) if frame.portrait then frame.portrait:Hide() end end
function ButtonFrameTemplate_HideButtonBar() end

-- Widget methods that only have to exist.
local NOOP = {}
for _, name in ipairs({
    "SetAllPoints", "SetFrameStrata", "RegisterForClicks", "RegisterForDrag",
    "SetMovable", "EnableMouse", "EnableMouseWheel", "SetClampedToScreen", "StartMoving", "StopMovingOrSizing",
    "SetTexCoord", "SetVertexColor", "SetColorTexture", "SetJustifyH", "SetJustifyV",
    "SetFontObject", "SetMultiLine", "SetAutoFocus", "SetNumeric", "SetMaxLetters",
    "ClearFocus", "SetFocus", "HighlightText", "SetScrollChild", "SetHighlightTexture", "SetEnabled",
    "Enable", "Disable", "SetScale", "UnregisterEvent", "SetToplevel", "SetBlendMode",
    "SetNormalFontObject", "SetHighlightFontObject", "SetDisabledFontObject",
}) do
    NOOP[name] = function() end
end

local Widget = {}
local WidgetMT = {
    __index = function(_, key)
        return Widget[key] or NOOP[key]
    end,
}

local function newWidget(kind, name, parent)
    local w = setmetatable({
        -- Internal fields carry "__" so they never clash with what the addon
        -- stores on its frames (row.name, box.text, ...).
        __kind = kind, __parent = parent, __scripts = {}, __hooks = {}, __events = {}, __shown = true,
        __points = {}, __width = 0, __height = 0, __alpha = 1, __lines = {},
    }, WidgetMT)
    if type(name) == "string" then
        if parent and name:find("$parent", 1, true) then
            name = name:gsub("%$parent", parent.__name or "")
        end
        w.__name = name
        _G[name] = w
    end
    WoWMock.frames[#WoWMock.frames + 1] = w
    return w
end
WoWMock.newWidget = newWidget

function Widget:GetName() return self.__name end
function Widget:SetFontString(fs) self.__fontString = fs end
function Widget:GetFontString() return self.__fontString end
function Widget:GetParent() return self.__parent end
function Widget:SetScript(script, fn) self.__scripts[script] = fn end
function Widget:GetScript(script) return self.__scripts[script] end
function Widget:HookScript(script, fn)
    if FOREVER and script == "OnTooltipSetItem" then
        error(("%s doesn't have a \"%s\" script"):format(tostring(self.__name), script))
    end
    self.__hooks[script] = self.__hooks[script] or {}
    table.insert(self.__hooks[script], fn)
end
function Widget:RegisterEvent(event)
    if event == "COMBAT_LOG_EVENT_UNFILTERED" then error("ADDON_ACTION_FORBIDDEN") end
    if FOREVER and not KNOWN_EVENTS[event] then
        error(("Attempt to register unknown event \"%s\""):format(event))
    end
    self.__events[event] = true
end
function Widget:Show() self.__shown = true end
function Widget:Hide() self.__shown = false end
function Widget:SetShown(shown) self.__shown = shown and true or false end
function Widget:IsShown() return self.__shown end
--- Shown and every parent shown (a frame parented to a hidden one is not visible).
function Widget:IsVisible()
    local w = self
    while w do
        if not w.__shown then return false end
        w = w.__parent
    end
    return true
end
function Widget:SetText(text)
    self.__text = text
    -- an edit box fires OnTextChanged on SetText too (only hooks here: the
    -- addon's own boxes must not change behaviour in the older specs)
    if self.__kind == "EditBox" then
        for _, fn in ipairs(self.__hooks.OnTextChanged or {}) do fn(self, false) end
    end
end
function Widget:GetText() return self.__text end
function Widget:SetTextColor(r, g, b) self.__color = { r, g, b } end
function Widget:SetAlpha(a) self.__alpha = a end
function Widget:SetWidth(w) self.__width = w end
function Widget:SetSize(w, h) self.__width, self.__height = w, h end
function Widget:SetTexture(texture) self.__texture = texture end
function Widget:SetHeight(h) self.__height = h end
function Widget:GetWidth() return self.__width end
function Widget:GetHeight() return self.__height end
function Widget:GetStringWidth() return #(self.__text or "") * 6 end
-- kept so a guard spec can find single-line strings that would be cut
function Widget:SetWordWrap(wrap) self.__wordWrap = wrap end
-- 14 px per line; a wrapping string with a width breaks between words like the
-- client (6 px per byte, colour codes removed; a word longer than the width
-- takes as many lines as it needs)
WoWMock.LINE_HEIGHT = 14
function Widget:GetStringHeight()
    local text = (self.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    if text == "" then return 0 end
    local width = self.__width or 0
    if self.__wordWrap == false or width <= 0 then return WoWMock.LINE_HEIGHT end
    local lines, used = 1, 0
    for word in text:gmatch("%S+") do
        local w = #word * 6
        if used == 0 then
            used = w
        elseif used + 6 + w <= width then
            used = used + 6 + w
        else
            lines, used = lines + 1, w
        end
        while used > width do
            lines, used = lines + 1, used - width
        end
    end
    return lines * WoWMock.LINE_HEIGHT
end
function Widget:SetPoint(point, a, b, c, d)
    self.__points[#self.__points + 1] = { point, a, b, c, d }
end
function Widget:ClearAllPoints() self.__points = {} end
function Widget:GetPoint()
    local p = self.__points[1]
    if not p then return nil end
    -- SetPoint(point, relativeTo, relativePoint, x, y) or SetPoint(point, x, y)
    if type(p[2]) == "number" then return p[1], nil, p[1], p[2], p[3] end
    return p[1], p[2], p[3], p[4], p[5]
end
function Widget:SetFrameLevel(level) self.__level = level end
function Widget:GetFrameLevel()
    if self.__level then return self.__level end
    local p = self.__parent
    return p and (p:GetFrameLevel() + 1) or 0
end
function Widget:LockHighlight() self.__locked = true end
function Widget:UnlockHighlight() self.__locked = false end
-- Slider: clamped value, OnValueChanged (script + hooks) only on a change
function Widget:SetMinMaxValues(min, max) self.__min, self.__max = min, max end
function Widget:GetMinMaxValues() return self.__min, self.__max end
function Widget:SetValueStep(step) self.__step = step end
function Widget:SetObeyStepOnDrag(on) self.__obey = on end
function Widget:GetValue() return self.__value or self.__min or 0 end
function Widget:SetValue(value)
    if self.__min then value = math.max(self.__min, value) end
    if self.__max then value = math.min(self.__max, value) end
    if value == self.__value then return end
    self.__value = value
    if self.__scripts.OnValueChanged then self.__scripts.OnValueChanged(self, value, false) end
    for _, fn in ipairs(self.__hooks.OnValueChanged or {}) do fn(self, value, false) end
end
function Widget:SetChecked(checked) self.__checked = checked and true or false end
function Widget:GetChecked() return self.__checked end
function Widget:CreateTexture(name, layer) local t = newWidget("Texture", name, self) t.__layer = layer return t end
function Widget:CreateFontString(name, layer, font) local t = newWidget("FontString", name, self) t.__font = font return t end

-- Tooltips ---------------------------------------------------------------------------------

-- like the client: a new owner starts an empty tooltip
function Widget:SetOwner(owner) self.__owner = owner; self.__lines = {} end
function Widget:ClearLines()
    self.__lines = {}
end
local function addTooltipLine(self, left, right)
    self.__lines[#self.__lines + 1] = { left = left, right = right }
    local n = #self.__lines
    local name = self.__name or "Tooltip"
    local fs = _G[name .. "TextLeft" .. n] or newWidget("FontString", name .. "TextLeft" .. n, self)
    fs.__text = left
end
function Widget:AddLine(text) addTooltipLine(self, text) end
function Widget:AddDoubleLine(left, right) addTooltipLine(self, left, right) end
function Widget:NumLines() return #self.__lines end
function Widget:GetItem() return self.__itemName, self.__itemLink end

--- Plain text of all tooltip lines (colour codes removed), for assertions.
function WoWMock.TooltipText(tooltip)
    local out = {}
    for _, line in ipairs(tooltip.__lines) do
        local text = tostring(line.left or "")
        if line.right then text = text .. " | " .. tostring(line.right) end
        out[#out + 1] = (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    return table.concat(out, "\n")
end

--- What the client does when an item tooltip is set: the item line, then the
--- addon hooks of this flavour.
function WoWMock.ShowItem(tooltip, itemId)
    tooltip:ClearLines()
    local item = WoWMock.items[itemId] or { name = "Item " .. itemId }
    tooltip.__itemName = item.name
    tooltip.__itemLink = ("|cffa335ee|Hitem:%d::::::::70:::::|h[%s]|h|r"):format(itemId, item.name)
    tooltip:AddLine(item.name)
    if FOREVER then
        for _, fn in ipairs(WoWMock.postCalls[Enum.TooltipDataType.Item] or {}) do
            fn(tooltip, { type = Enum.TooltipDataType.Item, id = itemId })
        end
    else
        for _, fn in ipairs(tooltip.__hooks.OnTooltipSetItem or {}) do fn(tooltip) end
    end
end

-- Frames ------------------------------------------------------------------------------------

function CreateFrame(kind, name, parent, template)
    if template and not TEMPLATES[template] then
        error(("CreateFrame: Couldn't find inherited node \"%s\""):format(template))
    end
    local w = newWidget(kind, name, parent)
    w.__template = template
    if template and type(TEMPLATES[template]) == "function" then TEMPLATES[template](w) end
    return w
end

UIParent = newWidget("Frame", "UIParent")
Minimap = newWidget("Frame", "Minimap")
function Minimap:GetCenter() return 0, 0 end
function Minimap:GetEffectiveScale() return 1 end
GameTooltip = newWidget("GameTooltip", "GameTooltip")
ItemRefTooltip = newWidget("GameTooltip", "ItemRefTooltip")
ChatFontNormal = {}

--- Fire an event at every frame that registered it.
function WoWMock.Fire(event, ...)
    for _, frame in ipairs(WoWMock.frames) do
        if frame.__events[event] and frame.__scripts.OnEvent then
            frame.__scripts.OnEvent(frame, event, ...)
        end
    end
end

--- A click as the game runs it: PreClick, OnClick, PostClick - each script,
-- then what HookScript added to it.
function WoWMock.Click(widget, button)
    assert(widget.__scripts.OnClick, "widget has no OnClick")
    if widget.__kind == "CheckButton" then widget.__checked = not widget.__checked end
    for _, script in ipairs({ "PreClick", "OnClick", "PostClick" }) do
        if widget.__scripts[script] then widget.__scripts[script](widget, button or "LeftButton") end
        for _, fn in ipairs(widget.__hooks[script] or {}) do fn(widget, button or "LeftButton") end
    end
end

function WoWMock.Run(widget, script, ...)
    assert(widget.__scripts[script], "widget has no " .. script)
    return widget.__scripts[script](widget, ...)
end

-- Globals -----------------------------------------------------------------------------------

UISpecialFrames = {}
SlashCmdList = {}
RAID_CLASS_COLORS = {
    PRIEST = { r = 1, g = 1, b = 1 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 },
    SHAMAN = { r = 0, g = 0.44, b = 0.87 }, DRUID = { r = 1, g = 0.49, b = 0.04 },
}

function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    WoWMock.prints[#WoWMock.prints + 1] = table.concat(parts, " ")
end

function time(t)
    if t then return os.time(t) end
    return WoWMock.now
end
date = os.date
tinsert = table.insert
strlower = string.lower
function strtrim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
function strsplit(sep, text, limit)
    local out, start = {}, 1
    while true do
        if limit and #out == limit - 1 then break end
        local i = text:find(sep, start, true)
        if not i then break end
        out[#out + 1] = text:sub(start, i - 1)
        start = i + #sep
    end
    out[#out + 1] = text:sub(start)
    return unpack(out)
end

function InCombatLockdown() return false end
function IsShiftKeyDown() return WoWMock.shift end
function IsControlKeyDown() return WoWMock.ctrl end
function GetGuildInfo(unit) if unit == "player" then return WoWMock.guild end end
function UnitName() return "Gemli" end
function GetRealmName() return "Thunderstrike" end
function UnitFactionGroup() return "Alliance" end
-- Where the player is: WoWMock.instance = { name, type, id, zone } (nil = outside).
function GetInstanceInfo()
    local i = WoWMock.instance
    if not i then return "", "none" end
    return i.name or "", i.type or "raid", 0, "", 25, 0, false, i.id
end
function GetRealZoneText()
    local i = WoWMock.instance
    return i and (i.zone or i.name) or "Shattrath"
end
function GetCursorPosition() return WoWMock.cursorX or 0, WoWMock.cursorY or 0 end
function ReloadUI() WoWMock.reloaded = true end

C_Timer = {}
function C_Timer.NewTicker(_, fn) return { fn = fn, Cancel = function() end } end
function C_Timer.After(_, fn) fn() end

local function itemInfo(id)
    local item = WoWMock.items[tonumber(id)]
    if not item then return nil end
    return item.name, ("|cffa335ee|Hitem:%d|h[%s]|h|r"):format(id, item.name)
end

local function metadata(addon, field)
    if addon == "EventHelperSync" and field == "Version" then return __TOC_VERSION end
    return nil
end

if FOREVER then
    WOW_PROJECT_ID, WOW_PROJECT_MAINLINE = 1, 1
    Enum = { TooltipDataType = { Item = 0, Spell = 1 }, PlayerInteractionType = { GuildBanker = 10 } }
    C_Item = { GetItemInfo = itemInfo }
    C_AddOns = { GetAddOnMetadata = metadata }
    TooltipDataProcessor = {}
    function TooltipDataProcessor.AddTooltipPostCall(kind, fn)
        WoWMock.postCalls[kind] = WoWMock.postCalls[kind] or {}
        table.insert(WoWMock.postCalls[kind], fn)
    end
    function issecretvalue() return false end
    MenuUtil = {}
    function MenuUtil.CreateContextMenu(owner, generator)
        local root = { entries = {} }
        function root:CreateRadio(text, isSelected, setSelected)
            self.entries[#self.entries + 1] = { text = text, isSelected = isSelected, setSelected = setSelected }
        end
        function root:CreateButton(text, callback)
            self.entries[#self.entries + 1] = { text = text, callback = callback }
        end
        function root:CreateTitle(text) self.entries[#self.entries + 1] = { title = text } end
        generator(owner, root)
        MenuUtil.lastMenu = root
        return root
    end
else
    WOW_PROJECT_ID, WOW_PROJECT_MAINLINE = 5, 1
    Enum = {}
    GetItemInfo = itemInfo
    GetAddOnMetadata = metadata

    WoWMock.dropdown = { buttons = {} }
    function UIDropDownMenu_SetWidth() end
    function UIDropDownMenu_Initialize(frame, fn) frame.initialize = fn end
    function UIDropDownMenu_CreateInfo() return {} end
    function UIDropDownMenu_AddButton(info) table.insert(WoWMock.dropdown.buttons, info) end
    function UIDropDownMenu_SetSelectedValue(frame, value) frame.selectedValue = value end
    function UIDropDownMenu_SetText(frame, text) frame.__text = text end

    function FauxScrollFrame_Update(frame, total) frame.total = total end
    function FauxScrollFrame_GetOffset(frame) return frame.fauxOffset or 0 end
    function FauxScrollFrame_OnVerticalScroll(frame, value, rowHeight, update)
        frame.fauxOffset = math.floor(value / rowHeight)
        update()
    end
end

-- Bags, cursor and mail ---------------------------------------------------------------------
-- Immediate (no locks, no delays; ../mock/wow.lua has the slow client).
-- Anniversary: the old bag globals and the scrolling MailEditBox (GetInputText);
-- Forever: C_Container only and SendMailBodyEditBox - as Blizzard's
-- MailFrame.lua of each client has it (wow-ui-source, branches
-- classic_anniversary and forever). WoWMock.mailBlock = true makes the item
-- calls raise, as a client that forbids them.

for _, event in ipairs({ "MAIL_SHOW", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "MAIL_SEND_INFO_UPDATE",
    "BAG_UPDATE_DELAYED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "UI_ERROR_MESSAGE", "UI_INFO_MESSAGE" }) do
    KNOWN_EVENTS[event] = true
end
Enum.PlayerInteractionType = Enum.PlayerInteractionType or {}
Enum.PlayerInteractionType.MailInfo = 17
ATTACHMENTS_MAX_SEND = 12
NUM_BAG_SLOTS = 4

function Widget:SetID(id) self.__id = id end
function Widget:GetID() return self.__id or 0 end
function Widget:GetInputText() return self.__text end

WoWMock.bags = {}
WoWMock.cursor = nil
WoWMock.attachments = {}
WoWMock.sendCalls = {}
WoWMock.addonSendCalls = 0

local function bagSlot(bag, slot)
    local b = WoWMock.bags[bag]
    return b and b.slots[slot] or nil
end

local function mailItemLink(id)
    return ("|cffffffff|Hitem:%d|h[Item %d]|h|r"):format(id, id)
end

local function guard(fname)
    if WoWMock.mailBlock then error("Interface action failed because of an AddOn: " .. fname) end
end

local function numSlots(bag) return WoWMock.bags[bag] and WoWMock.bags[bag].size or 0 end
local function numFree(bag)
    local b = WoWMock.bags[bag]
    if not b then return 0, 0 end
    local free = 0
    for slot = 1, b.size do if not b.slots[slot] then free = free + 1 end end
    return free, 0
end
local function pickup(bag, slot)
    guard("PickupContainerItem")
    local item, cursor = bagSlot(bag, slot), WoWMock.cursor
    if not cursor then
        if item then WoWMock.cursor = { id = item.id, count = item.count, bag = bag, slot = slot } end
    elseif not item then
        WoWMock.bags[bag].slots[slot] = { id = cursor.id, count = cursor.count }
        if cursor.bankTab then
            WoWMock.BankTook(cursor.bankTab, cursor.bankSlot, cursor.count)
        elseif cursor.split then
            bagSlot(cursor.bag, cursor.slot).count = bagSlot(cursor.bag, cursor.slot).count - cursor.count
        else
            WoWMock.bags[cursor.bag].slots[cursor.slot] = nil
        end
        WoWMock.cursor = nil
    end
end
local function split(bag, slot, count)
    guard("SplitContainerItem")
    local item = bagSlot(bag, slot)
    if item and not WoWMock.cursor and count < item.count then
        WoWMock.cursor = { id = item.id, count = count, bag = bag, slot = slot, split = true }
    end
end

if FOREVER then
    C_Container = {
        GetContainerNumSlots = numSlots, GetContainerNumFreeSlots = numFree,
        PickupContainerItem = pickup, SplitContainerItem = split,
        GetContainerItemInfo = function(bag, slot)
            local item = bagSlot(bag, slot)
            if not item then return nil end
            return { stackCount = item.count, isLocked = false, itemID = item.id, hyperlink = mailItemLink(item.id), isBound = false }
        end,
    }
else
    GetContainerNumSlots, GetContainerNumFreeSlots = numSlots, numFree
    PickupContainerItem, SplitContainerItem = pickup, split
    function GetContainerItemInfo(bag, slot)
        local item = bagSlot(bag, slot)
        if not item then return nil end
        return 134400, item.count, false, 1, false, false, mailItemLink(item.id), false, false, item.id
    end
end

--- { [bag] = { [slot] = { id, count } } }, bags 0-4 with 16 slots each.
function WoWMock.SetBags(content)
    WoWMock.bags = {}
    for bag = 0, 4 do
        WoWMock.bags[bag] = { size = 16, slots = {} }
        for slot, item in pairs(content[bag] or {}) do
            WoWMock.bags[bag].slots[slot] = { id = item[1], count = item[2] }
        end
    end
end

function CursorHasItem() return WoWMock.cursor ~= nil end
function ClearCursor() WoWMock.cursor = nil end

-- The guild bank (immediate) ------------------------------------------------------------------
-- WoWMock.bank.tabs[i] = { name, remaining (-1 = unlimited), slots = { [slot] = { id, count } } };
-- The withdraw calls act on the current tab only (WoWMock.bank.current,
-- SetCurrentGuildBankTab; on another tab nothing happens, listed as
-- "<name>@other"). WoWMock.bankBlock = "event" fires ADDON_ACTION_BLOCKED for
-- them (they do nothing), "error" makes them raise; WoWMock.bankRefuse =
-- "text" answers them with UI_ERROR_MESSAGE. Calls are listed in
-- WoWMock.bank.calls, tab selects in WoWMock.bank.switches. The bag frames of
-- the guild bank: Anniversary has GuildBankColumnXButtonY, Forever
-- GuildBankFrame.Columns[x].Buttons[y].

WoWMock.bank = { tabs = {}, current = 1, calls = {}, queries = {}, switches = {} }

local function bankItem(tab, slot)
    local t = WoWMock.bank.tabs[tab]
    return t and t.slots[slot] or nil
end

--- Whether a withdraw call does nothing (another tab, blocked, refused).
local function bankGuard(fname, tab)
    if tab ~= WoWMock.bank.current then
        table.insert(WoWMock.bank.calls, fname .. "@other")
        return true
    end
    table.insert(WoWMock.bank.calls, fname)
    if WoWMock.bankBlock == "event" then
        WoWMock.Fire("ADDON_ACTION_BLOCKED", "EventHelperSync", fname)
        return true
    end
    if WoWMock.bankBlock then error("Interface action failed because of an AddOn: " .. fname) end
    if WoWMock.bankRefuse then
        WoWMock.Fire("UI_ERROR_MESSAGE", 51, WoWMock.bankRefuse)
        return true
    end
    return false
end

function WoWMock.BankTook(tab, slot, count)
    local t = WoWMock.bank.tabs[tab]
    local item = t.slots[slot]
    item.count = item.count - count
    if item.count <= 0 then t.slots[slot] = nil end
    if t.remaining and t.remaining > 0 then t.remaining = t.remaining - 1 end
end

function GetNumGuildBankTabs() return #WoWMock.bank.tabs end
function GetGuildBankTabInfo(tab)
    local t = WoWMock.bank.tabs[tab]
    if not t then return nil end
    local remaining = t.remaining or -1
    -- name, icon, isViewable, canDeposit, numWithdrawals, remainingWithdrawals
    return t.name, 133784, true, true, remaining < 0 and -1 or 10, remaining
end
function GetGuildBankItemLink(tab, slot)
    local item = bankItem(tab, slot)
    return item and mailItemLink(item.id) or nil
end
function GetGuildBankItemInfo(tab, slot)
    local item = bankItem(tab, slot)
    if not item then return nil, 0, false end
    return 134400, item.count, false, false, 1
end
function GetGuildBankMoney() return 0 end
function GetCurrentGuildBankTab() return WoWMock.bank.current end
function SetCurrentGuildBankTab(tab)
    table.insert(WoWMock.bank.switches, tab)
    WoWMock.bank.current = tab
end
function QueryGuildBankTab(tab)
    table.insert(WoWMock.bank.queries, tab)
    WoWMock.Fire("GUILDBANKBAGSLOTS_CHANGED")
end
function AutoStoreGuildBankItem(tab, slot)
    if bankGuard("AutoStoreGuildBankItem", tab) then return end
    local item = bankItem(tab, slot)
    if not item or WoWMock.bank.tabs[tab].remaining == 0 then return end
    for bag = 0, 4 do
        local b = WoWMock.bags[bag]
        for s = 1, b and b.size or 0 do
            if not b.slots[s] then
                b.slots[s] = { id = item.id, count = item.count }
                WoWMock.BankTook(tab, slot, item.count)
                return
            end
        end
    end
end
function SplitGuildBankItem(tab, slot, count)
    if bankGuard("SplitGuildBankItem", tab) then return end
    local item = bankItem(tab, slot)
    if item and not WoWMock.cursor and count < item.count and WoWMock.bank.tabs[tab].remaining ~= 0 then
        WoWMock.cursor = { id = item.id, count = count, bankTab = tab, bankSlot = slot, split = true }
    end
end

WoWMock.bankButtons = {}
if FOREVER then
    GuildBankFrame = newWidget("Frame", "GuildBankFrame")
    GuildBankFrame.Columns = {}
    for column = 1, 7 do
        GuildBankFrame.Columns[column] = { Buttons = {} }
        for index = 1, 14 do
            local button = newWidget("Button", nil, GuildBankFrame)
            GuildBankFrame.Columns[column].Buttons[index] = button
            WoWMock.bankButtons[(column - 1) * 14 + index] = button
        end
    end
else
    for column = 1, 7 do
        for index = 1, 14 do
            WoWMock.bankButtons[(column - 1) * 14 + index] =
                newWidget("Button", "GuildBankColumn" .. column .. "Button" .. index)
        end
    end
end

function ClickSendMailItemButton(index, clear)
    guard("ClickSendMailItemButton")
    if clear then
        WoWMock.attachments[index] = nil
        return
    end
    local cursor = WoWMock.cursor
    if not cursor then return end
    WoWMock.cursor = nil
    WoWMock.attachments[index] = { id = cursor.id, count = cursor.count, bag = cursor.bag, slot = cursor.slot }
end
function GetSendMailItem(index)
    local a = WoWMock.attachments[index]
    if not a then return nil end
    return "Item " .. a.id, a.id, 134400, a.count, 1, true
end
function GetSendMailItemLink(index)
    local a = WoWMock.attachments[index]
    return a and mailItemLink(a.id) or nil
end

-- the send frame
MailFrameTab2 = newWidget("Button", "MailFrameTab2")
WoWMock.mailTab = 1
function MailFrameTab_OnClick(_, tab) WoWMock.mailTab = tab end
newWidget("EditBox", "SendMailNameEditBox")
newWidget("EditBox", "SendMailSubjectEditBox")
if FOREVER then newWidget("EditBox", "SendMailBodyEditBox") else newWidget("EditBox", "MailEditBox") end

function SendMail(recipient, subject, body)
    WoWMock.sendCalls[#WoWMock.sendCalls + 1] = { recipient = recipient, subject = subject, body = body }
    if not WoWMock.playerClicking then WoWMock.addonSendCalls = WoWMock.addonSendCalls + 1 end
end

--- The body as Blizzard's SendMailFrame_SendMail reads it on this client.
function WoWMock.MailBody()
    if FOREVER then return SendMailBodyEditBox:GetText() end
    return MailEditBox:GetInputText()
end

-- Blizzard's Send button: OnClick -> SendMailFrame_SendMail -> SendMail.
function SendMailFrame_SendMail()
    SendMail(SendMailNameEditBox:GetText(), SendMailSubjectEditBox:GetText(), WoWMock.MailBody())
end
newWidget("Button", "SendMailMailButton")
SendMailMailButton:SetScript("OnClick", function() SendMailFrame_SendMail() end)

function hooksecurefunc(a, b, c)
    local tbl, name, fn = _G, a, b
    if type(a) == "table" then tbl, name, fn = a, b, c end
    local original = tbl[name]
    assert(type(original) == "function", "hooksecurefunc: no function " .. tostring(name))
    tbl[name] = function(...)
        local results = { original(...) }
        fn(...)
        return unpack(results)
    end
end

--- The player clicks "Senden", then the server confirms. Blizzard's mail
-- frame resets the send frame before the addon sees MAIL_SEND_SUCCESS.
function WoWMock.SendAndConfirm()
    WoWMock.playerClicking = true
    WoWMock.Click(SendMailMailButton)
    WoWMock.playerClicking = false
    for index, a in pairs(WoWMock.attachments) do
        local item = bagSlot(a.bag, a.slot)
        if item then WoWMock.bags[a.bag].slots[a.slot] = nil end
        WoWMock.attachments[index] = nil
    end
    SendMailNameEditBox:SetText("")
    SendMailSubjectEditBox:SetText("")
    if FOREVER then SendMailBodyEditBox:SetText("") else MailEditBox:SetText("") end
    WoWMock.Fire("MAIL_SEND_SUCCESS")
end

function WoWMock.OpenMailbox()
    if FOREVER then
        WoWMock.Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.MailInfo)
    else
        WoWMock.Fire("MAIL_SHOW")
    end
end
function WoWMock.CloseMailbox()
    if FOREVER then
        WoWMock.Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", Enum.PlayerInteractionType.MailInfo)
    else
        WoWMock.Fire("MAIL_CLOSED")
    end
end

-- The bag frames: Anniversary has one frame per bag with named item buttons,
-- Forever the combined bag with EnumerateValidItems.
WoWMock.itemButtons = {}
if FOREVER then
    ContainerFrameCombinedBags = newWidget("Frame", "ContainerFrameCombinedBags")
    ContainerFrameCombinedBags.__shown = false
    for bag = 0, 4 do
        for slot = 1, 16 do
            local button = newWidget("Button", nil, ContainerFrameCombinedBags)
            button:SetID(slot)
            function button:GetBagID() return bag end
            WoWMock.itemButtons[bag .. ":" .. slot] = button
        end
    end
    function ContainerFrameCombinedBags:EnumerateValidItems()
        local list = {}
        for _, button in pairs(WoWMock.itemButtons) do list[#list + 1] = button end
        local i = 0
        return function()
            i = i + 1
            if list[i] then return i, list[i] end
        end
    end
    function WoWMock.ShowBags(shown) ContainerFrameCombinedBags.__shown = shown end
else
    local frames = {}
    for bag = 0, 4 do
        local f = newWidget("Frame", "ContainerFrame" .. (bag + 1))
        f:SetID(bag)
        f.__shown = false
        frames[#frames + 1] = f
        for slot = 1, 16 do
            -- the buttons run backwards, as in the game: Item1 is the last slot
            local button = newWidget("Button", "ContainerFrame" .. (bag + 1) .. "Item" .. (17 - slot), f)
            button:SetID(slot)
            WoWMock.itemButtons[bag .. ":" .. slot] = button
        end
    end
    function WoWMock.ShowBags(shown)
        for _, f in ipairs(frames) do f.__shown = shown end
    end
end

-- Calendar ------------------------------------------------------------------------------------
-- C_Calendar as warcraft.wiki.gg documents it for Retail (reading confirmed on
-- Forever by Questie/RXPGuides; writing unverified there). Both flavors get it,
-- the Events page is the same on both. WoWMock.calendar.events["Y-M-D"] holds
-- the day's entries; every write call is logged in WoWMock.calendar.calls.
-- WoWMock.realmOffset shifts the realm clock against GetServerTime().

for _, event in ipairs({ "CALENDAR_UPDATE_EVENT_LIST", "CALENDAR_OPEN_EVENT", "CALENDAR_UPDATE_ERROR",
    "CALENDAR_ACTION_PENDING", "CALENDAR_UPDATE_INVITE_LIST", "CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME",
    "CALENDAR_UPDATE_ERROR_WITH_COUNT" }) do
    KNOWN_EVENTS[event] = true
end
Enum.CalendarEventType = Enum.CalendarEventType or { Raid = 0, Dungeon = 1, PvP = 2, Meeting = 3, Other = 4 }

WoWMock.realmOffset = 0
WoWMock.calendar = { events = {}, calls = {}, canAdd = true, canEditGuild = true, openAsync = false,
    failInvite = {}, pending = false, namesReady = true }

function GetServerTime() return WoWMock.now end
function IsInGuild() return WoWMock.guild ~= nil end
function CanEditGuildEvent() return WoWMock.calendar.canEditGuild end

C_DateAndTime = {}
function C_DateAndTime.GetCurrentCalendarTime()
    local t = os.date("*t", WoWMock.now + WoWMock.realmOffset)
    return { year = t.year, month = t.month, monthDay = t.day, weekday = t.wday, hour = t.hour, minute = t.min }
end

local function calLog(name, ...)
    local entry = { name = name, args = { ... } }
    table.insert(WoWMock.calendar.calls, entry)
end

local function calMonth()
    local cal = WoWMock.calendar
    if not cal.month then
        local now = C_DateAndTime.GetCurrentCalendarTime()
        cal.month, cal.year = now.month, now.year
    end
    return cal.month, cal.year
end

local function calShift(offset)
    local month, year = calMonth()
    month = month + offset
    while month > 12 do month, year = month - 12, year + 1 end
    while month < 1 do month, year = month + 12, year - 1 end
    return month, year
end

local function calDay(offset, day)
    local month, year = calShift(offset)
    local key = ("%d-%d-%d"):format(year, month, day)
    WoWMock.calendar.events[key] = WoWMock.calendar.events[key] or {}
    return WoWMock.calendar.events[key], year, month
end

--- Puts an entry into the mock calendar.
function WoWMock.AddCalendarEvent(year, month, day, entry)
    local key = ("%d-%d-%d"):format(year, month, day)
    WoWMock.calendar.events[key] = WoWMock.calendar.events[key] or {}
    entry.calendarType = entry.calendarType or "GUILD_EVENT"
    table.insert(WoWMock.calendar.events[key], entry)
    return entry
end

--- All entries as a flat list { year, month, day, entry }.
function WoWMock.CalendarEntries()
    local out = {}
    for key, list in pairs(WoWMock.calendar.events) do
        local y, m, d = key:match("(%d+)-(%d+)-(%d+)")
        for _, entry in ipairs(list) do
            out[#out + 1] = { year = tonumber(y), month = tonumber(m), day = tonumber(d), entry = entry }
        end
    end
    return out
end

--- The names of the logged calls, in order.
function WoWMock.CalendarCallNames()
    local names = {}
    for _, call in ipairs(WoWMock.calendar.calls) do names[#names + 1] = call.name end
    return names
end

C_Calendar = {}
function C_Calendar.OpenCalendar()
    calLog("OpenCalendar")
    WoWMock.Fire("CALENDAR_UPDATE_EVENT_LIST")
end
function C_Calendar.GetMonthInfo(offset)
    local month, year = calShift(offset or 0)
    return { month = month, year = year, numDays = 31, firstWeekday = 1 }
end
function C_Calendar.SetAbsMonth(month, year)
    calLog("SetAbsMonth", month, year)
    WoWMock.calendar.month, WoWMock.calendar.year = month, year
end
function C_Calendar.GetNumDayEvents(offset, day)
    local list = calDay(offset, day)
    return #list
end
function C_Calendar.GetDayEvent(offset, day, index)
    local list, year, month = calDay(offset, day)
    local e = list[index]
    if not e then return nil end
    return {
        title = e.title, calendarType = e.calendarType, sequenceType = e.sequenceType or "",
        iconTexture = e.icon, eventType = e.eventType or 0,
        startTime = { year = year, month = month, monthDay = day, hour = e.hour, minute = e.minute },
    }
end
function C_Calendar.CanAddEvent() return WoWMock.calendar.canAdd end
function C_Calendar.CreateGuildSignUpEvent()
    calLog("CreateGuildSignUpEvent")
    WoWMock.calendar.draft = { calendarType = "GUILD_EVENT" }
    WoWMock.calendar.open = nil
end
local function target()
    return WoWMock.calendar.draft or WoWMock.calendar.open
end
function C_Calendar.EventSetTitle(title) calLog("EventSetTitle", title); target().title = title end
function C_Calendar.EventSetDescription(text) calLog("EventSetDescription", text); target().description = text end
function C_Calendar.EventSetDate(month, day, year)
    calLog("EventSetDate", month, day, year)
    local t = target()
    t.month, t.day, t.year = month, day, year
end
function C_Calendar.EventSetTime(hour, minute)
    calLog("EventSetTime", hour, minute)
    local t = target()
    t.hour, t.minute = hour, minute
end
function C_Calendar.EventSetType(kind) calLog("EventSetType", kind); target().eventType = kind end
function C_Calendar.EventSetTextureID(index) calLog("EventSetTextureID", index); target().textureIndex = index end
WoWMock.calendar.textures = {
    { title = "Karazhan", iconTexture = "Interface\\LFGFrame\\LFGIcon-Karazhan" },
    { title = "Gruul's Lair", iconTexture = "Interface\\LFGFrame\\LFGIcon-GruulsLair" },
}
function C_Calendar.EventGetTextures() return WoWMock.calendar.textures end
function C_Calendar.AddEvent()
    calLog("AddEvent")
    local d = WoWMock.calendar.draft
    WoWMock.calendar.draft = nil
    WoWMock.AddCalendarEvent(d.year, d.month, d.day, d)
    WoWMock.Fire("CALENDAR_UPDATE_EVENT_LIST")
end
function C_Calendar.OpenEvent(offset, day, index)
    calLog("OpenEvent", offset, day, index)
    local list, year, month = calDay(offset, day)
    WoWMock.calendar.open = list[index]
    WoWMock.calendar.openWhere = { list = list, index = index, year = year, month = month, day = day }
    WoWMock.calendar.draft = nil
    if WoWMock.calendar.openAsync then
        WoWMock.calendar.openArrived = false
    else
        WoWMock.calendar.previous = { event = list[index], where = WoWMock.calendar.openWhere }
        WoWMock.Fire("CALENDAR_OPEN_EVENT", "GUILD")
    end
end
-- Until the answer arrives (openAsync) the client still holds the event that
-- was open before (reviewer's assumption, unverified on Forever): IsEventOpen
-- and GetEventInfo report that one, not nothing.
local function shownEvent()
    local cal = WoWMock.calendar
    if cal.openAsync and not cal.openArrived then
        local prev = cal.previous
        return prev and prev.event, prev and prev.where
    end
    return cal.open, cal.openWhere
end
function C_Calendar.IsEventOpen()
    return (shownEvent()) ~= nil
end
function C_Calendar.GetEventInfo()
    local e, where = shownEvent()
    if not e then return nil end
    return { title = e.title, description = e.description or "", calendarType = e.calendarType,
        time = { hour = e.hour, minute = e.minute, year = where and where.year, month = where and where.month,
            monthDay = where and where.day } }
end
--- Lets the pending OpenEvent arrive (openAsync).
function WoWMock.ArriveOpenEvent()
    local cal = WoWMock.calendar
    cal.openArrived = true
    if cal.open then cal.previous = { event = cal.open, where = cal.openWhere } end
    WoWMock.Fire("CALENDAR_OPEN_EVENT", "GUILD")
end
function C_Calendar.UpdateEvent()
    calLog("UpdateEvent")
    local e, where = WoWMock.calendar.open, WoWMock.calendar.openWhere
    if e and where and (e.year ~= where.year or e.month ~= where.month or e.day ~= where.day) and e.year then
        table.remove(where.list, where.index)
        WoWMock.AddCalendarEvent(e.year, e.month, e.day, e)
    end
    WoWMock.Fire("CALENDAR_UPDATE_EVENT_LIST")
end
function C_Calendar.CloseEvent()
    calLog("CloseEvent")
    WoWMock.calendar.open, WoWMock.calendar.draft, WoWMock.calendar.openWhere = nil, nil, nil
end
-- Invites (wow-ui-source, forever + classic_anniversary: EventInvite without
-- restrictions, GetNumInvites/EventGetInvite on the open event or the draft).
-- An entry's invites = { { name = "..." }, ... }; WoWMock.calendar.failInvite[name]
-- answers with CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME, .pending is
-- IsActionPending, .namesReady is AreNamesReady.
local function inviteList()
    local t = target()
    if not t then return nil end
    t.invites = t.invites or {}
    return t.invites
end
function C_Calendar.EventInvite(name)
    calLog("EventInvite", name)
    local fail = WoWMock.calendar.failInvite[name]
    if fail then
        WoWMock.Fire("CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME", fail, name)
        return
    end
    local list = inviteList()
    if list then list[#list + 1] = { name = name } end
end
function C_Calendar.GetNumInvites()
    local list = inviteList()
    return list and #list or 0
end
function C_Calendar.EventGetInvite(index)
    local list = inviteList()
    local entry = list and list[index]
    if not entry then return nil end
    return { name = entry.name, level = 70, className = "", classFilename = entry.class or "" }
end
function C_Calendar.CanSendInvite() return true end
function C_Calendar.IsActionPending() return WoWMock.calendar.pending end
function C_Calendar.AreNamesReady() return WoWMock.calendar.namesReady end
function C_Calendar.ContextMenuSelectEvent(offset, day, index)
    calLog("ContextMenuSelectEvent", offset, day, index)
    local list = calDay(offset, day)
    WoWMock.calendar.selected = { list = list, index = index }
end
function C_Calendar.ContextMenuEventRemove()
    calLog("ContextMenuEventRemove")
    local sel = WoWMock.calendar.selected
    if sel then table.remove(sel.list, sel.index) end
    WoWMock.calendar.selected = nil
    WoWMock.Fire("CALENDAR_UPDATE_EVENT_LIST")
end

-- Assertions ----------------------------------------------------------------------------------

__ASSERTIONS = 0
function expect(condition, message)
    __ASSERTIONS = __ASSERTIONS + 1
    if not condition then error("expectation failed: " .. tostring(message), 2) end
end
function expectEqual(actual, expected, label)
    __ASSERTIONS = __ASSERTIONS + 1
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(tostring(label), tostring(expected), tostring(actual)), 2)
    end
end
--- The text without WoW colour codes.
function plain(text)
    return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
