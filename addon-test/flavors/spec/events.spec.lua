-- The Events page on both clients: the version filter (classic never, the
-- other client's events never, empty/unknown always), order, realm time, the
-- states (missing, ok, changed, cancelled, gone, dropped, foreign, opening),
-- one click per write and never one without a click, the marker, the rights,
-- a missing calendar API, the empty states, the tooltips and the rail.
local EHS = EventHelperSync
local Events = EHS.Events
local FOREVER = WoWMock.flavor == "forever"
WoWMock.guild = "Pulse"

WoWMock.Fire("ADDON_LOADED", "EventHelperSync")
load(__EVENTS_FIXTURE)()
WoWMock.Fire("PLAYER_LOGIN")

expectEqual(EHS:ClientProject(), FOREVER and "forever" or "tbc", "client project")
expect(Events.state.loaded, "the calendar list arrived after login")

local function called(name)
    for _, n in ipairs(WoWMock.CalendarCallNames()) do
        if n == name then return true end
    end
    return false
end
local function countCalls(name)
    local count = 0
    for _, n in ipairs(WoWMock.CalendarCallNames()) do
        if n == name then count = count + 1 end
    end
    return count
end
local function lastCall(name)
    local found
    for _, c in ipairs(WoWMock.calendar.calls) do
        if c.name == name then found = c end
    end
    return found
end
local function joined(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = tostring(v) end
    return table.concat(out, ",")
end

EHS:ShowMain("events")
local win = EventHelperSyncEventsFrame
expect(win and win:IsShown(), "events page shown")
expectEqual(win.title:GetText(), "Events", "title")
expect(not called("CreateGuildSignUpEvent"), "nothing is created without a click")

local rows = {}
for _, child in ipairs(WoWMock.frames) do
    if child.__parent == win.list and child.__kind == "Button" and child.button then rows[#rows + 1] = child end
end
expectEqual(#rows, 14, "14 rows built")

local function shown()
    local out = {}
    for _, row in ipairs(rows) do
        if row:IsShown() then out[#out + 1] = row end
    end
    return out
end
local function ids()
    local out = {}
    for _, row in ipairs(shown()) do out[#out + 1] = row.data.id end
    return joined(out)
end
local function rowOf(id)
    for _, row in ipairs(shown()) do
        if row.data.id == id then return row end
    end
    return nil
end
local function refresh()
    EHS:RefreshEventsUI()
    EHS:RefreshMain()
end

-- Version filter and order ---------------------------------------------------------------------

local expected = FOREVER and "eh-3,eh-4,rh-77,eh-6" or "eh-1,eh-4,eh-5,eh-6"
expectEqual(ids(), expected, "visible events in start order")
expect(not ids():find("eh-2", 1, true), "classic never shows")

local first = FOREVER and "eh-3" or "eh-1"
local firstRow = rowOf(first)
local ev = firstRow.data.ev
local clock = Events.RealmClock(ev.startTime)
local WD = { "So", "Mo", "Di", "Mi", "Do", "Fr", "Sa" }
expectEqual(firstRow.date:GetText(), ("%s %d.%d."):format(WD[clock.wday], clock.day, clock.month), "date cell")
expectEqual(firstRow.time:GetText(), ("%02d:%02d"):format(clock.hour, clock.minute), "time cell")
expectEqual(firstRow.name:GetText(), ev.title, "name cell")
expectEqual(firstRow.signups:GetText(), FOREVER and "18" or "9", "signups cell")
expectEqual(rowOf("eh-4").signups:GetText(), "-", "no signups")
expectEqual(firstRow.state:GetText(), "fehlt", "missing word")
expectEqual(firstRow.button:GetText(), "Im Kalender anlegen", "create button")
expect(firstRow.button.active, "button active with rights")
expectEqual(firstRow.icon.__texture,
    FOREVER and "Interface\\LFGFrame\\LFGIcon-GruulsLair" or "Interface\\LFGFrame\\LFGIcon-Karazhan", "raid icon")
expectEqual(rowOf("eh-4").icon.__texture, "Interface\\Icons\\INV_Misc_Note_01", "default icon")
if not FOREVER then
    local gone = rowOf("eh-5")
    expectEqual(gone.data.state, "gone", "cancelled and not in the calendar")
    expectEqual(gone.state:GetText(), "abgesagt", "gone word")
    expect(not gone.button:IsShown(), "gone has no button")
end
expect(#rowOf("eh-6").data.title <= 31, "calendar title cut to 31 bytes")
expectEqual(rowOf("eh-6").data.title, Events.CalendarTitle({ title = "Serpentshrine Cavern und Tempest Keep" }), "cut title")

-- header, summary, rail
expect(win.header:GetText():match("^Stand: %a%a %d+%.%d+%.%d%d%d%d, %d%d:%d%d$"), "header: " .. win.header:GetText())
local missing = FOREVER and 4 or 3
expectEqual(win.summary:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), ("4 kommende Events: %d fehlen"):format(missing), "summary")
local main = EventHelperSyncMainFrame
expectEqual(main.navs.events.sub:GetText(), "4 kommende", "rail sub")
expectEqual(main.navs.events.badge.label:GetText(), tostring(missing), "rail badge")
expectEqual(win.rights:GetText(), "", "no rights hint")

-- row tooltip
WoWMock.Run(firstRow, "OnEnter")
local tip = WoWMock.TooltipText(GameTooltip)
expect(tip:find("Leitung | Arthas", 1, true), "tooltip leader: " .. tip)
expect(tip:find("Server | Thunderstrike", 1, true), "tooltip server")
expect(tip:find("Legt ein Gilden-Event mit Anmeldung an.", 1, true), "tooltip create hint")
if not FOREVER then
    local endClock = Events.RealmClock(ev.endTime)
    expect(tip:find(("EventHelper | %02d:%02d - %02d:%02d"):format(clock.hour, clock.minute, endClock.hour,
        endClock.minute), 1, true), "tooltip time span: " .. tip)
end
WoWMock.Run(rowOf("eh-4"), "OnEnter")
expect(not WoWMock.TooltipText(GameTooltip):find("Server", 1, true), "empty server not shown")

-- Realm time ----------------------------------------------------------------------------------

WoWMock.realmOffset = 3600
refresh()
local shifted = Events.RealmClock(ev.startTime, 3600)
expectEqual(Events.RealmOffset(), 3600, "realm offset read")
expectEqual(rowOf(first).time:GetText(), ("%02d:%02d"):format(shifted.hour, shifted.minute), "realm time shown")
expect(shifted.hour ~= clock.hour, "realm time differs from local")
WoWMock.realmOffset = 0
refresh()

-- Reading -------------------------------------------------------------------------------------

Events.state.loaded = false
refresh()
expectEqual(rowOf(first).state:GetText(), "wird gelesen", "reading word")
expect(not rowOf(first).button:IsShown(), "no button while reading")
expectEqual(win.summary:GetText(), "Kalender wird gelesen.", "reading summary")
Events.state.loaded = true
refresh()

-- Create (one click) --------------------------------------------------------------------------

WoWMock.calendar.calls = {}
WoWMock.Click(firstRow.button)
expectEqual(joined(WoWMock.CalendarCallNames()),
    "CreateGuildSignUpEvent,EventSetTitle,EventSetDescription,EventSetDate,EventSetTime,EventSetType,EventSetTextureID,AddEvent",
    "create calls")
expectEqual(lastCall("EventSetDescription").args[1],
    "Angelegt von EventHelper. Anmeldung im Discord oder auf der Website, Leitung: Arthas. [EH " .. first .. "]",
    "description with leader and marker")
expectEqual(joined(lastCall("EventSetDate").args), ("%d,%d,%d"):format(clock.month, clock.day, clock.year), "date m,d,y")
expectEqual(joined(lastCall("EventSetTime").args), ("%d,%d"):format(clock.hour, clock.minute), "time")
expectEqual(lastCall("EventSetType").args[1], Enum.CalendarEventType.Raid, "raid type")
expectEqual(lastCall("EventSetTextureID").args[1], FOREVER and 2 or 1, "texture index by raid name")
expectEqual(countCalls("CreateGuildSignUpEvent"), 1, "exactly one event created")
expectEqual(rowOf(first).data.state, "ok", "created event is in the calendar")
expectEqual(rowOf(first).state:GetText(), "im Kalender", "ok word")
expect(not rowOf(first).button:IsShown(), "ok has no button")
expect(EHS.db.calendarEvents[first] and EHS.db.calendarEvents[first].day == clock.day, "mapping remembered")
expectEqual(main.navs.events.badge.label:GetText(), tostring(missing - 1), "badge counts down")
-- a second click on an ok row does nothing
WoWMock.Click(rowOf(first).button)
expectEqual(countCalls("CreateGuildSignUpEvent"), 1, "no second create")

-- Changed -> update ---------------------------------------------------------------------------

local ev4 = rowOf("eh-4").data.ev
local c4 = Events.RealmClock(ev4.startTime)
WoWMock.AddCalendarEvent(c4.year, c4.month, c4.day, {
    title = "Gildentreffen", hour = (c4.hour + 1) % 24, minute = c4.minute,
    description = "Alt. " .. Events.Marker("eh-4"),
})
refresh()
local r4 = rowOf("eh-4")
expectEqual(r4.data.state, "changed", "time changed")
expectEqual(r4.state:GetText(), "Zeit geändert", "changed word")
expectEqual(r4.button:GetText(), "Aktualisieren", "update button")
WoWMock.Run(r4, "OnEnter")
tip = WoWMock.TooltipText(GameTooltip)
expect(tip:find(("Im Kalender | %d.%d. %02d:%02d"):format(c4.day, c4.month, (c4.hour + 1) % 24, c4.minute), 1, true),
    "tooltip old time: " .. tip)
WoWMock.calendar.calls = {}
WoWMock.Click(r4.button)
expect(called("OpenEvent") and called("UpdateEvent") and called("CloseEvent"), "update calls: "
    .. joined(WoWMock.CalendarCallNames()))
expect(not called("CreateGuildSignUpEvent"), "update creates nothing")
expectEqual(joined(lastCall("EventSetTime").args), ("%d,%d"):format(c4.hour, c4.minute), "new time written")
expectEqual(rowOf("eh-4").data.state, "ok", "updated")

-- Cancelled -> delete -------------------------------------------------------------------------

ev4.cancelled = true
refresh()
r4 = rowOf("eh-4")
expectEqual(r4.data.state, "cancelled", "cancelled in calendar")
expectEqual(r4.button:GetText(), "Im Kalender löschen", "delete button")
WoWMock.calendar.calls = {}
WoWMock.Click(r4.button)
expect(called("ContextMenuSelectEvent") and called("ContextMenuEventRemove"), "delete calls")
expectEqual(rowOf("eh-4").data.state, "gone", "deleted")
expect(EHS.db.calendarEvents["eh-4"] == nil, "mapping dropped")
ev4.cancelled = false

-- Foreign entry (no marker) -------------------------------------------------------------------

local r6 = rowOf("eh-6")
local c6 = r6.data.clock
local entry6 = WoWMock.AddCalendarEvent(c6.year, c6.month, c6.day, {
    title = r6.data.title, hour = (c6.hour + 2) % 24, minute = c6.minute, description = "Von Hand angelegt",
})
refresh()
expectEqual(rowOf("eh-6").data.state, "changed", "foreign entry first reads as changed")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-6").button)
expect(not called("UpdateEvent") and not called("ContextMenuEventRemove"), "foreign entry untouched")
expect(called("CloseEvent"), "foreign entry closed")
expectEqual(rowOf("eh-6").data.state, "foreign", "foreign state")
expectEqual(rowOf("eh-6").state:GetText(), "fremder Eintrag", "foreign word")
expect(not rowOf("eh-6").button:IsShown(), "foreign has no button")

-- Slow open: opening, then a second click ---------------------------------------------------

entry6.description = "Alt. " .. Events.Marker("eh-6")
Events.state.foreign["eh-6"] = nil
WoWMock.calendar.openAsync = true
WoWMock.calendar.openArrived = false
refresh()
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-6").button)
expectEqual(rowOf("eh-6").data.state, "opening", "waiting for the open event")
expectEqual(rowOf("eh-6").state:GetText(), "wird geöffnet", "opening word")
expect(not called("UpdateEvent"), "nothing written before the event is open")
WoWMock.ArriveOpenEvent()
expectEqual(rowOf("eh-6").button:GetText(), "Jetzt aktualisieren", "second click asked for")
expect(rowOf("eh-6").button:IsShown(), "second click button shown")
WoWMock.Click(rowOf("eh-6").button)
expect(called("UpdateEvent"), "second click updates")
expectEqual(rowOf("eh-6").data.state, "ok", "updated after second click")
WoWMock.calendar.openAsync = false
WoWMock.calendar.openArrived = false

-- Dropped (left the data, still in the calendar) ---------------------------------------------

local dropStart = WoWMock.now + 86400
local dc = Events.RealmClock(dropStart)
EHS.db.calendarEvents["eh-99"] = { title = "Alter Raid", start = dropStart, year = dc.year, month = dc.month,
    day = dc.day, hour = dc.hour, minute = dc.minute }
WoWMock.AddCalendarEvent(dc.year, dc.month, dc.day, {
    title = "Alter Raid", hour = dc.hour, minute = dc.minute, description = "x " .. Events.Marker("eh-99"),
})
-- outside the window: ignored, mapping kept
local farStart = WoWMock.now + 40 * 86400
local fc = Events.RealmClock(farStart)
EHS.db.calendarEvents["eh-98"] = { title = "Ferner Raid", start = farStart, year = fc.year, month = fc.month,
    day = fc.day, hour = fc.hour, minute = fc.minute }
refresh()
local r99 = rowOf("eh-99")
expect(r99, "dropped row shown: " .. ids())
expectEqual(shown()[1].data.id, "eh-99", "dropped row sorted by start")
expectEqual(r99.state:GetText(), "entfällt", "dropped word")
expectEqual(r99.button:GetText(), "Im Kalender löschen", "dropped delete button")
expect(not rowOf("eh-98"), "outside the window ignored")
expect(EHS.db.calendarEvents["eh-98"] ~= nil, "outside mapping kept")
expectEqual(main.navs.events.sub:GetText(), "4 kommende", "dropped rows not counted as upcoming")
WoWMock.Run(r99, "OnEnter")
tip = WoWMock.TooltipText(GameTooltip)
expect(tip:find("Steht nicht mehr im EventHelper (gelöscht).", 1, true), "dropped tooltip: " .. tip)
expect(not tip:find("EventHelper |", 1, true), "no EventHelper time for dropped")
WoWMock.Click(r99.button)
expect(not rowOf("eh-99"), "dropped row deleted")
expect(EHS.db.calendarEvents["eh-99"] == nil, "dropped mapping removed")
EHS.db.calendarEvents["eh-98"] = nil

-- No rights -----------------------------------------------------------------------------------

WoWMock.calendar.canEditGuild = false
refresh()
expectEqual(win.rights:GetText(), "keine Kalenderrechte", "rights hint")
local locked = rowOf(FOREVER and "rh-77" or "eh-6")
if FOREVER then
    expectEqual(locked.data.state, "missing", "rh-77 missing")
end
local anyButton
for _, row in ipairs(shown()) do
    if row.button:IsShown() then
        anyButton = row
        expect(not row.button.active, "button locked without rights")
    end
end
expect(anyButton, "a locked button is shown")
expectEqual(main.navs.events.badge:IsShown(), false, "no badge without rights")
WoWMock.calendar.calls = {}
WoWMock.Click(anyButton.button)
expect(#WoWMock.calendar.calls == 0, "locked button writes nothing")
WoWMock.Run(anyButton.button, "OnEnter")
expect(WoWMock.TooltipText(GameTooltip):find("Keine Kalenderrechte", 1, true), "locked button tooltip")
WoWMock.Run(anyButton, "OnEnter")
expect(WoWMock.TooltipText(GameTooltip):find("keine Kalenderrechte", 1, true), "row tooltip names the reason")
WoWMock.calendar.canEditGuild = true

WoWMock.guild = nil
refresh()
expectEqual(win.rights:GetText(), "keine Gilde", "no guild hint")
WoWMock.guild = "Pulse"
refresh()

-- Stale data ----------------------------------------------------------------------------------

local savedNow = WoWMock.now
WoWMock.now = savedNow + 4 * 86400
refresh()
expect(win.header:GetText():find("älter als 3 Tage", 1, true), "stale header: " .. win.header:GetText())
WoWMock.now = savedNow
refresh()
expect(not win.header:GetText():find("älter", 1, true), "fresh header")

-- Empty states --------------------------------------------------------------------------------

local saved = EventHelperSync_Events
EventHelperSync_Events = nil
refresh()
expectEqual(win.empty:GetText(), "Noch keine Event-Daten.", "no data")
expectEqual(win.emptyHint:GetText(), "Sync-Tool starten, danach /reload.", "no data hint")
expectEqual(#shown(), 0, "no rows without data")
expectEqual(main.navs.events.sub:GetText(), "0 kommende", "rail without data")

EventHelperSync_Events = { format = "eventhelper-events", version = 2, events = {} }
refresh()
expectEqual(win.empty:GetText(), "Noch keine Event-Daten.", "newer version not read")

-- an empty list turns the created calendar events into "entfällt" ...
EventHelperSync_Events = { format = "eventhelper-events", version = 1, generatedAt = WoWMock.now, events = {} }
refresh()
local dropped = shown()
expect(#dropped > 0, "created events drop out with an empty list")
for _, row in ipairs(dropped) do expectEqual(row.data.state, "dropped", "dropped " .. row.data.id) end
-- ... and without any mapping the page is empty
local savedMap = EHS.db.calendarEvents
EHS.db.calendarEvents = {}
refresh()
expectEqual(win.empty:GetText(), "Keine kommenden Events.", "no upcoming events")
expectEqual(win.emptyHint:GetText(), "Neue Raids kommen mit dem nächsten Sync.", "no upcoming hint")
EHS.db.calendarEvents = savedMap
EventHelperSync_Events = saved
refresh()
expectEqual(win.empty:GetText(), "", "empty text cleared")

-- No calendar API -----------------------------------------------------------------------------

local savedCalendar = C_Calendar
C_Calendar = nil
local ok, err = pcall(refresh)
expect(ok, "no error without C_Calendar: " .. tostring(err))
expectEqual(win.rights:GetText(), "Kalender nicht verfügbar", "api hint")
for _, row in ipairs(shown()) do
    expect(not row.button:IsShown(), "no buttons without the calendar")
end
expectEqual(main.navs.events.badge:IsShown(), false, "no badge without the calendar")
ok, err = pcall(Events.Open)
expect(ok, "Open without C_Calendar: " .. tostring(err))
C_Calendar = savedCalendar
refresh()
