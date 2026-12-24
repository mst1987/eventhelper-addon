--[[
EventHelper events in the guild calendar - the page "Events" of the main
window (/ehs, logic in Events.lua).

One row per upcoming raid of this client: date, realm time, icon and name,
sign-ups, the calendar state as a word and one button for what is to do
("Im Kalender anlegen", "Aktualisieren", "Im Kalender löschen"). Nothing is
written to the calendar without that click. Top right "Kalender öffnen"; the
"Stand" line turns red when the data is older than three days. Without
calendar rights the list stays, the buttons are locked and say why.

Built like the guild bank page (GuildBankUI.lua) with the UIKit blocks.
]]

local EHS = EventHelperSync
local Events = EHS.Events
local Council = EHS.Council
local W = EHS.Widgets

local frame
local rows = {}
local offset = 0
local list = {}

local PAD = 16
local WIDTH = EHS.MainLayout.pageWidth
local LIST_WIDTH = WIDTH - 2 * PAD
local ROW_HEIGHT = 32      -- the least height; a row grows with a wrapped name or state
local ROW_PAD = 12         -- room above and below a wrapped text
local VISIBLE_ROWS = 13
local LIST_HEIGHT = VISIBLE_ROWS * ROW_HEIGHT
local ICON_SIZE = 22
local LIST_TOP = -104
local ROW_WIDTH = LIST_WIDTH - 6
local ROW_FONT = "GameFontHighlight"
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_Note_01"

-- Name and state wrap onto a second line instead of being cut off (texts are
-- never shortened); date, time and sign-ups are short and fit their width.
local COL = {
    date = { 8, 70 },
    time = { 80, 40 },
    icon = { 124, ICON_SIZE },
    name = { 150, 170 },
    signups = { 324, 32 },
    state = { 362, 116 },
    button = { 484, 146 },
}
local HEADER = {
    { "Datum", COL.date[1], COL.date[2] },
    { "Zeit", COL.time[1], COL.time[2] },
    { "Raid", COL.icon[1], COL.icon[2] + COL.name[2] + 4 },
    { "Anm.", COL.signups[1], COL.signups[2], "RIGHT" },
    { "Kalender", COL.state[1], COL.state[2] },
}

EHS.EventsLayout = {
    width = WIDTH, rowHeight = ROW_HEIGHT, rowPad = ROW_PAD, visibleRows = VISIBLE_ROWS,
    listHeight = LIST_HEIGHT, columns = COL, rowFont = ROW_FONT,
}

local WEEKDAY_SHORT = { "So", "Mo", "Di", "Mi", "Do", "Fr", "Sa" }
local WEEKDAY_LONG = { "Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag" }

local GREEN = { 0.31, 0.83, 0.31 }
local RED = { 0.88, 0.35, 0.31 }
local GOLD = { 1, 0.82, 0 }
local GREY = { 0.55, 0.53, 0.48 }

-- State: word, colour, button label (nil = no button).
local STATE = {
    reading = { "wird gelesen", GREY },
    unknown = { "nicht lesbar", GREY },
    ok = { "im Kalender", GREEN },
    changed = { "geändert", RED, "Aktualisieren" },
    missing = { "fehlt", GOLD, "Im Kalender anlegen" },
    creating = { "wird angelegt", GREY },
    started = { "begonnen", GREY },
    cancelled = { "abgesagt", RED, "Im Kalender löschen" },
    gone = { "abgesagt", GREY },
    dropped = { "entfällt", RED, "Im Kalender löschen" },
    opening = { "wird geöffnet", GREY },
    foreign = { "fremder Eintrag", GREY },
    inviting = { "lädt ein", GREY },
}
Events.STATE_TEXT = STATE

local function fmt2(n)
    return ("%02d"):format(math.floor(n or 0))
end

local function shortDate(clock)
    return ("%s %d.%d."):format(WEEKDAY_SHORT[clock.wday or 1] or "", math.floor(clock.day), math.floor(clock.month))
end

local function clockTime(clock)
    return fmt2(clock.hour) .. ":" .. fmt2(clock.minute)
end

--- The state word of a row (a changed row says what changed).
function Events.StateWord(row)
    if row.state == "changed" then return row.timeChanged and "Zeit geändert" or "Titel geändert" end
    local def = STATE[row.state]
    return def and def[1] or ""
end

--- The button label of a row, or nil.
function Events.ButtonLabel(row)
    if row.ready == "update" then return "Jetzt aktualisieren" end
    if row.ready == "delete" then return "Jetzt löschen" end
    if Events.CanInvite(row) then return "Setup einladen" end
    local def = STATE[row.state]
    return def and def[3] or nil
end

local function stampText(at)
    local t = date("*t", math.floor(at))
    return ("%s %d.%d.%d, %s:%s"):format(WEEKDAY_SHORT[t.wday] or "", t.day, t.month, t.year, fmt2(t.hour), fmt2(t.min))
end

-- ---------------------------------------------------------------------------
-- Tooltip
-- ---------------------------------------------------------------------------

local function addPair(label, value, r, g, b)
    GameTooltip:AddDoubleLine(label, value, 1, 0.82, 0, r or 1, g or 1, b or 1)
end

local function showRowTooltip(owner)
    local row = owner.data
    if not row then return end
    local ev = row.ev
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(ev.title ~= "" and ev.title or row.title)
    local clock = row.clock
    GameTooltip:AddLine(("%s, %d.%d.%d"):format(WEEKDAY_LONG[clock.wday or 1] or "", math.floor(clock.day),
        math.floor(clock.month), math.floor(clock.year)), 1, 1, 1)
    if not row.orphan then
        local span = clockTime(clock)
        if ev.endTime and ev.endTime > ev.startTime then
            span = span .. " - " .. clockTime(Events.RealmClock(ev.endTime))
        end
        addPair("EventHelper", span)
        if type(ev.leader) == "string" and ev.leader ~= "" then addPair("Leitung", ev.leader) end
        if tonumber(ev.signups) then addPair("Anmeldungen", tostring(math.floor(ev.signups))) end
        if type(ev.server) == "string" and ev.server ~= "" then addPair("Server", ev.server) end
        local invites = Events.InviteList(ev)
        if #invites > 0 then
            local group = type(ev.invites.group) == "string" and ev.invites.group or ""
            addPair("Setup", #invites .. " Chars" .. (group ~= "" and (" (" .. group .. ")") or ""))
        end
    end
    if row.oldClock then
        local old = ("%d.%d. %s"):format(row.oldClock.day, row.oldClock.month, clockTime(row.oldClock))
        if row.oldTitle and row.oldTitle ~= row.title then old = old .. ", " .. row.oldTitle end
        addPair("Im Kalender", old, RED[1], RED[2], RED[3])
    end

    local okRights, reason = Events.Rights()
    GameTooltip:AddLine(" ")
    if row.state == "changed" then
        GameTooltip:AddLine("Aktualisieren übernimmt die neue Zeit.", GREEN[1], GREEN[2], GREEN[3], true)
    elseif row.state == "cancelled" then
        GameTooltip:AddLine("Im EventHelper abgesagt.", RED[1], RED[2], RED[3], true)
    elseif row.state == "dropped" then
        GameTooltip:AddLine("Steht nicht mehr im EventHelper (gelöscht).", RED[1], RED[2], RED[3], true)
    elseif row.state == "foreign" then
        GameTooltip:AddLine("Der Kalender-Eintrag trägt keine EventHelper-Kennung und bleibt unangetastet.",
            0.6, 0.6, 0.6, true)
    elseif row.state == "inviting" then
        GameTooltip:AddLine("Lädt die Setup-Chars nacheinander in den Kalender-Termin ein.", 0.6, 0.6, 0.6, true)
    elseif Events.CanInvite(row) then
        GameTooltip:AddLine("Setup einladen lädt die Setup-Chars in den Kalender-Termin ein, die noch fehlen.",
            1, 1, 1, true)
    elseif row.state == "missing" then
        GameTooltip:AddLine("Legt ein Gilden-Event mit Anmeldung an. Die ganze Gilde sieht es.", 1, 1, 1, true)
        if #Events.InviteList(ev) > 0 then
            GameTooltip:AddLine("Die Setup-Chars werden gleich mit eingeladen.", 1, 1, 1, true)
        end
        if row.refused then
            GameTooltip:AddLine("Der Kalender-Eintrag gleichen Namens trägt keine EventHelper-Kennung und bleibt unangetastet.",
                0.6, 0.6, 0.6, true)
        end
    end
    if row.ready then
        GameTooltip:AddLine("Eintrag geöffnet und geprüft: noch einmal klicken.", GOLD[1], GOLD[2], GOLD[3], true)
    end
    if not okRights and Events.ButtonLabel(row) then
        GameTooltip:AddLine(Events.REASON_TEXT[reason] or "", RED[1], RED[2], RED[3], true)
    end
    GameTooltip:Show()
end

local function rightsTooltip(self)
    local _, reason = Events.Rights()
    if reason == "norights" then
        GameTooltip:AddLine("Keine Kalenderrechte")
        GameTooltip:AddLine("Dein Gildenrang darf keine Gilden-Events anlegen. Die Liste zeigt trotzdem, was im Kalender fehlt.",
            1, 1, 1, true)
    elseif reason == "noguild" then
        GameTooltip:AddLine("Keine Gilde")
        GameTooltip:AddLine("Gilden-Events gibt es nur in einer Gilde.", 1, 1, 1, true)
    elseif reason == "api" then
        GameTooltip:AddLine("Kalender nicht verfügbar")
        GameTooltip:AddLine("Dieser Client kann keine Gilden-Events anlegen.", 1, 1, 1, true)
    elseif self.data then
        return showRowTooltip(self)
    end
end

-- ---------------------------------------------------------------------------
-- Building
-- ---------------------------------------------------------------------------

local function cellText(parent, col, justify, wrap)
    local text = W.text(parent, ROW_FONT, justify)
    text:SetWidth(col[2])
    if text.SetWordWrap then text:SetWordWrap(wrap and true or false) end
    return text
end

local function buildRow(parent, index)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(ROW_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    EHS.Kit.RowBackground(row, index)

    local function cell(col, justify, wrap)
        local text = cellText(row, col, justify, wrap)
        text:SetPoint("LEFT", col[1], 0)
        return text
    end
    row.date = cell(COL.date)
    row.time = cell(COL.time)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON_SIZE, ICON_SIZE)
    row.icon:SetPoint("LEFT", COL.icon[1], 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.name = cell(COL.name, nil, true)
    row.signups = cell(COL.signups, "RIGHT")
    row.state = cell(COL.state, nil, true)

    row.button = EHS.Kit.Button(row, "", "secondary", COL.button[2], function(self)
        local data = self:GetParent().data
        if not data then return end
        local ok, done, why = pcall(Events.Click, data)
        if not ok then
            EHS:Debug("Kalender: Klick fehlgeschlagen:", tostring(done))
        elseif not done and why ~= "opening" and why ~= "foreign" and why ~= "inviting" then
            EHS:Debug("Kalender: nicht ausgeführt:", tostring(why))
        end
        EHS:RefreshEventsUI()
    end, rightsTooltip)
    row.button:SetPoint("LEFT", COL.button[1], 0)
    -- a locked button still explains itself (Retail: disabled buttons get no
    -- OnEnter without this)
    if row.button.SetMotionScriptsWhileDisabled then pcall(row.button.SetMotionScriptsWhileDisabled, row.button, true) end

    row:SetScript("OnEnter", showRowTooltip)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function openCalendar()
    if type(_G.ToggleCalendar) == "function" then
        if pcall(_G.ToggleCalendar) then return end
    end
    local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
    if load then pcall(load, "Blizzard_Calendar") end
    if type(_G.Calendar_Toggle) == "function" then pcall(_G.Calendar_Toggle) end
end
Events.OpenCalendarWindow = openCalendar

local function build(holder)
    local Kit = EHS.Kit
    frame = holder

    frame.title = Kit.Text(frame, "h2")
    frame.title:SetPoint("TOPLEFT", PAD, -14)
    frame.title:SetText("Events")

    -- "keine Kalenderrechte", grey, right of the title
    frame.rights = Kit.Text(frame, "hint")
    frame.rights:SetPoint("LEFT", frame.title, "RIGHT", 12, 0)

    frame.open = Kit.Button(frame, "Kalender öffnen", "secondary", 132, openCalendar,
        "Öffnet den Kalender des Spiels.")
    frame.open:SetPoint("TOPRIGHT", -PAD, -12)

    frame.header = Kit.Text(frame, "small")
    frame.header:SetPoint("TOPLEFT", PAD, -46)
    frame.header:SetWidth(LIST_WIDTH)

    frame.summary = Kit.Text(frame, "hint")
    frame.summary:SetPoint("TOPLEFT", PAD, -62)
    frame.summary:SetWidth(LIST_WIDTH)

    frame.columns = Kit.Header(frame, HEADER, LIST_WIDTH)
    frame.columns:SetPoint("TOPLEFT", PAD, LIST_TOP + 22)

    frame.list = CreateFrame("Frame", nil, frame)
    frame.list:SetPoint("TOPLEFT", PAD, LIST_TOP)
    frame.list:SetSize(LIST_WIDTH, LIST_HEIGHT)
    Kit.Border(frame.list, Kit.C.line)
    frame.list:EnableMouseWheel(true)
    frame.list:SetScript("OnMouseWheel", function(_, delta)
        -- rows differ in height: down only while the last raid is not shown
        if delta < 0 and frame.atEnd then return end
        offset = math.max(0, math.min(math.max(0, #list - 1), offset - delta * 3))
        EHS:RefreshEventsUI()
    end)
    for i = 1, VISIBLE_ROWS do rows[i] = buildRow(frame.list, i) end
    frame.listScroll = Kit.Thumb(frame.list)

    frame.empty = Kit.Empty(frame, LIST_WIDTH - 40)
    frame.empty:SetPoint("TOP", frame.list, "TOP", 0, -50)
    frame.emptyHint = Kit.Text(frame, "hint", "CENTER")
    frame.emptyHint:SetPoint("TOP", frame.empty, "BOTTOM", 0, -6)
    frame.emptyHint:SetWidth(LIST_WIDTH - 40)
end

-- ---------------------------------------------------------------------------
-- Refreshing
-- ---------------------------------------------------------------------------

local function headerText(data)
    if not data then return "" end
    local at = tonumber(data.generatedAt)
    if not at then return "" end
    local text = "Stand: " .. stampText(at)
    if Events.Stale(data) then return Council.Color(text .. ", älter als 3 Tage", RED[1], RED[2], RED[3]) end
    return text
end

local function summaryText(all)
    local missing, changed, gone = 0, 0, 0
    for _, row in ipairs(all) do
        if row.state == "missing" then missing = missing + 1
        elseif row.state == "changed" then changed = changed + 1
        elseif row.state == "cancelled" or row.state == "dropped" then gone = gone + 1 end
    end
    local parts = {}
    if missing > 0 then parts[#parts + 1] = Council.Color(("%d fehlen"):format(missing), GOLD[1], GOLD[2], GOLD[3]) end
    if changed > 0 then parts[#parts + 1] = Council.Color(("%d geändert"):format(changed), RED[1], RED[2], RED[3]) end
    if gone > 0 then parts[#parts + 1] = Council.Color(("%d entfallen"):format(gone), RED[1], RED[2], RED[3]) end
    if #parts == 0 then
        return #all > 0 and ("%d kommende Events, Kalender aktuell"):format(#all) or ""
    end
    return ("%d kommende Events: "):format(#all) .. table.concat(parts, ", ")
end

local function fillRow(row, data_, okRights)
    local ev = data_.ev
    row.date:SetText(shortDate(data_.clock))
    row.time:SetText(clockTime(data_.clock))
    row.icon:SetTexture((not data_.orphan and Events.IconFor(ev.title)) or DEFAULT_ICON)
    row.name:SetText(ev.title ~= "" and ev.title or data_.title)
    row.signups:SetText(tonumber(ev.signups) and tostring(math.floor(ev.signups)) or "-")
    local def = STATE[data_.state] or STATE.unknown
    row.state:SetText(Events.StateWord(data_))
    row.state:SetTextColor(def[2][1], def[2][2], def[2][3])
    local label = Events.ButtonLabel(data_)
    if label then
        row.button:SetLabel(label)
        row.button:SetActive(okRights and true or false)
        row.button:Show()
    else
        row.button:Hide()
    end
    local faded = data_.state == "gone" or data_.state == "started"
    for _, cell in ipairs({ row.date, row.time, row.icon, row.name, row.signups }) do
        cell:SetAlpha(faded and 0.5 or 1)
    end
end

local function textHeight(text)
    local ok, height = pcall(text.GetStringHeight, text)
    return ok and tonumber(height) or 0
end

--- The height a filled row needs: at least ROW_HEIGHT, more for a name or
-- state that wraps onto further lines.
local function rowHeight(row)
    local text = math.max(textHeight(row.name), textHeight(row.state))
    return math.max(ROW_HEIGHT, math.ceil(text + ROW_PAD))
end

--- Fills the rows from list[start + 1] on, one under the other, each as high
-- as its text needs, until the list area is full. Returns how many rows are
-- shown and whether the last raid is among them.
local function layoutRows(start, okRights)
    local y, count = 0, 0
    for i = 1, VISIBLE_ROWS do
        local row = rows[i]
        local data_ = list[start + i]
        local height
        if data_ then
            fillRow(row, data_, okRights)
            height = rowHeight(row)
            -- the first row always shows, later ones only when they fit
            if count > 0 and y + height > LIST_HEIGHT then data_ = nil end
        end
        row.data = data_
        row.button.data = data_
        if not data_ then
            row:Hide()
        else
            row:SetHeight(height)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -y)
            row:Show()
            y = y + height
            count = count + 1
        end
    end
    return count, start + count >= #list
end

function EHS:RefreshEventsUI()
    if not frame or not frame:IsShown() then return end
    local okRows, all, data, loaded = pcall(Events.Rows)
    if not okRows then
        EHS:Debug("Kalender: Liste nicht lesbar:", tostring(all))
        all, data = {}, nil
    end
    list = all
    local okRights, reason = Events.Rights()
    frame.rights:SetText(okRights and "" or (Events.REASON_TEXT[reason] or ""))
    frame.header:SetText(headerText(data))

    if not data then
        frame.summary:SetText("")
        frame.empty:SetText("Noch keine Event-Daten.")
        frame.emptyHint:SetText("Sync-Tool starten, danach /reload.")
    elseif #all == 0 then
        frame.summary:SetText("")
        frame.empty:SetText("Keine kommenden Events.")
        frame.emptyHint:SetText("Neue Raids kommen mit dem nächsten Sync.")
    else
        frame.summary:SetText(loaded and summaryText(all) or "Kalender wird gelesen.")
        frame.empty:SetText("")
        frame.emptyHint:SetText("")
    end

    if offset > math.max(0, #list - 1) then offset = math.max(0, #list - 1) end
    local count, atEnd = layoutRows(offset, okRights)
    -- no empty space at the end: scroll back while the last raid still fits
    while atEnd and offset > 0 do
        local fewer, stillEnd = layoutRows(offset - 1, okRights)
        if not stillEnd then
            count, atEnd = layoutRows(offset, okRights)
            break
        end
        offset, count = offset - 1, fewer
    end
    frame.atEnd = atEnd
    frame.shownRows = count
    frame.listScroll.Set(offset, #list, count)
end

local function upcomingCount()
    local ok, all = pcall(Events.Rows)
    if not ok then return 0 end
    local count = 0
    for _, row in ipairs(all) do
        if not row.orphan then count = count + 1 end
    end
    return count
end

EHS:RegisterPage({
    id = "events", label = "Events", order = 35, frameName = "EventHelperSyncEventsFrame",
    icon = DEFAULT_ICON,
    build = build, refresh = function() EHS:RefreshEventsUI() end,
    onShow = function() Events.Open() end,
    sub = function() return ("%d kommende"):format(upcomingCount()) end,
    badge = function()
        local ok, count = pcall(Events.ActionCount)
        return ok and count or 0
    end,
})
