-- The Events page on both clients: the version filter (classic never, the
-- other client's events never, empty/unknown always), order, realm time, the
-- states (missing, ok, changed, cancelled, gone, dropped, foreign, opening),
-- one click per write and never one without a click, the marker, the rights,
-- a missing calendar API, the empty states, the tooltips and the rail; one
-- open at a time with a time limit, two raids of the same name on one day,
-- and no text cut off on the page.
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
expectEqual(#rows, 13, "13 rows built")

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
expect(EHS.db.calendarEvents["eh-4"] == nil, "a match by title alone is not saved as the mapping")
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
-- the refused entry no longer matches by title: the raid is missing and can be created
expectEqual(rowOf("eh-6").data.state, "missing", "refused hand entry: the raid falls back to missing")
expectEqual(rowOf("eh-6").state:GetText(), "fehlt", "missing word after the refusal")
expectEqual(rowOf("eh-6").button:GetText(), "Im Kalender anlegen", "create button after the refusal")
WoWMock.Run(rowOf("eh-6"), "OnEnter")
expect(WoWMock.TooltipText(GameTooltip):find("trägt keine EventHelper-Kennung", 1, true), "tooltip names the hand entry")
-- it stays refused after the wait (for this session)
local beforeWait = WoWMock.now
WoWMock.now = beforeWait + Events.OPEN_SECONDS + 1
refresh()
expectEqual(rowOf("eh-6").data.state, "missing", "still missing after the wait")
WoWMock.now = beforeWait

-- Slow open: opening, then a second click ---------------------------------------------------

entry6.description = "Alt. " .. Events.Marker("eh-6")
Events.state.foreign["eh-6"] = nil
Events.state.rejected = {}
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

-- One open at a time, a late answer, an error, the time limit -------------------------------

local function entryOf(title)
    for _, item in ipairs(WoWMock.CalendarEntries()) do
        if item.entry.title == title then return item end
    end
    return nil
end
local evFirst, ev6 = rowOf(first).data.ev, rowOf("eh-6").data.ev
local startFirst, start6 = evFirst.startTime, ev6.startTime
evFirst.startTime = startFirst + 1800
ev6.startTime = start6 + 1800
refresh()
expectEqual(rowOf(first).data.state, "changed", "first raid moved")
expectEqual(rowOf("eh-6").data.state, "changed", "eh-6 moved")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf(first).button)
expectEqual(rowOf(first).data.state, "opening", "first row waits")
WoWMock.Click(rowOf("eh-6").button)
expectEqual(countCalls("OpenEvent"), 2, "two opens sent")
expectEqual(rowOf("eh-6").data.state, "opening", "only the last request waits")
expectEqual(rowOf(first).data.state, "changed", "the earlier request is given up")
expectEqual(rowOf(first).button:GetText(), "Aktualisieren", "the earlier row offers its button again")
-- the late answer to the first request is not taken for eh-6
local lateFirst = entryOf(rowOf(first).data.title)
expect(lateFirst, "first raid in the calendar")
WoWMock.calendar.open = lateFirst.entry
WoWMock.calendar.openWhere = { year = lateFirst.year, month = lateFirst.month, day = lateFirst.day }
WoWMock.ArriveOpenEvent()
expectEqual(rowOf("eh-6").data.state, "opening", "a late answer for another row: still waiting")
expect(rowOf("eh-6").data.ready == nil and rowOf(first).data.ready == nil, "a late answer makes no row ready")
expect(not called("UpdateEvent") and not called("CloseEvent"), "a late answer writes and closes nothing")
-- an error from the calendar starts every waiting step over
WoWMock.calendar.openArrived = false
WoWMock.Fire("CALENDAR_UPDATE_ERROR", "Fehler")
expectEqual(rowOf("eh-6").data.state, "changed", "error: waiting given up")
expect(rowOf("eh-6").button:IsShown(), "error: button back")
-- no answer at all: given up after the wait
WoWMock.Click(rowOf("eh-6").button)
expectEqual(rowOf("eh-6").data.state, "opening", "waiting again")
local beforeOpen = WoWMock.now
WoWMock.now = beforeOpen + Events.OPEN_SECONDS + 1
refresh()
expectEqual(rowOf("eh-6").data.state, "changed", "no answer: waiting given up")
expectEqual(rowOf("eh-6").button:GetText(), "Aktualisieren", "no answer: button back")
-- an answer after the wait changes nothing
WoWMock.ArriveOpenEvent()
expect(rowOf("eh-6").data.ready == nil, "an answer after the wait is dropped")
expect(not called("UpdateEvent"), "nothing written after the wait")
WoWMock.now = beforeOpen
refresh()

-- delete: the day list changed between open and click -> nothing deleted
ev6.cancelled = true
refresh()
expectEqual(rowOf("eh-6").data.state, "cancelled", "eh-6 cancelled")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-6").button)
WoWMock.ArriveOpenEvent()
expectEqual(rowOf("eh-6").button:GetText(), "Jetzt löschen", "delete asks for a second click")
local place6 = entryOf(rowOf("eh-6").data.title)
local dayList = WoWMock.calendar.events[("%d-%d-%d"):format(place6.year, place6.month, place6.day)]
table.insert(dayList, 1, { title = "Andere Gruppe", hour = 1, minute = 0, calendarType = "GUILD_EVENT" })
WoWMock.Click(rowOf("eh-6").button)
expect(not called("ContextMenuEventRemove"), "a shifted day list deletes nothing")
expect(EHS.db.calendarEvents["eh-6"] ~= nil, "mapping kept when nothing was deleted")
expectEqual(dayList[1].title, "Andere Gruppe", "the other entry is untouched")
table.remove(dayList, 1)
ev6.cancelled = false
evFirst.startTime, ev6.startTime = startFirst, start6
WoWMock.calendar.openAsync = false
WoWMock.calendar.openArrived = false
refresh()
expectEqual(rowOf(first).data.state, "ok", "first raid back in place")
expectEqual(rowOf("eh-6").data.state, "ok", "eh-6 back in place")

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

-- Forever answers CanEditGuildEvent() = false even for the guild leader: no lock from it
WoWMock.calendar.canEditGuild = false
refresh()
expectEqual(win.rights:IsShown() and win.rights:GetText() or "", "", "CanEditGuildEvent false locks nothing")
expect(select(1, Events.Rights()), "rights with CanAddEvent true despite CanEditGuildEvent false")
WoWMock.calendar.canEditGuild = true

WoWMock.calendar.canAdd = false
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
WoWMock.calendar.canAdd = true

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

-- Two raids with the same name on one day ------------------------------------------------------
-- 21:00 is created and mapped, 19:00 is new: the 19:00 row must not take over
-- the 21:00 entry by its title, and creating it makes a second entry, not a
-- duplicate of the first.

local base = WoWMock.now + 9 * 86400
local bc = Events.RealmClock(base)
local midnight = base - bc.hour * 3600 - bc.minute * 60
local s19, s21 = midnight + 19 * 3600, midnight + 21 * 3600
local evList = EventHelperSync_Events.events
local function sameNameRaid(id, start)
    return { id = id, title = "Black Temple", startTime = start, endTime = nil, leader = "", signups = nil,
        cancelled = false, category = "Raid", server = "", url = "", gameVersion = "" }
end
evList[#evList + 1] = sameNameRaid("eh-20", s19)
evList[#evList + 1] = sameNameRaid("eh-21", s21)
refresh()
expectEqual(rowOf("eh-20").data.state, "missing", "19:00 missing")
expectEqual(rowOf("eh-21").data.state, "missing", "21:00 missing")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-21").button)
refresh()
expectEqual(rowOf("eh-21").data.state, "ok", "21:00 created")
expectEqual(rowOf("eh-20").data.state, "missing", "19:00 does not take the 21:00 entry")
expect(EHS.db.calendarEvents["eh-20"] == nil, "19:00 not mapped to the 21:00 entry")
expectEqual(countCalls("CreateGuildSignUpEvent"), 1, "one event created")
WoWMock.Click(rowOf("eh-20").button)
refresh()
expectEqual(rowOf("eh-20").data.state, "ok", "19:00 created")
expectEqual(rowOf("eh-21").data.state, "ok", "21:00 still ok")
expectEqual(countCalls("CreateGuildSignUpEvent"), 2, "two events, no duplicate")
refresh()
expectEqual(rowOf("eh-20").data.state .. "," .. rowOf("eh-21").data.state, "ok,ok", "stable after a refresh")
local blackTemple = 0
for _, item in ipairs(WoWMock.CalendarEntries()) do
    if item.entry.title == "Black Temple" then blackTemple = blackTemple + 1 end
end
expectEqual(blackTemple, 2, "two calendar entries named Black Temple")

-- A hand entry of the same name blocks nothing --------------------------------------------------
-- "Karazhan" 20:00 entered by hand (no marker), the raid "Karazhan" 19:00 on
-- the same day: the title match reads as "Zeit geändert", the click finds no
-- marker, and from then on the raid is missing and can be created; the hand
-- entry stays untouched.

local kbase = WoWMock.now + 10 * 86400
local kc = Events.RealmClock(kbase)
local k19 = kbase - kc.hour * 3600 - kc.minute * 60 + 19 * 3600
local kday = Events.RealmClock(k19)
local hand = WoWMock.AddCalendarEvent(kday.year, kday.month, kday.day, {
    title = "Karazhan", hour = 20, minute = 0, description = "Bitte pünktlich",
})
evList[#evList + 1] = { id = "eh-30", title = "Karazhan", startTime = k19, endTime = nil, leader = "", signups = nil,
    cancelled = false, category = "Raid", server = "", url = "", gameVersion = "" }
refresh()
expectEqual(rowOf("eh-30").data.state, "changed", "hand entry first matches by title")
expectEqual(rowOf("eh-30").state:GetText(), "Zeit geändert", "reads as a time change")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-30").button)
expect(not called("UpdateEvent") and not called("ContextMenuEventRemove"), "hand entry not written")
refresh()
expectEqual(rowOf("eh-30").data.state, "missing", "refused hand entry: missing, not changed again")
expectEqual(rowOf("eh-30").button:GetText(), "Im Kalender anlegen", "create offered")
WoWMock.now = WoWMock.now + Events.OPEN_SECONDS + 1
refresh()
expectEqual(rowOf("eh-30").data.state, "missing", "no way back to Aktualisieren after the wait")
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf("eh-30").button)
expectEqual(countCalls("CreateGuildSignUpEvent"), 1, "the raid is created")
refresh()
expectEqual(rowOf("eh-30").data.state, "ok", "created 19:00 is in the calendar")
expectEqual(EHS.db.calendarEvents["eh-30"].hour, 19, "mapped to the new 19:00 entry")
local karazhan = 0
for _, item in ipairs(WoWMock.CalendarEntries()) do
    if item.entry.title == "Karazhan" and item.year == kday.year and item.month == kday.month
        and item.day == kday.day then
        karazhan = karazhan + 1
    end
end
expectEqual(karazhan, 2, "hand entry and the new event side by side")
expectEqual(hand.hour .. ":" .. hand.minute .. " " .. hand.description, "20:0 Bitte pünktlich", "hand entry untouched")
WoWMock.now = WoWMock.now - Events.OPEN_SECONDS - 1
evList[#evList] = nil
refresh()

-- No text is cut off ---------------------------------------------------------------------------
-- Name and state wrap; every single-line text on the page fits its width
-- (mock measure: 6 px per byte, colour codes removed).

local ev4Title = ev4.title
ev4.title = "Gildentreffen mit Verlosung und anschließendem Umtrunk in Shattrath"
ev6.startTime = ev6.startTime + 3600
Events.state.foreign["eh-6"] = WoWMock.now
refresh()
local longRow = rowOf("eh-4")
expectEqual(longRow.name.__wordWrap, true, "name wraps")
expectEqual(longRow.state.__wordWrap, true, "state wraps")
expectEqual(longRow.name:GetText(), ev4.title, "full name, not shortened")
expect(not longRow.name:GetText():find("...", 1, true), "no ellipsis in the name")
expectEqual(rowOf("eh-6").state:GetText(), "fremder Eintrag", "foreign word shown in full")

local function under(widget, root)
    local p = widget.__parent
    while p do
        if p == root then return true end
        p = p.__parent
    end
    return false
end
local checked = 0
for _, w in ipairs(WoWMock.frames) do
    if w.__kind == "FontString" and under(w, win) and w.__wordWrap == false then
        local width = w.__width or 0
        if width <= 0 and w.__parent and w.__parent.__kind == "Button" then width = w.__parent.__width or 0 end
        local text = (w.__text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        if width > 0 and text ~= "" then
            checked = checked + 1
            expect(#text * 6 <= width, ("single-line text fits: %q in %d px"):format(text, width))
            expect(not text:find("...", 1, true), "no ellipsis: " .. text)
        end
    end
end
expect(checked > 10, "single-line texts checked: " .. checked)

-- A long name wraps over several lines: its row grows, the text stays inside
-- it and the next row starts below (no overlap), all within the list area.
ev4.title = "Gildentreffen mit Verlosung, Gruppenfoto am Brunnen und anschließendem Umtrunk in der Taverne von Shattrath"
expect(#ev4.title >= 100, "long title: " .. #ev4.title .. " bytes")
refresh()
longRow = rowOf("eh-4")
local layout = EHS.EventsLayout
expectEqual(longRow.name:GetText(), ev4.title, "long name in full")
expect(longRow.name:GetStringHeight() > 2 * WoWMock.LINE_HEIGHT, "long name wraps over 3+ lines")
expect(longRow:GetHeight() > layout.rowHeight, "the row of the long name grows: " .. tostring(longRow:GetHeight()))
local function topOf(row)
    local _, _, _, _, y = row:GetPoint()
    return -(y or 0)
end
local list = shown()
table.sort(list, function(a, b) return topOf(a) < topOf(b) end)
local bottom = 0
for i, row in ipairs(list) do
    local h = row:GetHeight()
    local need = math.max(row.name:GetStringHeight(), row.state:GetStringHeight()) + layout.rowPad
    expect(h >= need, ("row %s fits its text: %d >= %d"):format(row.data.id, h, need))
    expect(h >= layout.rowHeight, "row " .. row.data.id .. " keeps the least height")
    expect(topOf(row) >= bottom, ("row %d starts below the one before: %d >= %d"):format(i, topOf(row), bottom))
    bottom = topOf(row) + h
end
expect(bottom <= layout.listHeight, ("rows within the list: %d <= %d"):format(bottom, layout.listHeight))
expect(#list >= 2, "more than one row checked")
ev4.title = ev4Title
ev6.startTime = ev6.startTime - 3600
Events.state.foreign["eh-6"] = nil
refresh()
