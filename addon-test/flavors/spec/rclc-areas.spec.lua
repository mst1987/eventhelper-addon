-- RCLootCouncil's history when its AceDB key moved (WoW Forever).
--
-- With region-wide names the newest AceDB (v39+) keys the loot history
-- "Alliance - PvE"; RCLootCouncil's own AceDB v33 keys it "Alliance - " from
-- the empty GetRealmName(). Which one RCLootCouncil uses depends on the addons
-- loaded before it, so it can show an empty area while the loot sits in the
-- other one. Collect.lua then reads every area of the player's faction, each
-- RCLC id once; with real realms (TBC) it stays with RCLootCouncil's own area.
local EHS = EventHelperSync

WoWMock.Fire("ADDON_LOADED", "EventHelperSync")
WoWMock.Fire("PLAYER_LOGIN")

local DAY = 86400
local T = WoWMock.now - DAY

local function link(id, name)
    return ("|cnIQ4:|Hitem:%d::::::::60:1489:::::::::|h[%s]|h|r"):format(id, name)
end
local function entry(itemId, n, name)
    return {
        lootWon = link(itemId, name), id = (T + n) .. "-" .. n, date = "2026/12/17", time = "21:51:00",
        response = "Mainspec/Need", responseID = 1, votes = 0, class = "PALADIN",
        instance = "Hyjal Summit-20 Player", boss = "The Wild King", owner = "Gemli Oo", isAwardReason = false,
    }
end
local function sources(rows)
    local n = 0
    for _, row in ipairs(rows) do if row.source == "rclc" then n = n + 1 end end
    return n
end

-- The loot in the regional area, RCLootCouncil looking at the empty old one
local pve = { ["Brando Noyd"] = { entry(280206, 1, "Abysswalker Greathammer"), entry(279029, 2, "Corrupted Pauldrons") } }
local old = {}
local horde = { ["Orc Grunt"] = { entry(18202, 3, "Eskhandar's Left Claw") } }
local api = { GetHistoryDB = function() return old end }
LibStub = function(name)
    if name == "AceAddon-3.0" then return { GetAddon = function() return api end } end
end
RCLootCouncilLootDB = { factionrealm = { ["Alliance - PvE"] = pve, ["Alliance - "] = old, ["Horde - PvE"] = horde } }

RegionalUniqueNamesEnabled = function() return true end
local rows = EHS:CollectRows()
expectEqual(sources(rows), 2, "Forever: the loot of the other area of the own faction")
expectEqual(rows[1].player, "Brando Noyd", "player of the moved area")
expectEqual(rows[1].itemId, 280206, "item of the moved area")
expectEqual(rows[1].instance, "Hyjal Summit-20 Player", "instance kept")
expectEqual(EHS.collectStats.rclc, 2, "stats count them")

-- The same award in both areas (synced again into the shown one) counts once;
-- one only in the shown area counts too.
old["Brando Noyd"] = { entry(280206, 1, "Abysswalker Greathammer") }
old["Devi Re"] = { entry(278229, 4, "Soulrip Staff") }
rows = EHS:CollectRows()
expectEqual(sources(rows), 3, "each RCLC id once over all areas")
local ids = {}
for _, row in ipairs(rows) do
    expect(not ids[row.rawId], "no doubled id " .. row.rawId)
    ids[row.rawId] = true
end
expect(ids[(T + 4) .. "-4"], "the award only in RCLootCouncil's own area")
expect(not ids[(T + 3) .. "-3"], "never the other faction's loot")

-- The export carries them (what the sync tool uploads)
local envelope = EHS:Rebuild()
local exported = 0
for _, session in ipairs(envelope.sessions) do
    for _, item in ipairs(session.items) do
        if item.source == "rclc" then exported = exported + 1 end
    end
end
expectEqual(exported, 3, "export: all three RCLC awards")

-- The live council signature sees the merged history too
expect(EHS:AwardHistorySignature():find("^3:"), "signature counts the merged history")

-- Real realms (TBC): only RCLootCouncil's own area, as before
RegionalUniqueNamesEnabled = nil
rows = EHS:CollectRows()
expectEqual(sources(rows), 2, "no regional names: RCLootCouncil's area only")
RegionalUniqueNamesEnabled = function() return false end
expectEqual(sources(EHS:CollectRows()), 2, "regional names off: RCLootCouncil's area only")
RegionalUniqueNamesEnabled = function() error("boom") end
expectEqual(sources(EHS:CollectRows()), 2, "a throwing check counts as off")

-- No RCLootCouncil API (not loaded yet): the raw SavedVariable
LibStub = nil
RegionalUniqueNamesEnabled = function() return true end
expectEqual(sources(EHS:CollectRows()), 3, "no API, Forever: all areas of the faction")
RegionalUniqueNamesEnabled = nil
RCLootCouncilLootDB.factionrealm["Alliance - " .. GetRealmName()] = { ["Karl"] = { entry(30001, 5, "Ring") } }
expectEqual(sources(EHS:CollectRows()), 1, "no API, real realm: the own realm's area only")

-- Nothing there, nothing breaks
RCLootCouncilLootDB = nil
expectEqual(sources(EHS:CollectRows()), 0, "no history")
RCLootCouncilLootDB = { factionrealm = "nope" }
RegionalUniqueNamesEnabled = function() return true end
expectEqual(sources(EHS:CollectRows()), 0, "broken SavedVariable")
RCLootCouncilLootDB = nil
RegionalUniqueNamesEnabled = nil
