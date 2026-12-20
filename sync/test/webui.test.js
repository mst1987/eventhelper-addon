"use strict";

// Der Server wird echt gestartet und über HTTP angesprochen — die Absicherung
// (Schlüssel, kein Token in der Antwort) ist genau das, was sich nicht durch
// Hinsehen prüfen lässt.

jest.mock("../lib/config", () => ({
    load: jest.fn(),
    save: jest.fn(),
    CONFIG_FILE: "C:/fake/.eventhelper-sync.json",
}));
jest.mock("../lib/wowPaths", () => ({
    discover: jest.fn(() => [
        { path: "C:/WoW/_classic_era_/WTF/Account/PULSE/SavedVariables/EventHelperSync.lua", flavor: "_classic_era_", account: "PULSE", mtime: 1 },
    ]),
    flavorLabel: jest.requireActual("../lib/wowPaths").flavorLabel,
    describeAddonDirs: jest.fn(() => []),
}));
jest.mock("../lib/uploader", () => ({ fetchRaidStatus: jest.fn() }));
jest.mock("child_process");

const config = require("../lib/config");
const wowPaths = require("../lib/wowPaths");
const { fetchRaidStatus } = require("../lib/uploader");
const { execFile } = require("child_process");
const { createWebUI, safeConfig } = require("../lib/webui");

const CONFIG = {
    baseUrl: "https://example.test:3005",
    token: "ehl_supersecret_value_1234",
    savedVariablesPath: "",
    extraRoots: [],
    pollSeconds: 15,
};

function fakeRunner(over = {}) {
    return {
        state: {
            version: "1.1.0",
            file: "C:/WoW/EventHelperSync.lua",
            fileMtime: 1700000000000,
            sessions: [{ sessionId: "eh-1-ssc", startedAt: 1e12, endedAt: 1e12, instance: "SSC", items: 3 }],
            readError: null,
            lastCheck: 1700000000000,
            lastUpload: null,
            lastError: null,
            uploading: false,
            log: [{ at: 1700000000000, level: "info", text: "los" }],
        },
        config: CONFIG,
        reload: jest.fn(),
        uploadNow: jest.fn(async () => [{ sessionId: "eh-1-ssc", status: "pending", added: 3 }]),
        uploadOne: jest.fn(async () => [{ sessionId: "eh-1-ssc", status: "pending", added: 3 }]),
        testConnection: jest.fn(async () => true),
        stop: jest.fn(),
        ...over,
    };
}

let ui;
let base;
let key;

beforeEach(async () => {
    jest.clearAllMocks();
    config.load.mockReturnValue({ ...CONFIG });
    fetchRaidStatus.mockResolvedValue({ raids: [] });
});

afterEach(() => {
    if (ui) ui.stop();
    ui = null;
});

async function startUI(runner, options) {
    ui = createWebUI(runner, options);
    // Port 0 lässt das Betriebssystem einen freien wählen.
    const url = await ui.start(0);
    const parsed = new URL(url);
    base = `${parsed.protocol}//${parsed.host}`;
    key = parsed.searchParams.get("key");
    return url;
}

const get = (path, k = key) => fetch(`${base}${path}${path.includes("?") ? "&" : "?"}key=${k}`);
const post = (path, body, k = key) => fetch(`${base}${path}?key=${k}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body || {}),
});

describe("safeConfig", () => {
    it("gibt das Token nie heraus, nur seine letzten vier Zeichen", () => {
        const safe = safeConfig(CONFIG);
        expect(safe).not.toHaveProperty("token");
        expect(safe.hasToken).toBe(true);
        expect(safe.tokenHint).toBe("1234");
        expect(JSON.stringify(safe)).not.toContain("supersecret");
    });

    it("meldet ein fehlendes Token als solches", () => {
        const safe = safeConfig({ ...CONFIG, token: "" });
        expect(safe.hasToken).toBe(false);
        expect(safe.tokenHint).toBe("");
    });
});

describe("webui", () => {
    describe("Absicherung", () => {
        it("bindet nur an 127.0.0.1", async () => {
            const url = await startUI(fakeRunner());
            expect(url.startsWith("http://127.0.0.1:")).toBe(true);
        });

        it("würfelt bei jedem Start einen neuen Schlüssel aus", async () => {
            const a = createWebUI(fakeRunner());
            const b = createWebUI(fakeRunner());
            expect(a.key).not.toBe(b.key);
            expect(a.key).toHaveLength(32);
        });

        // Eine fremde Webseite könnte im Hintergrund auf localhost schiessen —
        // ohne den Schlüssel darf sie nichts erfahren und nichts ändern.
        it("weist Aufrufe ohne gültigen Schlüssel ab", async () => {
            await startUI(fakeRunner());
            for (const res of await Promise.all([
                get("/", "falsch"),
                get("/api/state", "falsch"),
                post("/api/settings", { baseUrl: "https://boes.example" }, "falsch"),
                post("/api/upload", {}, "falsch"),
            ])) {
                expect(res.status).toBe(403);
            }
        });

        it("ändert bei abgewiesenem Aufruf nichts", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            await post("/api/settings", { baseUrl: "https://boes.example" }, "falsch");
            await post("/api/upload", {}, "falsch");
            expect(config.save).not.toHaveBeenCalled();
            expect(runner.uploadNow).not.toHaveBeenCalled();
        });
    });

    describe("GET /", () => {
        it("liefert die Seite aus", async () => {
            await startUI(fakeRunner());
            const res = await get("/");
            expect(res.status).toBe(200);
            expect(res.headers.get("content-type")).toMatch(/text\/html/);
            const html = await res.text();
            expect(html).toContain("<title>EventHelper Sync</title>");
        });

        // Ein Raid, dessen Upload unbestätigt in der Addon-Inbox liegt, stand
        // früher als "Importiert" da, obwohl beim Event noch nichts war.
        it("zeigt Raids mit Status pending als eigene Gruppe mit Link zur Inbox", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).toContain('r.status === "pending"');
            expect(html).toContain('wait: "Wartet in der Inbox"');
            expect(html).toContain('label: "Im Web zuordnen"');
            expect(html).toContain('"/history/inbox"');
        });

        it("hat das Token nicht im Seitenquelltext", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).not.toContain("supersecret");
        });
    });

    describe("GET /api/state", () => {
        it("liefert Stand, Sessions und Verlauf", async () => {
            await startUI(fakeRunner());
            const body = await (await get("/api/state")).json();
            expect(body).toMatchObject({
                version: "1.1.0",
                file: "C:/WoW/EventHelperSync.lua",
                uploading: false,
            });
            expect(body.sessions).toHaveLength(1);
            expect(body.log).toHaveLength(1);
        });

        it("liefert die WoW-Installationen zur Auswahl", async () => {
            await startUI(fakeRunner());
            const body = await (await get("/api/state")).json();
            expect(body.candidates).toEqual([{
                path: "C:/WoW/_classic_era_/WTF/Account/PULSE/SavedVariables/EventHelperSync.lua",
                flavor: "_classic_era_",
                label: "Classic Era",
                account: "PULSE",
            }]);
        });

        it("gibt das Token auch hier nicht preis", async () => {
            await startUI(fakeRunner());
            const text = await (await get("/api/state")).text();
            expect(text).not.toContain("supersecret");
            expect(JSON.parse(text).config.tokenHint).toBe("1234");
        });
    });

    describe("POST /api/settings", () => {
        it("speichert die geänderten Werte und lädt den Runner neu", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            const res = await post("/api/settings", {
                baseUrl: "https://neu.example:3005",
                token: "",
                savedVariablesPath: "C:/anders/EventHelperSync.lua",
                pollSeconds: 30,
            });
            expect(res.status).toBe(200);
            expect(config.save).toHaveBeenCalledWith(expect.objectContaining({
                baseUrl: "https://neu.example:3005",
                savedVariablesPath: "C:/anders/EventHelperSync.lua",
                pollSeconds: 30,
            }));
            expect(runner.reload).toHaveBeenCalled();
        });

        // Sonst wäre das Token weg, sobald jemand nur den Port ändert.
        it("behält das gespeicherte Token, wenn das Feld leer bleibt", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "https://neu.example", token: "" });
            expect(config.save.mock.calls[0][0].token).toBe(CONFIG.token);
        });

        it("übernimmt ein neu eingetragenes Token", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "https://neu.example", token: "ehl_ganzneu" });
            expect(config.save.mock.calls[0][0].token).toBe("ehl_ganzneu");
        });

        it("schneidet abschliessende Schrägstriche von der Adresse ab", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "https://neu.example:3005///" });
            expect(config.save.mock.calls[0][0].baseUrl).toBe("https://neu.example:3005");
        });

        it("hält das Prüfintervall in vernünftigen Grenzen", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "x", pollSeconds: 1 });
            expect(config.save.mock.calls[0][0].pollSeconds).toBe(5);
            config.save.mockClear();
            await post("/api/settings", { baseUrl: "x", pollSeconds: 99999 });
            expect(config.save.mock.calls[0][0].pollSeconds).toBe(600);
        });

        // The LevelHelper module switch (config.modules.levelhelper).
        it("schaltet das Modul LevelHelper-Bestzeiten ein und aus", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "x", modules: { levelhelper: false } });
            expect(config.save.mock.calls[0][0].modules).toEqual({ levelhelper: false });
            config.save.mockClear();
            await post("/api/settings", { baseUrl: "x", modules: { levelhelper: true } });
            expect(config.save.mock.calls[0][0].modules).toEqual({ levelhelper: true });
        });

        it("lässt das Modul automatisch, wenn das Formular es nicht schickt (Einrichtung)", async () => {
            config.load.mockReturnValue({ ...CONFIG, modules: {} });
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "x" });
            const saved = config.save.mock.calls[0][0];
            expect(saved.modules === undefined || saved.modules.levelhelper === undefined).toBe(true);
        });

        it("nimmt nur boolesche Werte für das Modul an", async () => {
            await startUI(fakeRunner());
            await post("/api/settings", { baseUrl: "x", modules: { levelhelper: "ja" } });
            expect(config.save.mock.calls[0][0].modules.levelhelper).toBeUndefined();
        });
    });

    describe("GET /api/state — LevelHelper", () => {
        it("reicht den LevelHelper-Stand und die Modulwahl durch", async () => {
            const levelHelper = { show: true, enabled: true, found: true, runs: 12, golds: 4 };
            const runner = fakeRunner({ config: { ...CONFIG, modules: { levelhelper: true } } });
            runner.state.levelHelper = levelHelper;
            await startUI(runner);
            const body = await (await get("/api/state")).json();
            expect(body.levelHelper).toEqual(levelHelper);
            expect(body.config.modules).toEqual({ levelhelper: true });
        });
    });

    describe("POST /api/upload", () => {
        it("stösst einen Upload an und gibt das Ergebnis zurück", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            const body = await (await post("/api/upload")).json();
            expect(runner.uploadNow).toHaveBeenCalled();
            expect(body.results).toEqual([{ sessionId: "eh-1-ssc", status: "pending", added: 3 }]);
        });

        it("reicht einen Fehler als lesbare Meldung durch", async () => {
            const runner = fakeRunner({
                uploadNow: jest.fn(async () => { throw new Error("Server nicht erreichbar"); }),
            });
            await startUI(runner);
            const res = await post("/api/upload");
            expect(res.status).toBe(500);
            expect((await res.json()).error).toBe("Server nicht erreichbar");
        });
    });

    describe("POST /api/test", () => {
        it("prüft die Verbindung", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            expect((await post("/api/test")).status).toBe(200);
            expect(runner.testConnection).toHaveBeenCalled();
        });

        it("meldet ein abgelehntes Token", async () => {
            const runner = fakeRunner({
                testConnection: jest.fn(async () => { throw new Error("API-Token unbekannt oder zurückgezogen."); }),
            });
            await startUI(runner);
            const res = await post("/api/test");
            expect(res.status).toBe(500);
            expect((await res.json()).error).toMatch(/Token unbekannt/);
        });
    });

    describe("GET /api/raids", () => {
        it("gibt die Raid-Liste vom Server weiter", async () => {
            fetchRaidStatus.mockResolvedValue({ raids: [{ eventId: "e1", status: "ready" }] });
            const runner = fakeRunner();
            await startUI(runner);

            const res = await get("/api/raids");

            expect(res.status).toBe(200);
            expect(fetchRaidStatus).toHaveBeenCalledWith(runner.config, runner.state.sessions);
            expect((await res.json()).raids).toEqual([{ eventId: "e1", status: "ready" }]);
        });

        // Das Token bleibt im Node-Prozess — nur der letzte Teil der Antwort
        // geht an die Seite, nie die Anfrage an den echten Server selbst.
        it("reicht einen Fehler vom echten Server als lesbare Meldung durch", async () => {
            fetchRaidStatus.mockRejectedValue(new Error("https://example.test nicht erreichbar: ECONNREFUSED"));
            await startUI(fakeRunner());
            const res = await get("/api/raids");
            expect(res.status).toBe(500);
            expect((await res.json()).error).toMatch(/nicht erreichbar/);
        });
    });

    describe("POST /api/upload-one", () => {
        it("lädt genau die angegebene Session hoch", async () => {
            const runner = fakeRunner();
            await startUI(runner);

            const res = await post("/api/upload-one", { sessionId: "eh-1-ssc" });

            expect(res.status).toBe(200);
            expect(runner.uploadOne).toHaveBeenCalledWith("eh-1-ssc");
            expect((await res.json()).results).toEqual([{ sessionId: "eh-1-ssc", status: "pending", added: 3 }]);
        });

        it("verlangt eine sessionId", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            const res = await post("/api/upload-one", {});
            expect(res.status).toBe(400);
            expect(runner.uploadOne).not.toHaveBeenCalled();
        });

        it("reicht einen Fehler als lesbare Meldung durch", async () => {
            const runner = fakeRunner({
                uploadOne: jest.fn(async () => { throw new Error("Server nicht erreichbar"); }),
            });
            await startUI(runner);
            const res = await post("/api/upload-one", { sessionId: "eh-1-ssc" });
            expect(res.status).toBe(500);
            expect((await res.json()).error).toBe("Server nicht erreichbar");
        });
    });

    describe("POST /api/open-external", () => {
        it("öffnet eine Adresse des eingestellten Servers im echten Browser", async () => {
            await startUI(fakeRunner());
            const res = await post("/api/open-external", { url: "https://example.test:3005/raids/detail?event=eh-1" });
            expect(res.status).toBe(200);
            expect(execFile).toHaveBeenCalled();
        });

        // Sonst wäre das ein offener Redirector für beliebige Adressen — der
        // Sync-Prozess soll nur auf den eigenen, eingestellten Server zeigen.
        it("weist eine fremde Adresse ab, ohne den Browser zu öffnen", async () => {
            await startUI(fakeRunner());
            const res = await post("/api/open-external", { url: "https://boes.example/phish" });
            expect(res.status).toBe(400);
            expect(execFile).not.toHaveBeenCalled();
        });

        it("weist eine Adresse ab, die nur mit dem Server-Präfix beginnt, aber ein anderer Host ist", async () => {
            await startUI(fakeRunner());
            // "https://example.test:3005.boes.example/..." beginnt als String
            // mit der Basis-URL, ist aber ein anderer Host.
            const res = await post("/api/open-external", { url: "https://example.test:3005.boes.example/x" });
            expect(res.status).toBe(400);
            expect(execFile).not.toHaveBeenCalled();
        });
    });

    describe("POST /api/quit", () => {
        it("stoppt den Runner und antwortet, bevor onQuit aufgerufen wird", async () => {
            const runner = fakeRunner();
            const onQuit = jest.fn();
            await startUI(runner, { onQuit });

            const res = await post("/api/quit");

            expect(res.status).toBe(200);
            expect(runner.stop).toHaveBeenCalled();
            // onQuit (im echten Betrieb process.exit) darf erst NACH der
            // Antwort kommen — sonst bekäme die Seite sie nie zu sehen.
            expect(onQuit).not.toHaveBeenCalled();
            await new Promise((r) => setTimeout(r, 100));
            expect(onQuit).toHaveBeenCalled();
        });

        it("funktioniert auch ohne onQuit (z.B. im Test ohne echten Prozess)", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            const res = await post("/api/quit");
            expect(res.status).toBe(200);
            expect(runner.stop).toHaveBeenCalled();
        });
    });

    describe("Gildenbank-Ausgabeliste", () => {
        const HANDOUTS = {
            fetching: false, lastFetch: 1700000000000, generatedAt: 1791294674, banks: 1, handouts: 3,
            files: ["A"], lastError: null, done: 1, reporting: false, lastReport: null, reportError: null,
        };

        it("liefert den Stand mit /api/state", async () => {
            const runner = fakeRunner();
            runner.state.handouts = HANDOUTS;
            await startUI(runner);
            const body = await (await get("/api/state")).json();
            expect(body.handouts).toEqual(HANDOUTS);
        });

        it("meldet auf Klick erst das Abgehakte, holt dann sofort", async () => {
            const order = [];
            const runner = fakeRunner({
                reportHandoutsDone: jest.fn(async () => { order.push("report"); return true; }),
                refreshHandouts: jest.fn(async () => { order.push("fetch"); return { handouts: 3 }; }),
            });
            runner.state.handouts = HANDOUTS;
            await startUI(runner);
            const res = await post("/api/handouts");
            expect(res.status).toBe(200);
            expect(order).toEqual(["report", "fetch"]);
            expect(runner.reportHandoutsDone).toHaveBeenCalledWith({ force: true });
            expect(runner.refreshHandouts).toHaveBeenCalledWith({ force: true });
            expect((await res.json()).handouts.handouts).toBe(3);
        });

        it("reicht einen Fehler beim Holen als Meldung durch", async () => {
            const runner = fakeRunner({
                reportHandoutsDone: jest.fn(async () => false),
                refreshHandouts: jest.fn(async () => null),
            });
            runner.state.handouts = { ...HANDOUTS, lastError: { at: 1, message: "Server weg" } };
            await startUI(runner);
            const res = await post("/api/handouts");
            expect(res.status).toBe(502);
            expect((await res.json()).error).toBe("Server weg");
        });
    });

    describe("Kalender-Events", () => {
        const EVENTS = {
            fetching: false, lastFetch: 1700000000000, generatedAt: 1792000000, events: 1,
            list: [{ id: "rh-1", title: "Hyjal 20er", startTime: 1792100000, gameVersion: "tbc", cancelled: false }],
            files: ["A/EventsData.lua"], lastError: null, unsupported: false, changedAt: 0,
        };

        it("liefert den Stand samt Event-Liste mit /api/state", async () => {
            const runner = fakeRunner();
            runner.state.events = EVENTS;
            await startUI(runner);
            const body = await (await get("/api/state")).json();
            expect(body.events).toEqual(EVENTS);
        });

        it("liefert null, solange der Runner keine Events kennt", async () => {
            await startUI(fakeRunner());
            expect((await (await get("/api/state")).json()).events).toBeNull();
        });

        it("holt auf Klick sofort und meldet das Ergebnis", async () => {
            const runner = fakeRunner({ refreshEvents: jest.fn(async () => ({ events: 1 })) });
            runner.state.events = EVENTS;
            await startUI(runner);
            const res = await post("/api/events");
            expect(res.status).toBe(200);
            expect(runner.refreshEvents).toHaveBeenCalledWith({ force: true });
            expect((await res.json()).events.events).toBe(1);
        });

        it("ein Server ohne Route ist kein Fehler, sondern kommt als unsupported an", async () => {
            const runner = fakeRunner({ refreshEvents: jest.fn(async () => null) });
            runner.state.events = { ...EVENTS, unsupported: true, list: [] };
            await startUI(runner);
            const res = await post("/api/events");
            expect(res.status).toBe(200);
            expect((await res.json()).events.unsupported).toBe(true);
        });

        it("reicht einen Fehler beim Holen als Meldung durch", async () => {
            const runner = fakeRunner({ refreshEvents: jest.fn(async () => null) });
            runner.state.events = { ...EVENTS, lastError: { at: 1, message: "Server weg" } };
            await startUI(runner);
            const res = await post("/api/events");
            expect(res.status).toBe(502);
            expect((await res.json()).error).toBe("Server weg");
        });

        it("hat die Kachel unter Weiteres, den Knopf und die Automatik-Zeile in den Einstellungen", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).toContain('kicker: "Kalender-Events"');
            expect(html).toContain('data-act="events"');
            expect(html).toContain("Events holen");
            expect(html).toContain('id="auto-events"');
            expect(html).toContain("d.events.changedAt > sv");
        });
    });

    describe("Council-Daten", () => {
        const COUNCIL = {
            fetching: false, lastFetch: 1700000000000, generatedAt: 1791234567, raiders: 24,
            categories: [{ id: "123", name: "SSC/TK Mittwoch", raiders: 24 }], fallback: false,
            files: ["A", "B"], lastError: null,
        };

        it("liefert den Council-Stand mit /api/state, ohne Kategorie/Rolle in der Konfiguration", async () => {
            const runner = fakeRunner();
            runner.state.council = COUNCIL;
            await startUI(runner);
            const body = await (await get("/api/state")).json();
            expect(body.council).toEqual(COUNCIL);
            expect(body.config.councilCategory).toBeUndefined();
            expect(body.config.councilRole).toBeUndefined();
        });

        it("holt auf Klick sofort und meldet das Ergebnis", async () => {
            const runner = fakeRunner({ refreshCouncil: jest.fn(async () => ({ raiders: 24 })) });
            runner.state.council = COUNCIL;
            await startUI(runner);
            const res = await post("/api/council");
            expect(res.status).toBe(200);
            expect(runner.refreshCouncil).toHaveBeenCalledWith({ force: true });
            expect((await res.json()).council.raiders).toBe(24);
        });

        it("reicht einen Fehler beim Holen als Meldung durch", async () => {
            const runner = fakeRunner({ refreshCouncil: jest.fn(async () => null) });
            runner.state.council = { ...COUNCIL, lastError: { at: 1, message: "Server weg" } };
            await startUI(runner);
            const res = await post("/api/council");
            expect(res.status).toBe(502);
            expect((await res.json()).error).toBe("Server weg");
        });

        it("lässt eine alte Council-Auswahl (Rückfall für ältere Server) stehen und nimmt keine neue an", async () => {
            config.load.mockReturnValue({ ...CONFIG, councilCategory: "123", councilRole: "caster" });
            await startUI(fakeRunner());
            await post("/api/settings", {
                baseUrl: "https://example.test:3005", councilCategory: "999", councilRole: "healer",
            });
            expect(config.save).toHaveBeenLastCalledWith(
                expect.objectContaining({ councilCategory: "123", councilRole: "caster" }),
            );
        });

        it("hat den Knopf in den Einstellungen und die Kachel, aber keine Kategorie-Auswahl mehr", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).toContain('data-act="council"');
            expect(html).toContain("Council holen");
            expect(html).toContain('kicker: "Loot-Council"');
            expect(html).toContain('"/lootcouncil"');
            expect(html).toContain('"Kategorien"');
            expect(html).not.toContain('name="councilCategory"');
            expect(html).not.toContain('name="councilRole"');
        });
    });

    describe("Neugestaltung (Fenster im EventHelper-Stil)", () => {
        it("liefert Verbindung, Verlaufsgrenze und Intervalle mit /api/state", async () => {
            const runner = fakeRunner();
            Object.assign(runner.state, {
                connection: { ok: false, at: 1, message: "ECONNREFUSED" },
                logLimit: 300,
                intervals: { councilMs: 900000, handoutsMs: 300000 },
            });
            await startUI(runner);
            const body = await (await get("/api/state")).json();
            expect(body.connection).toEqual({ ok: false, at: 1, message: "ECONNREFUSED" });
            expect(body.logLimit).toBe(300);
            expect(body.intervals).toEqual({ councilMs: 900000, handoutsMs: 300000 });
        });

        it("liefert die gefundenen Addon-Ordner mit Version, gemessen an der Version des Tools", async () => {
            wowPaths.describeAddonDirs.mockReturnValue([
                { flavor: "_classic_beta_", label: "Forever", dir: "D:/WoW/_classic_beta_/Interface/AddOns/EventHelperSync", version: "1.0.0", outdated: true },
            ]);
            await startUI(fakeRunner());
            const body = await (await get("/api/state")).json();
            expect(body.addonDirs).toEqual([
                { flavor: "_classic_beta_", label: "Forever", dir: "D:/WoW/_classic_beta_/Interface/AddOns/EventHelperSync", version: "1.0.0", outdated: true },
            ]);
            expect(wowPaths.describeAddonDirs).toHaveBeenCalledWith(CONFIG.extraRoots, expect.objectContaining({ toolVersion: "1.1.0" }));
        });

        // Die Seite fragt alle 3 s; die Laufwerke dafür jedes Mal abzusuchen
        // wäre Verschwendung. Nach dem Speichern aber sofort neu.
        it("sucht die Addon-Ordner nicht bei jeder Anfrage neu, nach dem Speichern aber schon", async () => {
            await startUI(fakeRunner());
            await get("/api/state");
            await get("/api/state");
            expect(wowPaths.describeAddonDirs).toHaveBeenCalledTimes(1);
            await post("/api/settings", { baseUrl: "https://example.test:3005" });
            await get("/api/state");
            expect(wowPaths.describeAddonDirs).toHaveBeenCalledTimes(2);
        });

        it("prüft die Verbindung mit eingetippten, noch nicht gespeicherten Werten", async () => {
            const runner = fakeRunner();
            await startUI(runner);
            await post("/api/test", { baseUrl: "https://neu.example:3005//", token: " ehl_neu " });
            expect(runner.testConnection).toHaveBeenCalledWith({ baseUrl: "https://neu.example:3005", token: "ehl_neu" });
            expect(config.save).not.toHaveBeenCalled();
            await post("/api/test", {});
            expect(runner.testConnection).toHaveBeenLastCalledWith({});
        });

        it("POST /api/check sieht sofort in die Addon-Datei", async () => {
            const runner = fakeRunner({ tick: jest.fn(async () => {}) });
            await startUI(runner);
            const res = await post("/api/check");
            expect(res.status).toBe(200);
            expect(runner.tick).toHaveBeenCalled();
            expect((await res.json()).lastCheck).toBe(1700000000000);
        });

        it("hält die Verbindungsanzeige mit der Raid-Liste aktuell", async () => {
            const runner = fakeRunner({ noteConnection: jest.fn() });
            await startUI(runner);
            await get("/api/raids");
            expect(runner.noteConnection).toHaveBeenLastCalledWith(null);
            const err = new Error("nicht erreichbar");
            fetchRaidStatus.mockRejectedValue(err);
            await get("/api/raids");
            expect(runner.noteConnection).toHaveBeenLastCalledWith(err);
        });

        it("hat die vier Ansichten, ohne externe Schriften oder Skripte", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            for (const id of ["v-setup", "v-main", "v-settings", "v-log"]) expect(html).toContain(`id="${id}"`);
            expect(html).not.toMatch(/fonts\.googleapis|Cinzel|<script src=|<link rel="stylesheet"/);
            expect(html).toContain("const APP_WIDTH = 760;");
        });

        it("bettet die WoW-Icons ein, statt sie zur Laufzeit zu laden", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).not.toContain("zamimg.com");
            expect((html.match(/data:image\/jpeg;base64,/g) || []).length).toBeGreaterThanOrEqual(4);
        });

        it("hat Favicon und Programm-Icon im selben Wappen-Stil", async () => {
            const fs = require("fs");
            const path = require("path");
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            const svg = fs.readFileSync(path.join(__dirname, "..", "assets", "icon.svg"), "utf8");
            for (const color of ["8a7cff", "35d6c4", "130f26"]) {
                expect(html).toContain(`%23${color}`);
                expect(svg).toContain(`#${color}`);
            }
        });

        it("zeigt neue Council-/Ausgabelisten-Daten nur bis zum nächsten Schreiben der SavedVariables", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).toContain("d.council.changedAt > sv");
            expect(html).toContain("d.handouts.changedAt > sv");
            expect(html).toContain("im Spiel /reload");
        });
    });

    describe("Updates (lib/updater.js)", () => {
        const RELEASES = "https://github.com/mst1987/eventhelper-addon/releases";

        function fakeUpdater(over = {}) {
            const state = {
                toolVersion: "1.14.0", canSelfUpdate: true, releasesPage: RELEASES, checking: false, checkedAt: 5,
                latest: { version: "1.15.0", url: `${RELEASES}/tag/v1.15.0` }, toolOutdated: true, addons: [],
                available: true, installing: false, lastError: null,
            };
            return {
                state,
                snapshot: jest.fn(() => state),
                check: jest.fn(async () => state),
                install: jest.fn(async () => ({ addons: [{ label: "Forever", dir: "D", files: 3, restartNeeded: false }], restarting: true })),
                ...over,
            };
        }

        it("liefert den Update-Stand mit /api/state (null ohne Updater)", async () => {
            const updater = fakeUpdater();
            await startUI(fakeRunner(), { updater });
            const body = await (await get("/api/state")).json();
            expect(body.update).toMatchObject({ available: true, latest: { version: "1.15.0" }, toolOutdated: true });
            expect(updater.snapshot).toHaveBeenCalled();

            ui.stop();
            await startUI(fakeRunner());
            expect((await (await get("/api/state")).json()).update).toBeNull();
        });

        it("Nach Updates suchen und Installieren rufen den Updater", async () => {
            const updater = fakeUpdater();
            await startUI(fakeRunner(), { updater });
            const checked = await (await post("/api/update/check")).json();
            expect(checked.update.latest.version).toBe("1.15.0");
            expect(updater.check).toHaveBeenCalledTimes(1);

            const installed = await (await post("/api/update/install")).json();
            expect(installed).toMatchObject({ ok: true, restarting: true, addons: [{ label: "Forever" }] });
            expect(updater.install).toHaveBeenCalledTimes(1);
        });

        it("ein Fehler beim Installieren kommt als Meldung an", async () => {
            const updater = fakeUpdater({ install: jest.fn(async () => { throw new Error("Prüfsumme stimmt nicht"); }) });
            await startUI(fakeRunner(), { updater });
            const res = await post("/api/update/install");
            expect(res.status).toBe(500);
            expect((await res.json()).error).toMatch(/Prüfsumme/);
        });

        it("ohne Updater gibt es die Endpunkte nicht", async () => {
            await startUI(fakeRunner());
            expect((await post("/api/update/check")).status).toBe(404);
            expect((await post("/api/update/install")).status).toBe(404);
        });

        it("öffnet die Release-Seite, aber keine andere GitHub-Adresse", async () => {
            await startUI(fakeRunner(), { updater: fakeUpdater() });
            expect((await post("/api/open-external", { url: `${RELEASES}/tag/v1.15.0` })).status).toBe(200);
            expect(execFile).toHaveBeenCalledTimes(1);
            expect((await post("/api/open-external", { url: `${RELEASES}-evil/x` })).status).toBe(400);
            expect((await post("/api/open-external", { url: "https://github.com/someone/else" })).status).toBe(400);
            expect(execFile).toHaveBeenCalledTimes(1);
        });

        it("die Seite hat Hinweisstreifen, Versionskarte und die Aktionen", async () => {
            await startUI(fakeRunner());
            const html = await (await get("/")).text();
            expect(html).toContain('id="upd"');
            expect(html).toContain('data-act="update-install"');
            expect(html).toContain('data-act="update-check"');
            expect(html).toContain('data-act="update-notes"');
            expect(html).toContain("/api/update/install");
            expect(html).toContain("window.close()");
        });
    });

    it("antwortet auf unbekannte Pfade mit 404", async () => {
        await startUI(fakeRunner());
        expect((await get("/gibtsnicht")).status).toBe(404);
    });
});
