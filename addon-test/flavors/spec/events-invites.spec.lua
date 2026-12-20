-- "Setup einladen" on the Events page, both clients: the setup chars of an
-- event (ev.invites, sync format version 2) go into the calendar event with
-- C_Calendar.EventInvite - all at once when the event is created, later only
-- the missing ones, one after another. The player is never invited, doubles
-- never, an error counts as failed, combat refuses, a foreign event is left
-- alone, the chat line in game colours.
local EHS = EventHelperSync
local Events = EHS.Events
local FOREVER = WoWMock.flavor == "forever"
WoWMock.guild = "Pulse"

WoWMock.Fire("ADDON_LOADED", "EventHelperSync")
load(__EVENTS_FIXTURE)()

local first = FOREVER and "eh-3" or "eh-1"
local data
for _, ev in ipairs(EventHelperSync_Events.events) do
    if ev.id == first then data = ev end
end
expect(data, "fixture event " .. first)
EventHelperSync_Events.version = 2
data.invites = {
    group = "Raid 1",
    chars = {
        { name = "Gemli", class = "PRIEST" },
        { name = "Devi Res", class = "MAGE" },
        { name = "Arthas Light", class = "PALADIN" },
        { name = "devi  res", class = "MAGE" },
        { name = "", class = "MAGE" },
        { class = "MAGE" },
    },
}

WoWMock.Fire("PLAYER_LOGIN")
expect(Events.state.loaded, "calendar read")

local function joined(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = tostring(v) end
    return table.concat(out, ",")
end
local function invitesCalled()
    local out = {}
    for _, c in ipairs(WoWMock.calendar.calls) do
        if c.name == "EventInvite" then out[#out + 1] = c.args[1] end
    end
    return joined(out)
end
local function plain(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function lastPrint()
    return plain(WoWMock.prints[#WoWMock.prints] or "")
end

EHS:ShowMain("events")
local win = EventHelperSyncEventsFrame
local function rowOf(id)
    for _, child in ipairs(WoWMock.frames) do
        if child.__parent == win.list and child.__kind == "Button" and child.button and child:IsShown()
            and child.data and child.data.id == id then
            return child
        end
    end
    return nil
end
local function refresh()
    EHS:RefreshEventsUI()
    EHS:RefreshMain()
end

-- Names ---------------------------------------------------------------------------------------

expectEqual(Events.NameKey("  Devi   Res-Thunderstrike "), "devi res", "name key")
expectEqual(Events.NameKey(""), nil, "no key for an empty name")
expect(Events.SameName("Devi Res", "devi res"), "same name, any case")
expect(Events.SameName("Devi", "Devi Res"), "first name alone matches the full name")
expect(not Events.SameName("Devi Res", "Devi Other"), "two full names must match")
expect(not Events.SameName("Dev", "Devi Res"), "no prefix match")
local list = Events.InviteList(data)
expectEqual(#list, 3, "valid names without doubles")
expectEqual(list[2].name, "Devi Res", "setup order kept")
expectEqual(#Events.InviteList({ title = "x" }), 0, "no invites, empty list")
expectEqual(plain(Events.InviteSummary(2, 1, 0)), "2 eingeladen, 1 schon eingeladen, 0 fehlgeschlagen", "summary")
expect(Events.InviteSummary(0, 0, 1):find("|cffff2020", 1, true) or Events.InviteSummary(0, 0, 1):find(
    tostring(RED_FONT_COLOR_CODE), 1, true), "failed in red")

-- Create with invites -------------------------------------------------------------------------

local row = rowOf(first)
expectEqual(row.data.state, "missing", "missing first")
WoWMock.Run(row, "OnEnter")
local tip = WoWMock.TooltipText(GameTooltip)
expect(tip:find("Setup | 3 Chars (Raid 1)", 1, true), "tooltip setup: " .. tip)
expect(tip:find("Die Setup-Chars werden gleich mit eingeladen.", 1, true), "tooltip create with invites")

WoWMock.calendar.calls = {}
WoWMock.prints = {}
WoWMock.Click(row.button)
local names = joined(WoWMock.CalendarCallNames())
expect(names:find("EventInvite,EventInvite,AddEvent", 1, true), "invites before AddEvent: " .. names)
expectEqual(invitesCalled(), "Devi Res,Arthas Light", "the player is not invited, doubles once")
expectEqual(lastPrint(), "[EventHelper] Setup eingeladen (" .. row.data.title
    .. "): 2 eingeladen, 0 schon eingeladen, 0 fehlgeschlagen", "create summary")

local entry
for _, e in ipairs(WoWMock.CalendarEntries()) do
    if (e.entry.description or ""):find(Events.Marker(first), 1, true) then entry = e.entry end
end
expect(entry and #entry.invites == 2, "invites stored with the event")

-- The button on an ok row ---------------------------------------------------------------------

refresh()
row = rowOf(first)
expectEqual(row.data.state, "ok", "created")
expect(row.button:IsShown(), "ok with invites has a button")
expectEqual(row.button:GetText(), "Setup einladen", "invite button")
WoWMock.Run(row, "OnEnter")
tip = WoWMock.TooltipText(GameTooltip)
expect(tip:find("die noch fehlen", 1, true), "tooltip invite hint: " .. tip)

-- only the missing ones; one fails
table.remove(entry.invites, 2)                          -- Arthas Light left the list
data.invites.chars[#data.invites.chars + 1] = { name = "Kara Fail", class = "MAGE" }
data.invites.chars[#data.invites.chars + 1] = { name = "Neu Char", class = "MAGE" }
EVENTHELPER_TEST_NOT_FOUND = "%s wurde nicht gefunden."
WoWMock.calendar.failInvite["Kara Fail"] = "EVENTHELPER_TEST_NOT_FOUND"
refresh()
row = rowOf(first)
WoWMock.calendar.calls = {}
WoWMock.prints = {}
WoWMock.Click(row.button)
names = joined(WoWMock.CalendarCallNames())
expect(names:find("^OpenEvent,"), "opens the event first: " .. names)
expectEqual(invitesCalled(), "Arthas Light,Kara Fail,Neu Char", "only the missing ones, in setup order")
expect(names:find("CloseEvent$"), "closes the event at the end: " .. names)
local printed = joined(WoWMock.prints)
expect(plain(printed):find("Kalender: Kara Fail wurde nicht gefunden.", 1, true), "error text formatted: " .. printed)
expectEqual(lastPrint(), "[EventHelper] Setup eingeladen (" .. row.data.title
    .. "): 2 eingeladen, 2 schon eingeladen, 1 fehlgeschlagen", "invite summary")
expect(Events.state.invite == nil, "job done")
expectEqual(rowOf(first).data.state, "ok", "row ok again")

-- everyone there: nothing sent
WoWMock.calendar.calls = {}
WoWMock.calendar.failInvite["Kara Fail"] = nil
entry.invites[#entry.invites + 1] = { name = "Kara Fail" }
WoWMock.Click(rowOf(first).button)
expectEqual(invitesCalled(), "", "nobody invited twice")
expectEqual(lastPrint(), "[EventHelper] Setup eingeladen (" .. row.data.title
    .. "): 0 eingeladen, 5 schon eingeladen, 0 fehlgeschlagen", "all there")

-- One after another ---------------------------------------------------------------------------

local queued = {}
local realAfter = C_Timer.After
C_Timer.After = function(_, fn) queued[#queued + 1] = fn end
local function step()
    local fn = table.remove(queued, 1)
    expect(fn, "a step is queued")
    fn()
end
entry.invites = { { name = "Devi Res" } }
WoWMock.calendar.calls = {}
WoWMock.prints = {}
WoWMock.Click(rowOf(first).button)
expectEqual(invitesCalled(), "Arthas Light", "one invite per step")
expectEqual(rowOf(first).data.state, "inviting", "row shows the running job")
expectEqual(rowOf(first).state:GetText(), "lädt ein", "inviting word")
expect(not rowOf(first).button:IsShown(), "no button while inviting")
-- a pending action waits
WoWMock.calendar.pending = true
step()
expectEqual(invitesCalled(), "Arthas Light", "waits while an action is pending")
WoWMock.calendar.pending = false
step()
expectEqual(invitesCalled(), "Arthas Light,Kara Fail", "next after the wait")
-- a second click or a create cannot start while it runs
local ok, why = Events.Invite(rowOf(first).data)
expect(not ok and why == "inviting", "no second job")
step()
step()
expectEqual(invitesCalled(), "Arthas Light,Kara Fail,Neu Char", "all sent")
expect(Events.state.invite == nil, "job done after the last step")
expectEqual(lastPrint(), "[EventHelper] Setup eingeladen (" .. row.data.title
    .. "): 3 eingeladen, 2 schon eingeladen, 0 fehlgeschlagen", "stepped summary")

-- the player opens another event meanwhile: stop
entry.invites = {}
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf(first).button)
expectEqual(invitesCalled(), "Devi Res", "first step")
WoWMock.calendar.open = { title = "Fremd", description = "", calendarType = "GUILD_EVENT", hour = 1, minute = 0 }
step()
expectEqual(invitesCalled(), "Devi Res", "nothing more after the event changed")
expect(lastPrint():find("Abgebrochen: das Event ist nicht mehr geöffnet", 1, true), "abort note: " .. lastPrint())
expect(lastPrint():find("1 eingeladen, 1 schon eingeladen, 3 fehlgeschlagen", 1, true), "rest failed: " .. lastPrint())
expect(Events.state.invite == nil, "job gone")
C_Timer.After = realAfter

-- Refusals ------------------------------------------------------------------------------------

-- combat
local realCombat = InCombatLockdown
InCombatLockdown = function() return true end
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf(first).button)
expect(not invitesCalled():find("%a"), "nothing in combat")
expectEqual(lastPrint(), "[EventHelper] Setup einladen geht nicht im Kampf.", "combat note")
InCombatLockdown = realCombat

-- an unreadable (secret) invite list
entry.invites = { { name = "Devi Res" } }
local realSecret = issecretvalue
issecretvalue = function() return true end
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf(first).button)
expectEqual(invitesCalled(), "", "nothing sent without the list")
expect(lastPrint():find("Einladungsliste im Kampf nicht lesbar", 1, true), "secret note: " .. lastPrint())
issecretvalue = realSecret

-- the marker is gone: foreign, nothing sent
local description = entry.description
entry.description = "Von Hand."
WoWMock.calendar.calls = {}
WoWMock.Click(rowOf(first).button)
expectEqual(invitesCalled(), "", "no invite into a foreign event")
expect(Events.state.foreign[first], "marked foreign")
entry.description = description
Events.state.foreign = {}

-- without invites: no button on ok
data.invites = nil
refresh()
expect(not rowOf(first).button:IsShown(), "ok without invites has no button")
WoWMock.Run(rowOf(first), "OnEnter")
expect(not WoWMock.TooltipText(GameTooltip):find("Setup |", 1, true), "no setup line without invites")
