"use strict";

// Upcoming events, server -> game: format check, cleaning for the game font,
// fetch, and the EventsData.lua the addon reads (written into temp addon
// folders like guildbankHandouts.test.js).
const fs = require("fs");
const os = require("os");
const path = require("path");
const {
    syncEvents, fetchEvents, validateEvents, normalizeEvent, normalizeEvents, normalizeInvites, buildEventsFile, toUnix,
    EventsError, EVENTS_FILE, MAX_INVITES,
} = require("../lib/events");
const { parseSavedVariables } = require("../lib/luaParser");

const CONFIG = { baseUrl: "https://example.test:3005/", token: "ehl_secret", extraRoots: [] };

function event(over = {}) {
    return {
        id: "rh-123",
        title: "Karazhan – Gruppe 1 🔥",
        startTime: 1792000000,
        endTime: 1792012600,
        leader: "Arthas",
        signups: 9,
        cancelled: false,
        category: "Raid",
        server: "Die Gilde",
        gameVersion: "tbc",
        url: "https://example.test/events/123",
        ...over,
    };
}

function payload(over = {}) {
    return {
        format: "eventhelper-events",
        version: 1,
        generatedAt: "2026-12-20T17:42:00.000Z",
        events: [
            event({ id: "rh-200", startTime: 1792100000, gameVersion: "Forever" }),
            event(),
            event({ id: "rh-300", startTime: 1792200000, endTime: null, signups: null, cancelled: true, leader: "" }),
        ],
        ...over,
    };
}

function readBack(text) {
    return parseSavedVariables(text).EventHelperSync_Events;
}

function mockFetch(status, body) {
    global.fetch = jest.fn(async () => ({
        ok: status >= 200 && status < 300,
        status,
        text: async () => (typeof body === "string" ? body : JSON.stringify(body)),
    }));
}

afterEach(() => {
    delete global.fetch;
});

describe("toUnix", () => {
    it("nimmt Sekunden, Millisekunden, Ziffern-Strings und ISO", () => {
        expect(toUnix(1792000000)).toBe(1792000000);
        expect(toUnix(1792000000123)).toBe(1792000000);
        expect(toUnix("1792000000")).toBe(1792000000);
        expect(toUnix("2026-12-20T17:42:00.000Z")).toBe(Math.floor(Date.parse("2026-12-20T17:42:00Z") / 1000));
    });

    it("gibt null für Unbrauchbares", () => {
        for (const v of [null, undefined, 0, -5, "", "morgen", NaN, {}]) expect(toUnix(v)).toBeNull();
    });
});

describe("validateEvents", () => {
    it("nimmt Version 1 an", () => {
        const p = payload();
        expect(validateEvents(p)).toBe(p);
    });

    it("nimmt Version 2 (mit Setup-Einladungen) an", () => {
        const p = payload({ version: 2 });
        expect(validateEvents(p)).toBe(p);
    });

    it("lehnt eine höhere Version mit klarer Meldung ab", () => {
        expect(() => validateEvents(payload({ version: 3 })))
            .toThrow(/Version 3, dieses Sync-Tool kennt nur Version 2.*aktualisieren/);
    });

    it("lehnt ein anderes Format, kaputte Versionen und fehlende Events ab", () => {
        expect(() => validateEvents(payload({ format: "eventhelper-council" }))).toThrow(EventsError);
        expect(() => validateEvents(payload({ version: "1" }))).toThrow(/Ungültige Version/);
        expect(() => validateEvents(payload({ events: null }))).toThrow(/keine Events/);
        expect(() => validateEvents(null)).toThrow(/keine Event-Liste/);
        expect(() => validateEvents([])).toThrow(/keine Event-Liste/);
    });
});

describe("normalizeEvent", () => {
    it("macht Texte Latin-1 und entfernt Emojis", () => {
        const e = normalizeEvent(event());
        expect(e.title).toBe("Karazhan - Gruppe 1");
        expect([...e.title].every((ch) => ch.codePointAt(0) <= 0xff)).toBe(true);
        expect(e).toMatchObject({ id: "rh-123", startTime: 1792000000, endTime: 1792012600, signups: 9, cancelled: false });
    });

    it("entfernt | aus Titel, Leitung und Kategorie (Escape-Zeichen im Spiel)", () => {
        const e = normalizeEvent(event({ title: "Gruul |cffff0000rot|r | SSC", leader: "|Hplayer:x|h", category: "Raid|n" }));
        expect(e.title).toBe("Gruul cffff0000rot r SSC");
        expect(e.leader).toBe("Hplayer:x h");
        expect(e.category).toBe("Raid n");
        expect([e.title, e.leader, e.category].some((t) => t.includes("|"))).toBe(false);
    });

    it("lässt endTime und signups bei fehlenden Werten auf null", () => {
        const e = normalizeEvent(event({ endTime: null, signups: undefined }));
        expect(e.endTime).toBeNull();
        expect(e.signups).toBeNull();
        expect(normalizeEvent(event({ endTime: 1791999999 })).endTime).toBeNull();
        expect(normalizeEvent(event({ signups: "x" })).signups).toBeNull();
        expect(normalizeEvent(event({ signups: -3 })).signups).toBe(0);
    });

    it("hält die Kennung schlicht und die Spielversion klein", () => {
        expect(normalizeEvent(event({ id: " rh 12] " })).id).toBe("rh12");
        expect(normalizeEvent(event({ id: 77 })).id).toBe("77");
        expect(normalizeEvent(event({ gameVersion: " Forever " })).gameVersion).toBe("forever");
        expect(normalizeEvent(event({ gameVersion: null })).gameVersion).toBe("");
        expect(normalizeEvent(event({ cancelled: "yes" })).cancelled).toBe(false);
    });

    it("verwirft Events ohne Kennung oder Startzeit", () => {
        expect(normalizeEvent(event({ id: "" }))).toBeNull();
        // nothing left after cleaning: no marker "[EH ]" in the calendar
        expect(normalizeEvent(event({ id: " ] | " }))).toBeNull();
        expect(normalizeEvent(event({ id: "rh|12" })).id).toBe("rh12");
        expect(normalizeEvent(event({ startTime: null }))).toBeNull();
        expect(normalizeEvent(null)).toBeNull();
    });
});

describe("normalizeInvites", () => {
    it("übernimmt Gruppe und Chars in Setup-Reihenfolge", () => {
        const inv = normalizeInvites({
            group: "Raid 1",
            chars: [{ name: "Devi Res", class: "MAGE" }, { name: "Brôn Ásgeir", class: "warrior" }, { name: "Ohne", class: "" }],
        });
        expect(inv).toEqual({
            group: "Raid 1",
            chars: [
                { name: "Devi Res", class: "MAGE" },
                { name: "Brôn Ásgeir", class: "WARRIOR" },
                { name: "Ohne", class: "" },
            ],
        });
    });

    it("säubert Namen und verwirft Doppelte, Leere und Nicht-Latin-1", () => {
        const inv = normalizeInvites({
            group: "Raid | 2 🔥",
            chars: [
                { name: "  Devi   Res ", class: "MAGE" },
                { name: "devi res", class: "MAGE" },
                { name: "Ka|cffRot", class: "ROGUE" },
                { name: "Zeile\nUmbruch", class: "PRIEST" },
                { name: "Пётр Иванов", class: "PRIEST" },
                { name: "", class: "PRIEST" },
                { name: 7, class: "PRIEST" },
                null,
                { name: "Klasse Kaputt", class: "MA-GE 1" },
            ],
        });
        expect(inv.group).toBe("Raid 2");
        expect(inv.chars).toEqual([
            { name: "Devi Res", class: "MAGE" },
            { name: "Ka cffRot", class: "ROGUE" },
            { name: "Zeile Umbruch", class: "PRIEST" },
            { name: "Klasse Kaputt", class: "" },
        ]);
    });

    it("gibt null ohne brauchbare Chars und kappt bei MAX_INVITES", () => {
        expect(normalizeInvites(undefined)).toBeNull();
        expect(normalizeInvites({ group: "Raid 1" })).toBeNull();
        expect(normalizeInvites({ group: "", chars: [] })).toBeNull();
        expect(normalizeInvites({ chars: [{ name: "" }] })).toBeNull();
        const many = Array.from({ length: MAX_INVITES + 5 }, (_, i) => ({ name: `Char ${i}`, class: "MAGE" }));
        const inv = normalizeInvites({ chars: many });
        expect(inv.chars).toHaveLength(MAX_INVITES);
        expect(inv.group).toBe("");
    });

    it("hängt am Event nur, wenn der Server sie schickt", () => {
        expect(normalizeEvent(event()).invites).toBeNull();
        const e = normalizeEvent(event({ invites: { group: "", chars: [{ name: "Devi Res", class: "MAGE" }] } }));
        expect(e.invites).toEqual({ group: "", chars: [{ name: "Devi Res", class: "MAGE" }] });
    });
});

describe("normalizeEvents", () => {
    it("schreibt Version 2 nur, wenn ein Event Einladungen trägt", () => {
        expect(normalizeEvents(payload({ version: 2 })).version).toBe(1);
        const events = [event({ invites: { group: "Raid 1", chars: [{ name: "Devi Res", class: "MAGE" }] } })];
        expect(normalizeEvents(payload({ version: 2, events })).version).toBe(2);
    });

    it("sortiert nach Startzeit und setzt generatedAt in Sekunden", () => {
        const data = normalizeEvents(payload(), { syncVersion: "9.9.9" });
        expect(data.events.map((e) => e.id)).toEqual(["rh-123", "rh-200", "rh-300"]);
        expect(data.generatedAt).toBe(toUnix("2026-12-20T17:42:00.000Z"));
        expect(data).toMatchObject({ format: "eventhelper-events", version: 1, syncVersion: "9.9.9" });
    });

    it("nimmt die eigene Zeit, wenn generatedAt fehlt", () => {
        const data = normalizeEvents(payload({ generatedAt: undefined }), { now: new Date("2026-12-20T18:00:00Z") });
        expect(data.generatedAt).toBe(toUnix("2026-12-20T18:00:00Z"));
    });
});

describe("fetchEvents", () => {
    it("fragt per GET mit Bearer-Token nach Version 2", async () => {
        mockFetch(200, { data: payload() });
        const data = await fetchEvents(CONFIG);
        expect(data.format).toBe("eventhelper-events");
        const [url, init] = global.fetch.mock.calls[0];
        expect(url).toBe("https://example.test:3005/api/ingest/events?v=2");
        expect(init.method).toBe("GET");
        expect(init.headers.Authorization).toBe("Bearer ehl_secret");
    });

    it("erklärt ein 404 als zu alten Server mit Status", async () => {
        mockFetch(404, { error: { code: "not_found", message: "Not found" } });
        const err = await fetchEvents(CONFIG).catch((e) => e);
        expect(err).toBeInstanceOf(EventsError);
        expect(err.status).toBe(404);
        expect(err.message).toMatch(/kennt noch keine Event-Liste/);
    });

    it("reicht andere Fehler des Servers weiter", async () => {
        mockFetch(401, { error: { code: "bad_token", message: "API-Token unbekannt oder zurückgezogen." } });
        await expect(fetchEvents(CONFIG)).rejects.toThrow("API-Token unbekannt oder zurückgezogen.");
    });
});

describe("buildEventsFile", () => {
    it("schreibt Kopfzeile und globale Variable, Latin-1 und lesbar zurück", () => {
        const data = normalizeEvents(payload(), { syncVersion: "9.9.9" });
        const text = buildEventsFile(data, { syncVersion: "9.9.9", now: new Date("2026-12-20T17:45:00Z") });
        expect(text.split("\n")[0]).toBe(
            "-- Generated by EventHelper Sync 9.9.9 at 2026-12-20T17:45:00.000Z. Do not edit; it is overwritten.",
        );
        expect(text).toMatch(/^EventHelperSync_Events = \{$/m);
        expect([...text].every((ch) => ch.codePointAt(0) <= 0xff)).toBe(true);
        const back = readBack(text);
        expect(back.version).toBe(1);
        expect(back.events).toHaveLength(3);
        const cancelled = back.events[2];
        expect(cancelled.cancelled).toBe(true);
        // null fields are simply missing in Lua (nil)
        expect(cancelled.endTime).toBeUndefined();
        expect(cancelled.signups).toBeUndefined();
        expect(cancelled.leader).toBe("");
        expect(back.events[0].invites).toBeUndefined();
    });

    it("schreibt Einladungen Lua-sicher und liest sie unverändert zurück", () => {
        const invites = {
            group: "Raid 1",
            chars: [{ name: "Devi \"Res\"", class: "MAGE" }, { name: "Back\\Slash", class: "" }, { name: "Brôn Ásgeir", class: "WARRIOR" }],
        };
        const data = normalizeEvents(payload({ version: 2, events: [event({ invites })] }), { syncVersion: "9.9.9" });
        const text = buildEventsFile(data, { syncVersion: "9.9.9", now: new Date("2026-12-20T17:45:00Z") });
        expect(text).toContain('"Devi \\"Res\\""');
        expect(text).toContain('"Back\\\\Slash"');
        const back = readBack(text);
        expect(back.version).toBe(2);
        expect(back.events[0].invites).toEqual(invites);
    });
});

describe("syncEvents", () => {
    let tmp;
    let wow;

    beforeEach(() => {
        tmp = fs.mkdtempSync(path.join(os.tmpdir(), "ehs-events-"));
        wow = path.join(tmp, "World of Warcraft");
        for (const flavor of ["_anniversary_", "_classic_beta_"]) {
            fs.mkdirSync(path.join(wow, flavor, "Interface", "AddOns", "EventHelperSync"), { recursive: true });
        }
        fs.mkdirSync(path.join(wow, "_classic_era_", "Interface", "AddOns", "Gargul"), { recursive: true });
    });

    afterEach(() => {
        fs.rmSync(tmp, { recursive: true, force: true });
    });

    it("schreibt EventsData.lua in jeden gefundenen Addon-Ordner und legt keinen an", async () => {
        mockFetch(200, { data: payload() });
        const result = await syncEvents(CONFIG, { roots: [wow], now: new Date("2026-12-20T17:45:00Z") });

        expect(result).toMatchObject({ events: 3, errors: [] });
        expect(result.payload.events[0].id).toBe("rh-123");
        expect(result.files).toHaveLength(2);
        for (const flavor of ["_anniversary_", "_classic_beta_"]) {
            const dir = path.join(wow, flavor, "Interface", "AddOns", "EventHelperSync");
            expect(fs.readdirSync(dir)).toEqual([EVENTS_FILE]);
            expect(readBack(fs.readFileSync(path.join(dir, EVENTS_FILE), "utf8")).events[1].id).toBe("rh-200");
        }
        expect(fs.existsSync(path.join(wow, "_classic_era_", "Interface", "AddOns", "EventHelperSync"))).toBe(false);
    });

    it("schreibt nichts, wenn der Server eine neuere Version liefert", async () => {
        mockFetch(200, { data: payload({ version: 3 }) });
        await expect(syncEvents(CONFIG, { roots: [wow] })).rejects.toThrow(/Version 3/);
        expect(fs.readdirSync(path.join(wow, "_anniversary_", "Interface", "AddOns", "EventHelperSync"))).toEqual([]);
    });
});
