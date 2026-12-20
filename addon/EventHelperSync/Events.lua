--[[
EventHelper events in the guild calendar - the logic (page "Events",
EventsUI.lua).

EventHelper Sync writes EventsData.lua (EventHelperSync_Events, format
"eventhelper-events" version 1 or 2, see README): the raids from now -6 h to
+28 days, cancelled ones included. Version 2 adds, only to the raids the key's
owner leads, ev.invites = { group, chars = { { name, class } } }: the setup
chars in setup order. This file compares them with the in-game
calendar and, one click per event, creates, updates or deletes a guild sign-up
event. Nothing happens by itself: the list may hold raids of categories only
some ranks see, the guild calendar is open to everyone.

- Version filter: an event for "tbc", "classic" or "forever" is only listed on
  that client (EHS:ClientProject()); an empty or unknown gameVersion shows
  everywhere. "classic" matches neither client this addon runs on.
- Realm time: the calendar runs on the realm clock. The offset is
  C_DateAndTime.GetCurrentCalendarTime() against GetServerTime(), rounded to a
  quarter hour; a start time (unix) becomes realm date and time with it.
- Reading: C_Calendar.GetNumDayEvents / GetDayEvent of the months around the
  current one (offsets -1..1), only after CALENDAR_UPDATE_EVENT_LIST came in
  this session (before that nothing may be created - a duplicate would be the
  result). The local mapping EventHelperSyncDB.calendarEvents[id] remembers
  where an event went. Matching runs in rounds, each calendar entry goes to
  one raid only: (A) mapped raids at their mapped day, title and time; (B) the
  rest at their own day, title and time - such an exact hit is saved in the
  mapping; (C) mapped raids still without a hit by title on their mapped day;
  (D) the rest by title on their own day. Hits of C and D are never saved:
  they only offer the button, the marker check decides.
- Each calendar event this addon writes ends its description with the marker
  "[EH <id>]". Updating and deleting only touch an event whose marker matches,
  read after C_Calendar.OpenEvent. The data comes with CALENDAR_OPEN_EVENT,
  then the button asks for a second click. Only one event is opened at a
  time; an answer is taken only if title and time are those of the row asked
  for, and a request without an answer for OPEN_SECONDS is given up.
- A mapped calendar event whose id left the data while its date is inside the
  data window (generatedAt -6 h to +28 days) is "entfaellt": the raid was
  deleted on the server, the button removes it from the calendar.
- Setup invites (C_Calendar.EventInvite, calendar invites - no group
  invites): creating an event with ev.invites invites the setup chars before
  AddEvent; on an event already in the calendar the button "Setup einladen"
  opens it (marker check as above) and invites only the chars not yet on its
  invite list, one after another (INVITE_STEP apart, waiting while
  C_Calendar.IsActionPending()), at most INVITE_MAX invites per event. The
  result goes to the chat: "N eingeladen, M schon eingeladen, K
  fehlgeschlagen". Refused in combat and in the chat lockdown (the invite
  names are secret there on Forever).

Every client call runs under pcall; a client without the calendar API shows
the list without buttons.
]]

local EHS = EventHelperSync

local Events = {}
EHS.Events = Events

local KNOWN_GAMES = { tbc = true, classic = true, forever = true }
local WINDOW_BEFORE = 6 * 3600
local WINDOW_AFTER = 28 * 86400
-- How long "wird angelegt" waits for the calendar to list the new event.
local PENDING_SECONDS = 120
-- How long an OpenEvent waits for CALENDAR_OPEN_EVENT, and how long "fremder
-- Eintrag" stays.
local OPEN_SECONDS = 10
-- The calendar title field: max length unverified on Forever, 31 bytes is
-- what fits for sure (cut at a character boundary, never with "...").
local TITLE_MAX = 31
-- How old the data may be before the page warns.
local STALE_SECONDS = 3 * 86400
-- Calendar entries that are not events of players.
local SKIP_TYPES = { HOLIDAY = true, SYSTEM = true, RAID_LOCKOUT = true, RAID_RESET = true }
-- Invites per calendar event (the creator included; the client limit is
-- unverified, 100 is the known one of guild events).
local INVITE_MAX = 100
-- Seconds between two invites into an existing event (the calendar throttles).
local INVITE_STEP = 0.5
-- How often a step waits for IsActionPending before it sends anyway.
local INVITE_WAITS = 20
-- How long the job waits for the invite list names (AreNamesReady).
local INVITE_NAMES_SECONDS = 3

Events.TITLE_MAX = TITLE_MAX
Events.STALE_SECONDS = STALE_SECONDS
Events.OPEN_SECONDS = OPEN_SECONDS
Events.INVITE_MAX = INVITE_MAX
Events.INVITE_STEP = INVITE_STEP

-- Session state (not saved).
local state = {
    loaded = false,   -- CALENDAR_UPDATE_EVENT_LIST seen this session
    pending = {},     -- [id] = time() of AddEvent, until the calendar lists it
    open = nil,       -- { id, action = "update"|"delete", at = time(), row }: the one OpenEvent waiting
    ready = nil,      -- { id, action }: open and verified, the second click acts
    foreign = {},     -- [id] = time(): the calendar event has no matching marker
    -- [day, time and title of a calendar event] = { all = true } (no
    -- EventHelper marker at all: a hand entry) or { [id] = true } (the marker
    -- of another raid). Opened and refused once, it never matches those raids
    -- again this session, so their rows fall back to "fehlt".
    rejected = {},
    monthAsked = false,
    -- the running "Setup einladen": { id, row, queue, index, sent, already,
    -- failed, waits, names } (one at a time)
    invite = nil,
}
Events.state = state

local function call(fn, ...)
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
end

local function api()
    return type(C_Calendar) == "table" and C_Calendar or nil
end

local function now()
    return time()
end

local function db()
    if not EHS.db then return nil end
    EHS.db.calendarEvents = EHS.db.calendarEvents or {}
    return EHS.db.calendarEvents
end

-- ---------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------

--- The data from EventsData.lua, or nil (none yet / not understood).
function Events.Data()
    local data = _G.EventHelperSync_Events
    if type(data) ~= "table" or data.format ~= "eventhelper-events" or type(data.events) ~= "table" then return nil end
    local version = tonumber(data.version)
    if version ~= 1 and version ~= 2 then return nil end
    return data
end

--- Whether the event belongs on this client.
function Events.Visible(ev, project)
    local game = type(ev.gameVersion) == "string" and ev.gameVersion:lower() or ""
    if KNOWN_GAMES[game] and game ~= project then return false end
    return true
end

--- The marker at the end of the description.
function Events.Marker(id)
    return "[EH " .. tostring(id) .. "]"
end

--- The calendar description of an event.
function Events.Description(ev)
    local text = "Angelegt von EventHelper. Anmeldung im Discord oder auf der Website"
    if type(ev.leader) == "string" and ev.leader ~= "" then text = text .. ", Leitung: " .. ev.leader end
    return text .. ". " .. Events.Marker(ev.id)
end

--- The calendar title: the event title, at most TITLE_MAX bytes, cut at a
-- character boundary.
function Events.CalendarTitle(ev)
    local title = type(ev.title) == "string" and ev.title or ""
    title = title:gsub("^%s+", ""):gsub("%s+$", "")
    if title == "" then title = "Raid" end
    if #title <= TITLE_MAX then return title end
    local cut = TITLE_MAX
    while cut > 0 do
        local nextByte = title:byte(cut + 1)
        if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then break end
        cut = cut - 1
    end
    return (title:sub(1, cut):gsub("%s+$", ""))
end

--- Whether a description carries the marker of this id.
function Events.HasMarker(description, id)
    if type(description) ~= "string" then return false end
    return description:find(Events.Marker(id), 1, true) ~= nil
end

-- ---------------------------------------------------------------------------
-- Realm time
-- ---------------------------------------------------------------------------

--- Seconds the realm clock is ahead of this PC's local clock (rounded to a
-- quarter hour), or 0 and false when the client does not say.
function Events.RealmOffset()
    local cal = type(C_DateAndTime) == "table" and C_DateAndTime.GetCurrentCalendarTime
    local okCal, realm = call(cal)
    local okServer, server = call(_G.GetServerTime)
    if not okCal or type(realm) ~= "table" or not okServer or type(server) ~= "number" then return 0, false end
    local okLocal, wall = pcall(time, {
        year = realm.year, month = realm.month, day = realm.monthDay or realm.day,
        hour = realm.hour or 0, min = realm.minute or 0, sec = 0,
    })
    if not okLocal or type(wall) ~= "number" then return 0, false end
    local diff = wall - server
    return math.floor(diff / 900 + 0.5) * 900, true
end

--- Realm date and time of a unix time: { year, month, day, hour, minute, wday }.
function Events.RealmClock(unix, offset)
    if offset == nil then offset = Events.RealmOffset() end
    local t = date("*t", math.floor(unix + offset))
    return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min, wday = t.wday }
end

--- The realm "now" as a clock.
function Events.RealmNow()
    return Events.RealmClock(now())
end

-- ---------------------------------------------------------------------------
-- Reading the calendar
-- ---------------------------------------------------------------------------

--- Whether the calendar can be read at all on this client.
function Events.CanRead()
    local C = api()
    return C ~= nil and type(C.GetNumDayEvents) == "function" and type(C.GetDayEvent) == "function"
        and type(C.GetMonthInfo) == "function"
end

--- The month offset of year/month relative to the calendar's current month,
-- or nil when it is not one the client keeps (-1..1).
local function monthOffset(year, month)
    local C = api()
    local ok, info = call(C and C.GetMonthInfo, 0)
    if not ok or type(info) ~= "table" or not info.year or not info.month then return nil end
    local offset = (year - info.year) * 12 + (month - info.month)
    if offset < -1 or offset > 1 then return nil end
    return offset
end

local function calendarShown()
    local frame = _G.CalendarFrame
    if not frame or not frame.IsShown then return false end
    local ok, shown = pcall(frame.IsShown, frame)
    return ok and shown and true or false
end

--- Puts the calendar on the realm month (only when the calendar window is
-- closed - the player may browse it - and only when it is not there yet).
local function alignMonth()
    local C = api()
    if not C or calendarShown() then return end
    local clock = Events.RealmNow()
    local ok, info = call(C.GetMonthInfo, 0)
    if not ok or type(info) ~= "table" then return end
    if info.month ~= clock.month or info.year ~= clock.year then
        call(C.SetAbsMonth, clock.month, clock.year)
    end
end

--- The player events of one realm day: { offset, day, index, title, hour,
-- minute, calendarType, icon }. nil when the day is not readable.
local function dayEvents(cache, year, month, day)
    local key = ("%d-%d-%d"):format(year, month, day)
    if cache[key] ~= nil then return cache[key] or nil end
    local C = api()
    local offset = monthOffset(year, month)
    if not C or offset == nil then
        cache[key] = false
        return nil
    end
    local ok, count = call(C.GetNumDayEvents, offset, day)
    if not ok or type(count) ~= "number" then
        cache[key] = false
        return nil
    end
    local list = {}
    for index = 1, count do
        local okEvent, info = call(C.GetDayEvent, offset, day, index)
        if okEvent and type(info) == "table" and not SKIP_TYPES[info.calendarType or ""]
            and (info.sequenceType == nil or info.sequenceType == "" or info.sequenceType == "START") then
            local start = type(info.startTime) == "table" and info.startTime or {}
            list[#list + 1] = {
                offset = offset, day = day, index = index, title = info.title or "",
                year = year, month = month,
                hour = start.hour or 0, minute = start.minute or 0,
                calendarType = info.calendarType, icon = info.iconTexture,
            }
        end
    end
    cache[key] = list
    return list
end

local function entryKey(entry)
    return ("%d-%d-%d#%d"):format(entry.year, entry.month, entry.day, entry.index)
end

--- The key of a refused calendar event: its day, time and title (the index
-- of a day shifts when another event comes or goes).
local function rejectKey(entry)
    return ("%d-%d-%d %d:%d %s"):format(entry.year, entry.month, entry.day, entry.hour or -1,
        entry.minute or -1, tostring(entry.title))
end

--- Whether the calendar event was opened for raid `id` (or for any raid,
-- when it has no marker at all) and refused.
local function rejected(entry, id)
    local r = state.rejected[rejectKey(entry)]
    return r ~= nil and (r.all or (id ~= nil and r[id])) and true or false
end

--- The calendar event of `title` on the day of `clock` at hour:minute; with
-- `loose` the first one of that title at any time. `used` keeps one calendar
-- event from matching two raids. A loose search skips one refused for raid
-- `id` (the exact searches keep it: day, time and title all agree). Returns
-- the entry (or nil), whether the day was unreadable and whether a refused
-- event was skipped.
local function findOn(cache, used, clock, title, hour, minute, loose, id)
    local list = dayEvents(cache, clock.year, clock.month, clock.day)
    if not list then return nil, true end
    local best, skipped
    for _, entry in ipairs(list) do
        local refused = loose and entry.title == title and rejected(entry, id)
        if refused then skipped = true end
        if entry.title == title and not used[entryKey(entry)] and not refused then
            if entry.hour == hour and entry.minute == minute then
                best = entry
                break
            end
            if loose and not best then best = entry end
        end
    end
    if best then used[entryKey(best)] = true end
    return best, false, skipped
end

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

Events.REASON_TEXT = {
    api = "Kalender nicht verfügbar",
    noguild = "keine Gilde",
    norights = "keine Kalenderrechte",
}

--- true, or false and "api" | "noguild" | "norights".
function Events.Rights()
    local C = api()
    if not C or type(C.CreateGuildSignUpEvent) ~= "function" or type(C.AddEvent) ~= "function" then
        return false, "api"
    end
    local okGuild, inGuild = call(_G.IsInGuild)
    if not okGuild then
        local okInfo, name = call(_G.GetGuildInfo, "player")
        inGuild = okInfo and name ~= nil
    end
    if not inGuild then return false, "noguild" end
    -- CanEditGuildEvent() is no rights check here: on WoW Forever it answers
    -- false even for the guild leader (live 20.12.2026: IsGuildLeader true,
    -- CanAddEvent true, CanEditGuildEvent false). A rank without the right
    -- learns it from the server instead (CALENDAR_UPDATE_ERROR is printed).
    local okAdd, canAdd = call(C.CanAddEvent)
    if okAdd and canAdd == false then return false, "norights" end
    return true
end

-- ---------------------------------------------------------------------------
-- States
-- ---------------------------------------------------------------------------

--[[ A row: { ev, id, title (calendar title), clock (realm), state, found,
     orphan, oldClock, oldTitle }. state:
  reading   calendar not loaded yet           (no button)
  unknown   month not readable                (no button)
  ok        in the calendar                   (Setup einladen with ev.invites)
  changed   time or title differ              Aktualisieren
  missing   not in the calendar               Im Kalender anlegen
  creating  created, waiting for the list     (no button)
  started   missing but already begun         (no button)
  cancelled cancelled and in the calendar     Im Kalender loeschen
  gone      cancelled, not in the calendar    (no button)
  dropped   left the data, still in calendar  Im Kalender loeschen
  opening   OpenEvent sent, waiting           (no button)
  foreign   the calendar event lacks the marker (no button)
  inviting  "Setup einladen" running          (no button)
]]

local ACTIONS = { changed = "update", missing = "create", cancelled = "delete", dropped = "delete" }
Events.ACTIONS = ACTIONS

local function endOf(ev)
    if ev.endTime and ev.endTime > ev.startTime then return ev.endTime end
    return ev.startTime + 3 * 3600
end

local function sameTime(found, clock)
    return found.year == clock.year and found.month == clock.month and found.day == clock.day
        and found.hour == clock.hour and found.minute == clock.minute
end

--- Gives up an OpenEvent without answer and lets "fremder Eintrag" end, both
-- after OPEN_SECONDS.
local function expire(t)
    if state.open and t - (state.open.at or 0) >= OPEN_SECONDS then state.open = nil end
    for id, at in pairs(state.foreign) do
        if type(at) ~= "number" or t - at >= OPEN_SECONDS then state.foreign[id] = nil end
    end
end

--- The rows of the page: the listed events of this client plus mapped
-- calendar events that left the data. Also returns the data and whether the
-- calendar is loaded.
function Events.Rows()
    local data = Events.Data()
    if not data then return {}, nil end
    local project = EHS.ClientProject and EHS:ClientProject() or nil
    local offset = Events.RealmOffset()
    local map = db() or {}
    local cache, used = {}, {}
    local loaded = state.loaded and Events.CanRead()
    local t = now()
    local rows = {}
    local ids = {}

    if loaded and not state.monthAsked then
        state.monthAsked = true
        alignMonth()
    end

    -- the raids of this client, and those still to look up in the calendar
    local lookup = {}
    for _, ev in ipairs(data.events) do
        if type(ev) == "table" and ev.id ~= nil and tonumber(ev.startTime) then
            ids[tostring(ev.id)] = true
            if Events.Visible(ev, project) and endOf(ev) > t then
                local id = tostring(ev.id)
                local row = {
                    ev = ev, id = id, title = Events.CalendarTitle(ev),
                    clock = Events.RealmClock(ev.startTime, offset),
                }
                if not loaded then
                    row.state = "reading"
                else
                    local m = map[id]
                    row.mapped = type(m) == "table" and m.year and m or nil
                    lookup[#lookup + 1] = row
                end
                rows[#rows + 1] = row
            end
        end
    end

    -- mapped calendar events of raids that left the data
    local orphans = {}
    local generated = tonumber(data.generatedAt) or t
    for id, m in pairs(map) do
        if not ids[id] and type(m) == "table" and m.year then
            local start = tonumber(m.start) or 0
            if start < t - 2 * 86400 then
                map[id] = nil
            elseif loaded and start >= generated - WINDOW_BEFORE and start <= generated + WINDOW_AFTER then
                orphans[#orphans + 1] = { id = id, mapped = m, start = start, title = m.title or "" }
            end
        end
    end
    -- a stable order, so the same raid wins on every refresh
    table.sort(orphans, function(a, b) return a.id < b.id end)

    local function look(item, clock, title, hour, minute, loose)
        local found, miss, skipped = findOn(cache, used, clock, title, hour, minute, loose, item.id)
        if miss then item.unreadable = true end
        if skipped then item.refused = true end
        if found then item.found = found end
        return found
    end
    -- A: mapped raids (and orphans) exactly where the mapping says
    for _, item in ipairs(lookup) do
        local m = item.mapped
        if m then look(item, m, m.title or item.title, m.hour or -1, m.minute or -1) end
    end
    for _, item in ipairs(orphans) do
        local m = item.mapped
        look(item, m, item.title, m.hour or -1, m.minute or -1)
    end
    -- B: the rest exactly at their own day, title and time; saved
    for _, row in ipairs(lookup) do
        if not row.found then
            local found = look(row, row.clock, row.title, row.clock.hour, row.clock.minute)
            if found then
                map[row.id] = {
                    title = found.title, start = row.ev.startTime, year = found.year, month = found.month,
                    day = found.day, hour = found.hour, minute = found.minute,
                }
            end
        end
    end
    -- C: mapped raids (and orphans) by title on their mapped day; not saved
    for _, item in ipairs(lookup) do
        local m = item.mapped
        if m and not item.found then look(item, m, m.title or item.title, m.hour or -1, m.minute or -1, true) end
    end
    for _, item in ipairs(orphans) do
        local m = item.mapped
        if not item.found then look(item, m, item.title, m.hour or -1, m.minute or -1, true) end
    end
    -- D: the rest by title on their own day; not saved, the marker decides
    for _, row in ipairs(lookup) do
        if not row.found then look(row, row.clock, row.title, row.clock.hour, row.clock.minute, true) end
    end

    for _, row in ipairs(lookup) do
        local found, ev, id = row.found, row.ev, row.id
        if found then state.pending[id] = nil end
        if ev.cancelled then
            row.state = found and "cancelled" or "gone"
        elseif found then
            if found.title == row.title and sameTime(found, row.clock) then
                row.state = "ok"
            else
                row.state = "changed"
                row.oldClock = { year = found.year, month = found.month, day = found.day,
                    hour = found.hour, minute = found.minute }
                row.oldTitle = found.title
                row.timeChanged = not sameTime(found, row.clock)
            end
        elseif row.unreadable then
            row.state = "unknown"
        elseif state.pending[id] and t - state.pending[id] < PENDING_SECONDS then
            row.state = "creating"
        elseif ev.startTime <= t then
            row.state = "started"
        else
            row.state = "missing"
        end
    end

    for _, item in ipairs(orphans) do
        local found, id = item.found, item.id
        if found then
            rows[#rows + 1] = {
                ev = { id = id, title = item.title, startTime = item.start, cancelled = true, leader = "" },
                id = id, title = item.title, orphan = true, found = found, state = "dropped",
                clock = { year = found.year, month = found.month, day = found.day, hour = found.hour,
                    minute = found.minute, wday = date("*t", math.floor(item.start + offset)).wday },
            }
        elseif not item.unreadable then
            map[id] = nil
        end
    end

    -- the open/verify steps override the read state
    expire(t)
    for _, row in ipairs(rows) do
        if state.invite and state.invite.id == row.id then
            row.state = "inviting"
        elseif state.foreign[row.id] and (row.state == "changed" or row.state == "cancelled"
            or row.state == "dropped" or row.state == "ok") then
            row.state = "foreign"
        elseif state.open and state.open.id == row.id and row.found then
            row.state = "opening"
        end
        row.ready = state.ready and state.ready.id == row.id and state.ready.action or nil
    end

    table.sort(rows, function(a, b)
        local sa, sb = a.ev.startTime or 0, b.ev.startTime or 0
        if sa ~= sb then return sa < sb end
        return a.id < b.id
    end)
    return rows, data, loaded
end

--- How many rows want a click (for the badge), 0 without rights.
function Events.ActionCount(rows)
    if not Events.Rights() then return 0 end
    local count = 0
    for _, row in ipairs(rows or Events.Rows()) do
        if ACTIONS[row.state] then count = count + 1 end
    end
    return count
end

--- Whether the data is older than three days.
function Events.Stale(data)
    local at = data and tonumber(data.generatedAt)
    return at ~= nil and now() - at > STALE_SECONDS
end

-- ---------------------------------------------------------------------------
-- Writing the calendar (one click each)
-- ---------------------------------------------------------------------------

local function refresh()
    if EHS.RefreshMain then pcall(EHS.RefreshMain, EHS) end
    if EHS.RefreshEventsUI then pcall(EHS.RefreshEventsUI, EHS) end
end

--- The texture index of the raid among the calendar's raid textures, by name
-- in the title (best effort; unverified on Forever).
local function textureIndex(C, eventType, title)
    local ok, textures = call(C.EventGetTextures, eventType)
    if not ok or type(textures) ~= "table" then return nil end
    local lower = (title or ""):lower()
    local best, bestLength
    for index, tex in ipairs(textures) do
        local name = type(tex) == "table" and tex.title or nil
        if type(name) == "string" and name ~= "" and lower:find(name:lower(), 1, true)
            and (not bestLength or #name > bestLength) then
            best, bestLength = index, #name
        end
    end
    return best, best and textures[best].iconTexture or nil
end

--- The icon of a raid from the calendar textures (nil if none matches).
function Events.IconFor(title)
    local C = api()
    if not C or type(C.EventGetTextures) ~= "function" then return nil end
    local raid = Enum and Enum.CalendarEventType and Enum.CalendarEventType.Raid or 0
    local _, icon = textureIndex(C, raid, title)
    return icon
end

local function setFields(C, row)
    local clock = row.clock
    local ok, err = call(C.EventSetTitle, row.title)
    if ok then ok, err = call(C.EventSetDescription, Events.Description(row.ev)) end
    if ok then ok, err = call(C.EventSetDate, clock.month, clock.day, clock.year) end
    if ok then ok, err = call(C.EventSetTime, clock.hour, clock.minute) end
    if not ok then return false, err end
    return true
end

local function remember(row)
    local map = db()
    if not map then return end
    map[row.id] = {
        title = row.title, start = row.ev.startTime, year = row.clock.year, month = row.clock.month,
        day = row.clock.day, hour = row.clock.hour, minute = row.clock.minute,
    }
end

-- ---------------------------------------------------------------------------
-- Setup invites: names
-- ---------------------------------------------------------------------------

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- The compare key of a character name: trimmed, without "-Realm", lower
-- case (ASCII; the bytes above stay as they are on both sides). nil for no
-- name.
function Events.NameKey(name)
    if type(name) ~= "string" then return nil end
    local s = trim((name:gsub("%-.*$", ""))):gsub("%s+", " "):lower()
    if s == "" then return nil end
    return s
end

local function firstWord(key)
    return key:match("^(%S+)")
end

--- Whether two names are the same character. On Forever a full name is
-- "Vorname Nachname" while some client calls give only the first name: a
-- name of one word matches the first word of the other.
function Events.SameName(a, b)
    local ka, kb = Events.NameKey(a), Events.NameKey(b)
    if not ka or not kb then return false end
    if ka == kb then return true end
    local oneA, oneB = not ka:find(" ", 1, true), not kb:find(" ", 1, true)
    if oneA ~= oneB then return firstWord(ka) == firstWord(kb) end
    return false
end

--- The setup chars of an event to invite ({ name, class }, setup order,
-- without doubles), an empty list without ev.invites.
function Events.InviteList(ev)
    local list, seen = {}, {}
    local invites = type(ev) == "table" and ev.invites or nil
    local chars = type(invites) == "table" and invites.chars or nil
    if type(chars) ~= "table" then return list end
    for _, char in ipairs(chars) do
        local name = type(char) == "table" and char.name or nil
        local key = Events.NameKey(name)
        if key and not seen[key] then
            seen[key] = true
            list[#list + 1] = { name = trim(name), class = type(char.class) == "string" and char.class or "" }
        end
    end
    return list
end

--- Whether the row offers "Setup einladen".
function Events.CanInvite(row)
    return row ~= nil and row.state == "ok" and row.found ~= nil and #Events.InviteList(row.ev) > 0
end

local function playerName()
    local ok, name = pcall(UnitName, "player")
    return ok and name or nil
end

local function isPlayer(name)
    local me = playerName()
    return me ~= nil and Events.SameName(name, me)
end

local function colored(code, fallback, text)
    return (type(code) == "string" and code or fallback) .. text .. "|r"
end

--- The chat line of an invite run.
function Events.InviteSummary(sent, already, failed)
    local failedText = failed .. " fehlgeschlagen"
    if failed > 0 then
        failedText = colored(RED_FONT_COLOR_CODE, "|cffff2020", failedText)
    else
        failedText = colored(GRAY_FONT_COLOR_CODE, "|cff808080", failedText)
    end
    local parts = {
        colored(GREEN_FONT_COLOR_CODE, "|cff20ff20", sent .. " eingeladen"),
        colored(GRAY_FONT_COLOR_CODE, "|cff808080", already .. " schon eingeladen"),
        failedText,
    }
    return table.concat(parts, ", ")
end

local function lockdown()
    if type(InCombatLockdown) == "function" and InCombatLockdown() then return "combat" end
    local chat = type(C_ChatInfo) == "table" and C_ChatInfo.InChatMessagingLockdown or nil
    if type(chat) == "function" then
        local ok, locked = pcall(chat)
        if ok and locked then return "lockdown" end
    end
    return nil
end

--- Invites the setup chars into the event being created (before AddEvent:
-- the invites go with it). Returns how many were sent and failed.
local function inviteOnCreate(C, row)
    local sent, failed = 0, 0
    if type(C.EventInvite) ~= "function" then return sent, failed end
    for _, char in ipairs(Events.InviteList(row.ev)) do
        if not isPlayer(char.name) then
            -- the creator holds one place
            if sent + 1 >= INVITE_MAX then
                failed = failed + 1
            else
                local ok = call(C.EventInvite, char.name)
                if ok then sent = sent + 1 else failed = failed + 1 end
            end
        end
    end
    return sent, failed
end

--- Creates the guild sign-up event of a row (synchronous, in the click).
function Events.Create(row)
    local C = api()
    local okRights, reason = Events.Rights()
    if not okRights then return false, reason end
    if not state.loaded then return false, "reading" end
    if row.state ~= "missing" then return false, "state" end
    -- a new event would take the place of the one being invited into
    if state.invite then return false, "inviting" end
    local ok, err = call(C.CreateGuildSignUpEvent)
    if not ok then return false, err end
    local fine, why = setFields(C, row)
    local sent, failed = 0, 0
    if fine then
        local raid = Enum and Enum.CalendarEventType and Enum.CalendarEventType.Raid or 0
        call(C.EventSetType, raid)
        local index = textureIndex(C, raid, row.ev.title)
        if index then call(C.EventSetTextureID, index) end
        sent, failed = inviteOnCreate(C, row)
        fine, why = call(C.AddEvent)
    end
    if not fine then
        call(C.CloseEvent)
        EHS:Debug("Kalender: Anlegen fehlgeschlagen:", tostring(why))
        return false, why
    end
    remember(row)
    state.pending[row.id] = now()
    if sent + failed > 0 then
        EHS:Print("Setup eingeladen (" .. row.title .. "): " .. Events.InviteSummary(sent, 0, failed))
    end
    refresh()
    return true
end

--- Whether the open calendar event is the one of this row: nil when it is
-- another one (title or time differ - the answer of an earlier request, or
-- the event open before), else whether the description carries the marker.
local function openMatches(C, row)
    local okOpen, isOpen = call(C.IsEventOpen)
    if okOpen and isOpen == false then return nil end
    local ok, info = call(C.GetEventInfo)
    if not ok or type(info) ~= "table" then return nil end
    local found = row.found
    if found then
        if info.title ~= found.title then return nil end
        local tm = type(info.time) == "table" and info.time or nil
        if tm then
            if tm.hour ~= nil and tm.hour ~= found.hour then return nil end
            if tm.minute ~= nil and tm.minute ~= found.minute then return nil end
            if tm.monthDay ~= nil and tm.monthDay ~= found.day then return nil end
            if tm.month ~= nil and tm.month ~= found.month then return nil end
        end
    end
    return Events.HasMarker(info.description, row.id), info
end

--- Whether the calendar still lists the row's event at the place it was read
-- from (the index of a day shifts when another event comes or goes).
local function stillThere(C, found)
    local ok, info = call(C.GetDayEvent, found.offset, found.day, found.index)
    if not ok or type(info) ~= "table" or info.title ~= found.title then return false end
    local start = type(info.startTime) == "table" and info.startTime or nil
    return start ~= nil and start.hour == found.hour and start.minute == found.minute
end

local function act(C, row, action)
    state.open, state.ready = nil, nil
    local ok, err
    if action == "update" then
        ok, err = setFields(C, row)
        if ok then ok, err = call(C.UpdateEvent) end
        if ok then remember(row) end
    else
        local found = row.found
        if not stillThere(C, found) then
            ok, err = false, "moved"
        else
            ok, err = call(C.ContextMenuSelectEvent, found.offset, found.day, found.index)
            if ok then ok, err = call(C.ContextMenuEventRemove) end
        end
        if ok then
            local map = db()
            if map then map[row.id] = nil end
        end
    end
    call(C.CloseEvent)
    if not ok then EHS:Debug("Kalender:", action, "fehlgeschlagen:", tostring(err)) end
    refresh()
    return ok and true or false, err
end

local function readyFor(id)
    return state.ready and state.ready.id == id and state.ready.action or nil
end

--- Updates or deletes the calendar event of a row: opens it and waits for
-- CALENDAR_OPEN_EVENT, which checks the marker; the button then asks for a
-- second click (acts at once when the answer comes within the click). Only
-- one OpenEvent at a time: a new one replaces the one still waiting.
function Events.Change(row)
    local C = api()
    local okRights, reason = Events.Rights()
    if not okRights then return false, reason end
    if state.invite then return false, "inviting" end
    local ready = readyFor(row.id)
    local action = ready or ACTIONS[row.state]
    if action ~= "update" and action ~= "delete" then return false, "state" end
    if not row.found then return false, "notfound" end

    if ready then
        local match = openMatches(C, row)
        if match then return act(C, row, action) end
    end

    state.foreign[row.id] = nil
    state.ready = nil
    state.open = { id = row.id, action = action, at = now(), row = row }
    local ok, err = call(C.OpenEvent, row.found.offset, row.found.day, row.found.index)
    if not ok then
        state.open = nil
        refresh()
        return false, err
    end
    -- the answer may come within the call
    ready = readyFor(row.id)
    if ready then return act(C, row, ready) end
    if state.foreign[row.id] then return false, "foreign" end
    -- show the button again once the wait is over
    if C_Timer and C_Timer.After then pcall(C_Timer.After, OPEN_SECONDS + 1, refresh) end
    refresh()
    return false, "opening"
end

-- ---------------------------------------------------------------------------
-- Setup invites into an existing event (one after another)
-- ---------------------------------------------------------------------------

local function after(seconds, fn)
    if C_Timer and C_Timer.After then
        local ok = pcall(C_Timer.After, seconds, fn)
        if ok then return end
    end
    fn()
end

local function finishInvites(note)
    local job = state.invite
    if not job then return end
    state.invite = nil
    local C = api()
    if C then call(C.CloseEvent) end
    local text = "Setup eingeladen (" .. tostring(job.row.title) .. "): "
        .. Events.InviteSummary(job.sent, job.already, job.failed)
    if note then text = text .. ". " .. note end
    EHS:Print(text)
    refresh()
end

--- The names on the open event's invite list (keys), or nil and why.
local function invitedKeys(C)
    local keys = {}
    local okCount, count = call(C.GetNumInvites)
    if not okCount then return nil, "api" end
    count = tonumber(count) or 0
    for i = 1, count do
        local ok, info = call(C.EventGetInvite, i)
        local name = ok and type(info) == "table" and info.name or nil
        if name ~= nil and type(issecretvalue) == "function" and issecretvalue(name) then return nil, "secret" end
        local key = Events.NameKey(name)
        if key then keys[#keys + 1] = key end
    end
    return keys, count
end

local function onList(keys, name)
    for _, key in ipairs(keys) do
        if Events.SameName(key, name) then return true end
    end
    return false
end

local inviteStep

--- Reads the invite list of the open event and fills the queue.
local function buildQueue()
    local job = state.invite
    local C = api()
    if not job or job.queue or not C then return end
    local keys, count = invitedKeys(C)
    if not keys then
        job.failed = job.failed + #job.list
        return finishInvites(count == "secret" and "Einladungsliste im Kampf nicht lesbar" or nil)
    end
    local room = INVITE_MAX - count
    job.queue = {}
    for _, char in ipairs(job.list) do
        if isPlayer(char.name) or onList(keys, char.name) then
            job.already = job.already + 1
        elseif #job.queue >= room then
            job.failed = job.failed + 1
            job.full = true
        else
            job.queue[#job.queue + 1] = char.name
        end
    end
    job.index = 1
    inviteStep()
end

--- One invite, then the next after INVITE_STEP.
inviteStep = function()
    local job = state.invite
    local C = api()
    if not job or not job.queue then return end
    if not C then return finishInvites() end
    if job.index > #job.queue then
        return finishInvites(job.full and ("Das Event hat " .. INVITE_MAX .. " Einladungen erreicht") or nil)
    end
    -- the event must still be the one opened (the player may open another
    -- one in the calendar meanwhile)
    if not openMatches(C, job.row) then
        job.failed = job.failed + (#job.queue - job.index + 1)
        return finishInvites("Abgebrochen: das Event ist nicht mehr geöffnet")
    end
    local okPending, pending = call(C.IsActionPending)
    if okPending and pending and job.waits < INVITE_WAITS then
        job.waits = job.waits + 1
        return after(INVITE_STEP, inviteStep)
    end
    job.waits = 0
    local name = job.queue[job.index]
    job.index = job.index + 1
    -- counted before the call: an error event (inviteError) may come within it
    job.sent = job.sent + 1
    local ok = call(C.EventInvite, name)
    if not ok then
        job.sent = job.sent - 1
        job.failed = job.failed + 1
    end
    after(INVITE_STEP, inviteStep)
end

--- Starts the job on the opened and verified event.
local function startInvites(C, row)
    state.open, state.ready = nil, nil
    state.invite = {
        id = row.id, row = row, list = Events.InviteList(row.ev),
        sent = 0, already = 0, failed = 0, waits = 0,
    }
    local okReady, namesReady = call(C.AreNamesReady)
    if okReady and namesReady == false then
        -- CALENDAR_UPDATE_INVITE_LIST brings the names; read anyway after a while
        after(INVITE_NAMES_SECONDS, buildQueue)
    else
        buildQueue()
    end
    refresh()
end

--- An error of the calendar while the job runs: the last invite failed.
local function inviteError(message)
    local job = state.invite
    if not job then return false end
    if job.sent > 0 then job.sent = job.sent - 1 end
    job.failed = job.failed + 1
    if message then EHS:Print("Kalender: " .. message) end
    return true
end

--- "Setup einladen": opens the row's calendar event, checks the marker and
-- invites the setup chars not on its invite list yet.
function Events.Invite(row)
    local C = api()
    local okRights, reason = Events.Rights()
    if not okRights then return false, reason end
    if state.invite then return false, "inviting" end
    if not Events.CanInvite(row) then return false, "state" end
    local locked = lockdown()
    if locked then
        EHS:Print("Setup einladen geht nicht im Kampf.")
        return false, locked
    end
    state.foreign[row.id] = nil
    state.ready = nil
    state.open = { id = row.id, action = "invite", at = now(), row = row }
    local ok, err = call(C.OpenEvent, row.found.offset, row.found.day, row.found.index)
    if not ok then
        state.open = nil
        refresh()
        return false, err
    end
    if state.foreign[row.id] then return false, "foreign" end
    -- the answer came within the call: the job runs (or is done already)
    if not (state.open and state.open.id == row.id) then return true end
    if C_Timer and C_Timer.After then pcall(C_Timer.After, OPEN_SECONDS + 1, refresh) end
    refresh()
    return false, "opening"
end

--- One click on the row button.
function Events.Click(row)
    if row.state == "missing" then return Events.Create(row) end
    if Events.CanInvite(row) then return Events.Invite(row) end
    return Events.Change(row)
end

-- ---------------------------------------------------------------------------
-- Client events
-- ---------------------------------------------------------------------------

local function onOpenEvent()
    local C = api()
    local open = state.open
    if not C or not open then return end
    local t = now()
    if t - (open.at or 0) >= OPEN_SECONDS then
        state.open = nil
        return refresh()
    end
    local match, info = openMatches(C, open.row)
    if match and open.action == "invite" then
        return startInvites(C, open.row)
    elseif match then
        state.ready = { id = open.id, action = open.action }
        state.open = nil
    elseif match == false then
        state.open = nil
        state.foreign[open.id] = t
        local found = open.row and open.row.found
        if found then
            local key = rejectKey(found)
            local r = state.rejected[key] or {}
            local described = type(info) == "table" and type(info.description) == "string"
                and info.description:find("[EH ", 1, true) ~= nil
            if described then r[open.id] = true else r.all = true end
            state.rejected[key] = r
        end
        call(C.CloseEvent)
        if C_Timer and C_Timer.After then pcall(C_Timer.After, OPEN_SECONDS + 1, refresh) end
    end
    -- nil: another event (an earlier request) - keep waiting for ours
    refresh()
end

--- Ask the client for the calendar (the answer is CALENDAR_UPDATE_EVENT_LIST).
function Events.Open()
    local C = api()
    if C then call(C.OpenCalendar) end
end

local frame = CreateFrame("Frame")
EHS:RegisterEvents(frame, "PLAYER_LOGIN", "CALENDAR_UPDATE_EVENT_LIST", "CALENDAR_OPEN_EVENT",
    "CALENDAR_UPDATE_ERROR", "CALENDAR_ACTION_PENDING", "CALENDAR_UPDATE_INVITE_LIST",
    "CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME", "CALENDAR_UPDATE_ERROR_WITH_COUNT")

--- The text of a calendar error: the payload is the name of a global string
-- (Blizzard_Calendar shows _G[message], formatted with the player or count).
local function errorText(message, arg)
    local text = type(message) == "string" and _G[message] or nil
    if type(text) ~= "string" then return tostring(message or "Fehler") end
    if arg ~= nil then
        local ok, formatted = pcall(string.format, text, arg)
        if ok then return formatted end
    end
    return text
end
Events.ErrorText = errorText
frame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        db()
        -- the badge needs the calendar; Questie does the same at login
        if C_Timer and C_Timer.After then
            C_Timer.After(10, Events.Open)
        else
            Events.Open()
        end
        return
    elseif event == "CALENDAR_UPDATE_EVENT_LIST" then
        state.loaded = true
    elseif event == "CALENDAR_OPEN_EVENT" then
        return onOpenEvent()
    elseif event == "CALENDAR_UPDATE_INVITE_LIST" then
        local job = state.invite
        if job and not job.queue then
            local C = api()
            local okReady, namesReady = call(C and C.AreNamesReady)
            if not okReady or namesReady ~= false then buildQueue() end
        end
    elseif event == "CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME" or event == "CALENDAR_UPDATE_ERROR_WITH_COUNT" then
        local message, arg = ...
        local text = errorText(message, arg)
        -- tied to one invite (a name) or a count: never resets the other steps
        if not inviteError(text) then EHS:Print("Kalender: " .. text) end
    elseif event == "CALENDAR_UPDATE_ERROR" then
        local message = ...
        if inviteError(errorText(message)) then return refresh() end
        EHS:Print("Kalender: " .. errorText(message))
        -- the message names no event (a plain text), so it cannot be tied to
        -- one row: every waiting step starts over
        state.open, state.ready, state.pending, state.foreign = nil, nil, {}, {}
    end
    refresh()
end)
