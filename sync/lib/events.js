"use strict";

/**
 * Upcoming raid events: the EventHelper's events go into the game, where the
 * addon offers to put them into the in-game guild calendar (/ehs, page
 * "Events").
 *
 *   GET /api/ingest/events  ->  EventsData.lua in every installed addon folder
 *       (same way as CouncilData.lua, lib/council.js); in game after the next
 *       /reload.
 *
 * The format `eventhelper-events` (versions 1 and 2) is shared with the
 * server (pulsebot, GET /api/ingest/events). Version 2 only adds the optional
 * field `invites` per event: the setup chars the raid leader puts into the
 * calendar event ({ group, chars: [{ name, class }] }; only in the leader's
 * own list). A higher version is refused instead of half written, like the
 * council data. An EventHelper without the route
 * answers 404: the runner skips that quietly (an older server, nothing to fix
 * on this side).
 *
 * The server sends plain UTF-8 text; the game font only knows Latin-1, so
 * every text is cleaned here (dashes, ellipsis, quotes, emojis), and
 * generatedAt goes from the ISO string to unix seconds.
 */
const { getJson, UploadError, SYNC_VERSION } = require("./uploader");
const { toLua, writeToAddonDirs, cleanGameText, toLatin1 } = require("./council");

const EVENTS_FORMAT = "eventhelper-events";
// The highest version this tool reads. The file says 2 only when an event
// carries invites, so an older addon (reads only 1) still shows the events.
const EVENTS_VERSION = 2;
// Retail allows 100 invites per calendar event; more is never passed on.
const MAX_INVITES = 100;
const EVENTS_FILE = "EventsData.lua";
// The global the addon reads (Events.lua).
const EVENTS_GLOBAL = "EventHelperSync_Events";
const EVENTS_PATH = "/api/ingest/events";

class EventsError extends Error {
    constructor(message, { status } = {}) {
        super(message);
        this.name = "EventsError";
        this.status = status;
    }
}

/**
 * Unix seconds from a number (seconds, or milliseconds when clearly too big)
 * or an ISO string; null when neither.
 */
function toUnix(value) {
    if (typeof value === "number" && Number.isFinite(value) && value > 0) {
        // Milliseconds slipped through: 1e11 s is in the year 5138.
        return Math.floor(value > 1e11 ? value / 1000 : value);
    }
    if (typeof value === "string" && value.trim()) {
        if (/^\d+$/.test(value.trim())) return toUnix(Number(value.trim()));
        const ms = Date.parse(value);
        if (Number.isFinite(ms) && ms > 0) return Math.floor(ms / 1000);
    }
    return null;
}

/**
 * Check that the server sends what the addon understands.
 * @returns {object} the payload itself
 */
function validateEvents(payload) {
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
        throw new EventsError("Der Server hat keine Event-Liste geliefert.");
    }
    if (payload.format !== EVENTS_FORMAT) {
        throw new EventsError(`Unerwartetes Format "${payload.format}" statt "${EVENTS_FORMAT}".`);
    }
    const version = payload.version;
    if (typeof version !== "number" || !Number.isInteger(version) || version < 1) {
        throw new EventsError(`Ungültige Version der Event-Liste: ${JSON.stringify(version)}.`);
    }
    if (version > EVENTS_VERSION) {
        throw new EventsError(
            `Die Event-Liste hat Version ${version}, dieses Sync-Tool kennt nur Version ${EVENTS_VERSION}. `
            + "Bitte EventHelper Sync aktualisieren.",
        );
    }
    if (!Array.isArray(payload.events)) {
        throw new EventsError("Die Event-Liste enthält keine Events.");
    }
    return payload;
}

/**
 * A plain text the game font can show (Latin-1, no emojis). "|" starts an
 * escape sequence in the game (colours, links, textures): never pass one on.
 */
function gameText(value) {
    return cleanGameText(value == null ? "" : String(value).replace(/\|/g, " "));
}

/**
 * A character name for the calendar invite: "|" and control characters out,
 * spaces collapsed. Null when a character is beyond Latin-1 (it would come out
 * as "?" and never match in the game) or nothing is left.
 */
function inviteName(value) {
    if (typeof value !== "string") return null;
    // eslint-disable-next-line no-control-regex
    const text = value.normalize("NFC").replace(/[|\u0000-\u001f\u007f-\u009f]/g, " ").replace(/\s+/g, " ").trim();
    if (!text || [...text].some((ch) => ch.codePointAt(0) > 0xff)) return null;
    return text;
}

/**
 * The setup chars of an event (format version 2), or null when there are
 * none: group as plain text, chars in setup order with an upper-case class
 * token (or ""), no doubles, at most MAX_INVITES.
 */
function normalizeInvites(raw) {
    if (!raw || typeof raw !== "object" || !Array.isArray(raw.chars)) return null;
    const seen = new Set();
    const chars = [];
    for (const entry of raw.chars) {
        const name = inviteName(entry && entry.name);
        if (!name || seen.has(name.toLowerCase())) continue;
        seen.add(name.toLowerCase());
        const cls = typeof entry.class === "string" ? entry.class.trim().toUpperCase() : "";
        chars.push({ name, class: /^[A-Z]+$/.test(cls) ? cls : "" });
        if (chars.length >= MAX_INVITES) break;
    }
    if (!chars.length) return null;
    return { group: gameText(raw.group), chars };
}

/**
 * One event as the addon reads it, or null when it has no id or no start
 * time (nothing the calendar could take).
 */
function normalizeEvent(raw) {
    if (!raw || typeof raw !== "object") return null;
    const id = typeof raw.id === "number" ? String(raw.id) : raw.id;
    if (typeof id !== "string") return null;
    // The id ends up in the calendar marker "[EH <id>]": keep it plain, and
    // drop the event when nothing is left of it.
    const plainId = toLatin1(id.trim()).replace(/[\s\]|]/g, "");
    if (!plainId) return null;
    const startTime = toUnix(raw.startTime);
    if (!startTime) return null;
    const endTime = toUnix(raw.endTime);
    const signups = Number(raw.signups);
    return {
        id: plainId,
        title: gameText(raw.title),
        startTime,
        // null is left out by toLua, so the addon sees nil.
        endTime: endTime && endTime > startTime ? endTime : null,
        leader: gameText(raw.leader),
        signups: raw.signups === null || raw.signups === undefined || !Number.isFinite(signups)
            ? null : Math.max(0, Math.floor(signups)),
        cancelled: raw.cancelled === true,
        category: gameText(raw.category),
        server: gameText(raw.server),
        gameVersion: typeof raw.gameVersion === "string" ? raw.gameVersion.trim().toLowerCase() : "",
        url: typeof raw.url === "string" ? toLatin1(raw.url.trim()) : "",
        // null is left out by toLua: only the raid leader's events carry it.
        invites: normalizeInvites(raw.invites),
    };
}

/**
 * The payload as written into EventsData.lua: generatedAt in unix seconds,
 * the sync version, the events cleaned and sorted by start time.
 */
function normalizeEvents(payload, { syncVersion = SYNC_VERSION, now = new Date() } = {}) {
    const events = payload.events.map(normalizeEvent).filter(Boolean);
    events.sort((a, b) => a.startTime - b.startTime || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    return {
        format: EVENTS_FORMAT,
        version: events.some((e) => e.invites) ? 2 : 1,
        generatedAt: toUnix(payload.generatedAt) || Math.floor(now.getTime() / 1000),
        syncVersion,
        events,
    };
}

/**
 * The payload from the server (not yet checked). Version 2 (with `invites`)
 * comes only on request (`?v=2`); without it, and from an older server that
 * ignores the query, the answer stays version 1.
 */
async function fetchEvents(config) {
    try {
        return await getJson(config, `${EVENTS_PATH}?v=${EVENTS_VERSION}`);
    } catch (e) {
        // An EventHelper without this route answers 404: not a connection
        // problem, a server that is too old.
        if (e instanceof UploadError && e.status === 404) {
            throw new EventsError(
                "Der Server kennt noch keine Event-Liste (HTTP 404) - ist der EventHelper aktuell?",
                { status: 404 },
            );
        }
        throw e;
    }
}

/** The whole content of EventsData.lua. */
function buildEventsFile(data, { syncVersion = SYNC_VERSION, now = new Date() } = {}) {
    return `-- Generated by EventHelper Sync ${syncVersion} at ${now.toISOString()}. Do not edit; it is overwritten.\n`
        + `${EVENTS_GLOBAL} = ${toLua(data)}\n`;
}

/**
 * Fetch, check and write into every installed addon folder.
 * @param {object} config  as from lib/config.js
 * @param {{ now?: Date, roots?: string[] }} [options]  roots for tests only
 * @returns {Promise<{ payload: object, events: number, dirs: object[], files: string[], errors: string[] }>}
 *   payload as written (normalized)
 */
async function syncEvents(config, { now = new Date(), roots } = {}) {
    const data = normalizeEvents(validateEvents(await fetchEvents(config)), { now });
    const text = buildEventsFile(data, { now });
    const { dirs, files, errors } = writeToAddonDirs(config, EVENTS_FILE, text, { roots });
    return { payload: data, events: data.events.length, dirs, files, errors };
}

module.exports = {
    syncEvents, fetchEvents, validateEvents, normalizeEvent, normalizeEvents, normalizeInvites, buildEventsFile,
    toUnix, EventsError, EVENTS_FORMAT, EVENTS_VERSION, MAX_INVITES, EVENTS_FILE, EVENTS_GLOBAL, EVENTS_PATH,
};
