"use strict";

// The runner's upcoming events (EventsData.lua for the calendar page): when
// they are fetched (start, every 15 minutes, after uploads, on new settings),
// that a failure never stops anything, and that an EventHelper without the
// route (404) is skipped quietly. config/wowPaths/uploader/fs are mocked as
// in the other runner tests.
jest.mock("../lib/config");
jest.mock("../lib/wowPaths");
jest.mock("../lib/council");
jest.mock("fs");
jest.mock("../lib/uploader", () => ({
    ...jest.createMockFromModule("../lib/uploader"),
    UploadError: jest.requireActual("../lib/uploader").UploadError,
}));
jest.mock("../lib/guildbankHandouts", () => {
    const actual = jest.requireActual("../lib/guildbankHandouts");
    return { ...actual, syncHandouts: jest.fn(), reportDone: jest.fn(), readGuildBankDone: jest.fn() };
});
jest.mock("../lib/events", () => {
    const actual = jest.requireActual("../lib/events");
    return { ...actual, syncEvents: jest.fn() };
});

const fs = require("fs");
const config = require("../lib/config");
const wowPaths = require("../lib/wowPaths");
const uploader = require("../lib/uploader");
const council = require("../lib/council");
const handouts = require("../lib/guildbankHandouts");
const events = require("../lib/events");
const { createRunner, EVENTS_INTERVAL_MS, EVENTS_MIN_GAP_MS } = require("../lib/runner");

const RESULT = {
    payload: {
        format: "eventhelper-events", version: 1, generatedAt: 1792000000, syncVersion: "x",
        events: [{ id: "rh-1", startTime: 1792100000 }, { id: "rh-2", startTime: 1792200000 }],
    },
    events: 2,
    dirs: [{ flavor: "_classic_beta_", dir: "A" }],
    files: ["A/EventsData.lua"],
    errors: [],
};

const flush = () => new Promise((r) => jest.requireActual("timers").setImmediate(r));

let stored;
let now;

beforeEach(() => {
    jest.clearAllMocks();
    now = 1_800_000_000_000;
    jest.spyOn(Date, "now").mockImplementation(() => now);
    stored = {
        baseUrl: "https://example.test", token: "ehl_secret", savedVariablesPath: "x.lua",
        extraRoots: [], excludedSessions: [], uploadLog: {}, guildBankUploads: {}, guildBankDoneReported: {},
        pollSeconds: 15,
    };
    config.load.mockImplementation(() => ({ ...stored }));
    config.save.mockImplementation((c) => { stored = { ...c }; return { ...stored }; });
    config.missing.mockReturnValue([]);
    wowPaths.discover.mockReturnValue([]);
    fs.existsSync.mockReturnValue(true);
    fs.statSync.mockReturnValue({ mtimeMs: 1 });
    uploader.readEnvelope.mockReturnValue({
        sessions: [{ sessionId: "s1", startedAt: 1, endedAt: 2, instance: "SSC", items: [{ source: "gargul" }] }],
    });
    uploader.uploadFile.mockResolvedValue({ sessions: 1, skipped: 0, results: [{ sessionId: "s1", status: "pending", added: 1 }] });
    uploader.readGuildBank.mockReturnValue(null);
    council.syncCouncil.mockResolvedValue(null);
    handouts.syncHandouts.mockResolvedValue(null);
    handouts.readGuildBankDone.mockReturnValue([]);
    events.syncEvents.mockResolvedValue(RESULT);
});

afterEach(() => {
    jest.restoreAllMocks();
});

describe("refreshEvents", () => {
    it("übernimmt das Ergebnis in den Zustand und protokolliert es einmal", async () => {
        const runner = createRunner();
        const result = await runner.refreshEvents({ force: true });

        expect(result).toBe(RESULT);
        expect(events.syncEvents).toHaveBeenCalledWith(expect.objectContaining({ token: "ehl_secret" }));
        expect(runner.state.events).toMatchObject({
            fetching: false, generatedAt: 1792000000, events: 2, files: RESULT.files,
            lastError: null, unsupported: false, changedAt: now,
        });
        expect(runner.state.events.lastFetch).toBe(now);

        now += 1000;
        await runner.refreshEvents({ force: true });
        expect(events.syncEvents).toHaveBeenCalledTimes(2);
        // same content: neither a new log line nor a new changedAt
        expect(runner.state.events.changedAt).toBe(now - 1000);
        expect(runner.state.log.filter((e) => /Events: 2 kommende in 1 Addon-Ordner/.test(e.text))).toHaveLength(1);
    });

    it("gibt der Kachel Titel, Start, Spielversion und Absage jedes Events mit", async () => {
        events.syncEvents.mockResolvedValueOnce({
            ...RESULT,
            payload: {
                ...RESULT.payload,
                events: [
                    { id: "rh-1", title: "Hyjal 20er", startTime: 1792100000, gameVersion: "tbc", cancelled: false, leader: "X", signups: 12 },
                    { id: "rh-2", title: "Kara", startTime: 1792200000, gameVersion: "", cancelled: true },
                ],
            },
        });
        const runner = createRunner();
        expect(runner.state.events.list).toEqual([]);
        await runner.refreshEvents({ force: true });
        expect(runner.state.events.list).toEqual([
            { id: "rh-1", title: "Hyjal 20er", startTime: 1792100000, gameVersion: "tbc", cancelled: false },
            { id: "rh-2", title: "Kara", startTime: 1792200000, gameVersion: "", cancelled: true },
        ]);
    });

    it("überspringt einen Server ohne Route (404) still", async () => {
        events.syncEvents.mockRejectedValue(new events.EventsError("alt", { status: 404 }));
        const runner = createRunner();
        await expect(runner.refreshEvents({ force: true })).resolves.toBeNull();
        expect(runner.state.events).toMatchObject({ unsupported: true, lastError: null, fetching: false, list: [] });
        expect(runner.state.log.some((e) => /Events/.test(e.text))).toBe(false);
    });

    it("wirft nie, merkt sich den Fehler und protokolliert ihn nur einmal", async () => {
        events.syncEvents.mockRejectedValue(new Error("Server weg"));
        const runner = createRunner();
        await expect(runner.refreshEvents()).resolves.toBeNull();
        now += EVENTS_MIN_GAP_MS + 1;
        await expect(runner.refreshEvents()).resolves.toBeNull();
        expect(events.syncEvents).toHaveBeenCalledTimes(2);
        expect(runner.state.events.lastError).toMatchObject({ message: "Server weg" });
        expect(runner.state.log.filter((e) => e.level === "error" && /Events: Server weg/.test(e.text)))
            .toHaveLength(1);
    });

    it("fragt ohne Einrichtung nicht", async () => {
        config.missing.mockReturnValue(["token"]);
        const runner = createRunner();
        await expect(runner.refreshEvents()).resolves.toBeNull();
        expect(events.syncEvents).not.toHaveBeenCalled();
        expect(runner.state.events.lastError).toBeNull();
    });

    it("lässt automatische Anlässe binnen einer Minute zusammenfallen", async () => {
        const runner = createRunner();
        await runner.refreshEvents();
        await runner.refreshEvents();
        expect(events.syncEvents).toHaveBeenCalledTimes(1);
        now += EVENTS_MIN_GAP_MS + 1;
        await runner.refreshEvents();
        expect(events.syncEvents).toHaveBeenCalledTimes(2);
    });

    it("warnt, wenn kein Addon-Ordner gefunden wurde", async () => {
        events.syncEvents.mockResolvedValueOnce({ ...RESULT, dirs: [], files: [] });
        const runner = createRunner();
        await runner.refreshEvents({ force: true });
        expect(runner.state.log.some((e) => e.level === "warn" && /kein installierter/.test(e.text))).toBe(true);
        expect(runner.state.events.changedAt).toBe(0);
    });
});

describe("Events im laufenden Betrieb", () => {
    it("holt beim Start und danach alle 15 Minuten, nach stop nicht mehr", async () => {
        Date.now.mockRestore();
        jest.useFakeTimers({ doNotFake: ["setImmediate", "nextTick"] });
        const runner = createRunner();
        try {
            runner.start();
            await jest.advanceTimersByTimeAsync(10);
            expect(events.syncEvents).toHaveBeenCalledTimes(1);
            await jest.advanceTimersByTimeAsync(EVENTS_INTERVAL_MS);
            expect(events.syncEvents).toHaveBeenCalledTimes(2);
            runner.stop();
            await jest.advanceTimersByTimeAsync(EVENTS_INTERVAL_MS * 3);
            expect(events.syncEvents).toHaveBeenCalledTimes(2);
        } finally {
            runner.stop();
            jest.useRealTimers();
        }
    });

    it("ein scheiternder Abruf hält den Upload nicht an", async () => {
        events.syncEvents.mockRejectedValue(new Error("kaputt"));
        const runner = createRunner();
        await runner.tick();
        await flush();
        expect(uploader.uploadFile).toHaveBeenCalledTimes(1);
        expect(runner.state.lastError).toBeNull();
        expect(runner.state.events.lastError).toMatchObject({ message: "kaputt" });
    });

    it("holt nach neuem Token sofort", async () => {
        const runner = createRunner();
        await runner.refreshEvents();
        stored.token = "ehl_new";
        runner.reload();
        await flush();
        runner.stop();
        expect(events.syncEvents).toHaveBeenCalledTimes(2);
    });
});
