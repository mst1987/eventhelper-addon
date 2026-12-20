"use strict";

/**
 * Die Gegenrichtung: Loot-Council-Daten vom Server ins Spiel.
 *
 * Bis hierher floss nur Loot vom Spiel zum Server. Die Council-Seite des
 * EventHelper rechnet daraus pro Raider einen Bedarf (wie lange kein Loot, wie
 * viel Anteil, wie viel BiS fehlt) — und genau das will der Raidleiter beim
 * Verteilen im Spiel sehen, nicht in einem Browser daneben.
 *
 * Ein Addon kann nichts aus dem Netz holen und keine Dateien lesen ausser den
 * eigenen. Was es aber tut: beim Laden jede .lua-Datei ausführen, die in seiner
 * .toc steht. Das Sync-Tool schreibt die Daten deshalb als Lua-Datei
 * (`CouncilData.lua`) direkt in den Addon-Ordner — nach dem nächsten /reload
 * sind sie im Spiel da. Die Datei liegt im Repo als leerer Platzhalter und wird
 * hier überschrieben.
 *
 * Das Format `eventhelper-council` ist mit dem Server (Repo
 * d:/programming/eventhelper, Route GET /api/ingest/council, docs/loot-import.md)
 * abgestimmt. Version 4 (`?v=4`, ab 1.19.0) gliedert die Kategorien von
 * Version 3 nach Discord-Server und Spielversion; die Datei bleibt Version 3
 * (Kategorien mit guildId/gameVersion plus `servers`), je Addon-Ordner nur mit
 * den Kategorien seiner Spielversion. Version 3 (`?v=3`, ab 1.14.0) ist Version 2 mit allen fünf
 * Rollen, Roster-Status, Loot-Punkten, Zugehörigkeit und je Kategorie ihrer
 * Gewichtung samt Item-Klassen. Version 2 (`?v=2`) liefert jede Raid-Kategorie,
 * deren Lootsystem Loot-Council ist, mit den Filtern der Webseite
 * (`categories: [...]`). Version 1 (eine Kategorie, Filter vom Sync-Tool)
 * sprechen ältere Server noch. Ältere Antworten werden hier in die Form von
 * Version 3 gebracht (fehlende Raider-Felder mit Vorgaben, `fromVersion` sagt
 * woher; eine Kategorie ohne `weights` rechnet das Addon wie bisher), damit
 * das Addon nur eine Form kennen muss. Ändert sich das Format, wächst die
 * Version auf beiden Seiten mit; eine höhere lehnt dieses Tool ab, statt sie
 * halb zu schreiben.
 */
const fs = require("fs");
const path = require("path");
const wowPaths = require("./wowPaths");
const { getJson, UploadError, SYNC_VERSION } = require("./uploader");

const COUNCIL_FORMAT = "eventhelper-council";
const COUNCIL_VERSION = 3;
// The highest version the server may answer with (4 = grouped by server and
// game version). The file keeps version 3 plus `servers`, see normalizeCouncilV4().
const COUNCIL_SERVER_VERSION = 4;
const COUNCIL_FILE = "CouncilData.lua";
// Die globale Variable, die das Addon liest (Council.lua).
const COUNCIL_GLOBAL = "EventHelperSync_Council";

class CouncilError extends Error {
    constructor(message) {
        super(message);
        this.name = "CouncilError";
    }
}

// ---------------------------------------------------------------------------
// Latin-1
// ---------------------------------------------------------------------------

// Die Spielschrift kennt nur Latin-1: alles darüber erscheint im Spiel als
// Kästchen. Typografische Zeichen, die in Namen und Notizen gern vorkommen,
// bekommen eine lesbare ASCII-Entsprechung, der Rest wird zu "?".
const ASCII_REPLACEMENTS = {
    "\u2010": "-", "\u2011": "-", "\u2012": "-", "\u2013": "-", "\u2014": "-", "\u2015": "-", "\u2212": "-",
    "\u2026": "...",
    "\u201C": '"', "\u201D": '"', "\u201E": '"', "\u201F": '"', "\u2033": '"',
    "\u2018": "'", "\u2019": "'", "\u201A": "'", "\u201B": "'", "\u2032": "'",
    "\u2039": "<", "\u203A": ">",
    "\u2192": "->", "\u21D2": "=>", "\u2190": "<-", "\u21D0": "<=", "\u2194": "<->",
    "\u2264": "<=", "\u2265": ">=", "\u2260": "!=",
    "\u2022": "*", "\u2023": "*", "\u2043": "-",
    "\u2122": "TM", "\u20AC": "EUR",
    "\u2713": "v", "\u2714": "v", "\u2715": "x", "\u2716": "x", "\u2717": "x",
    "\u2002": " ", "\u2003": " ", "\u2007": " ", "\u2008": " ", "\u2009": " ", "\u200A": " ", "\u202F": " ",
    "\u200B": "", "\u200C": "", "\u200D": "", "\u2060": "", "\uFEFF": "",
};

/**
 * Einen String so umschreiben, dass ihn die Spielschrift darstellen kann.
 * Latin-1-Zeichen wie ä, ö, ü, ß, é bleiben erhalten (die Datei wird als UTF-8
 * geschrieben, und so liest WoW sie auch).
 */
function toLatin1(value) {
    const text = String(value).normalize("NFC");
    let out = "";
    // for…of läuft über Codepoints, ein Emoji wird so zu genau einem "?".
    for (const ch of text) {
        const replacement = ASCII_REPLACEMENTS[ch];
        if (replacement !== undefined) {
            out += replacement;
            continue;
        }
        const code = ch.codePointAt(0);
        // 0x80–0x9F sind Steuerzeichen (C1), nichts Darstellbares.
        if (code > 0xff || (code >= 0x80 && code <= 0x9f)) out += "?";
        else out += ch;
    }
    return out;
}

// ---------------------------------------------------------------------------
// Lua-Serialisierung
// ---------------------------------------------------------------------------

const LUA_KEYWORDS = new Set([
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in",
    "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
]);

const isIdentifier = (key) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(key) && !LUA_KEYWORDS.has(key);

/** Ein Lua-String-Literal in doppelten Anführungszeichen. */
function luaString(value) {
    let out = '"';
    for (const ch of toLatin1(value)) {
        const code = ch.codePointAt(0);
        if (ch === "\\") out += "\\\\";
        else if (ch === '"') out += '\\"';
        else if (ch === "\n") out += "\\n";
        else if (ch === "\r") out += "\\r";
        else if (ch === "\t") out += "\\t";
        // Übrige Steuerzeichen dezimal und immer dreistellig: Lua liest bis zu
        // drei Ziffern, ein "\1" vor einer "2" würde sonst zu "\12".
        else if (code < 0x20 || code === 0x7f) out += `\\${String(code).padStart(3, "0")}`;
        else out += ch;
    }
    return `${out}"`;
}

function luaNumber(value) {
    // Lua 5.1 kennt kein Literal für inf/nan; im Format kommen sie nicht vor.
    if (!Number.isFinite(value)) return "0";
    return String(value);
}

const isPrimitive = (v) => v === null || v === undefined || typeof v !== "object";

/**
 * Einen JSON-Wert als Lua-Ausdruck. Arrays werden Lua-Sequenzen (1-basiert,
 * ohne Schlüssel), Objekte Tabellen mit `name = …` bzw. `["schlüssel"] = …`.
 * Arrays aus lauter einfachen Werten (z.B. Item-IDs) stehen in einer Zeile,
 * alles andere eingerückt — die Datei soll sich zur Not lesen lassen.
 */
function toLua(value, indent = "") {
    if (value === null || value === undefined) return "nil";
    if (typeof value === "boolean") return value ? "true" : "false";
    if (typeof value === "number") return luaNumber(value);
    if (typeof value === "string") return luaString(value);
    if (typeof value !== "object") return "nil";

    const inner = `${indent}  `;
    if (Array.isArray(value)) {
        if (!value.length) return "{}";
        if (value.every(isPrimitive)) return `{ ${value.map((v) => toLua(v)).join(", ")} }`;
        return `{\n${value.map((v) => `${inner}${toLua(v, inner)},`).join("\n")}\n${indent}}`;
    }

    const entries = Object.entries(value).filter(([, v]) => v !== undefined && v !== null);
    if (!entries.length) return "{}";
    const lines = entries.map(([key, v]) => {
        const k = isIdentifier(key) ? key : `[${luaString(key)}]`;
        return `${inner}${k} = ${toLua(v, inner)},`;
    });
    return `{\n${lines.join("\n")}\n${indent}}`;
}

/** Der komplette Inhalt von CouncilData.lua. */
function buildCouncilFile(payload, { syncVersion = SYNC_VERSION, now = new Date() } = {}) {
    return `-- Generated by EventHelper Sync ${syncVersion} at ${now.toISOString()}. Do not edit; it is overwritten.\n`
        + `${COUNCIL_GLOBAL} = ${toLua(payload)}\n`;
}

// ---------------------------------------------------------------------------
// Holen und prüfen
// ---------------------------------------------------------------------------

/**
 * Prüfen, ob der Server das liefert, was das Addon versteht: Version 1 (eine
 * Raider-Liste) oder Version 2/3 (eine Liste von Kategorien mit je einer
 * Raider-Liste).
 * @returns {object} der Payload selbst
 */
function validateCouncil(payload) {
    if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
        throw new CouncilError("Der Server hat keine Council-Daten geliefert.");
    }
    if (payload.format !== COUNCIL_FORMAT) {
        throw new CouncilError(`Unerwartetes Format "${payload.format}" statt "${COUNCIL_FORMAT}".`);
    }
    const version = payload.version;
    if (typeof version !== "number" || !Number.isInteger(version) || version < 1) {
        throw new CouncilError(`Ungültige Version der Council-Daten: ${JSON.stringify(version)}.`);
    }
    if (version > COUNCIL_SERVER_VERSION) {
        throw new CouncilError(
            `Die Council-Daten haben Version ${version}, dieses Sync-Tool kennt nur Version ${COUNCIL_SERVER_VERSION}. `
            + "Bitte EventHelper Sync aktualisieren.",
        );
    }
    if (version === 1) {
        if (!Array.isArray(payload.raiders)) {
            throw new CouncilError("Die Council-Daten enthalten keine Raider-Liste.");
        }
        return payload;
    }
    if (version === 4) {
        if (!Array.isArray(payload.servers)) {
            throw new CouncilError("Die Council-Daten enthalten keine Server-Liste.");
        }
        for (const server of payload.servers) {
            if (!isPlainObject(server) || !Array.isArray(server.versions)) {
                throw new CouncilError("Ein Server der Council-Daten hat keine Versionen-Liste.");
            }
            for (const v of server.versions) {
                if (!isPlainObject(v) || !Array.isArray(v.categories)) {
                    throw new CouncilError("Eine Version der Council-Daten hat keine Kategorien-Liste.");
                }
                validateCategories(v.categories);
            }
        }
        return payload;
    }
    if (!Array.isArray(payload.categories)) {
        throw new CouncilError("Die Council-Daten enthalten keine Kategorien-Liste.");
    }
    validateCategories(payload.categories);
    return payload;
}

/** Jede Kategorie mit Raider-Liste, die Gewichtung (Version 3) als Tabellen. */
function validateCategories(categories) {
    for (const category of categories) {
        if (!category || typeof category !== "object" || !Array.isArray(category.raiders)) {
            throw new CouncilError("Eine Kategorie der Council-Daten hat keine Raider-Liste.");
        }
        // Version 3: die Gewichtung der Kategorie, wenn da, als Tabellen.
        for (const key of ["weights", "itemWeights", "itemClasses"]) {
            if (category[key] !== undefined && category[key] !== null && !isPlainObject(category[key])) {
                throw new CouncilError(`Eine Kategorie der Council-Daten hat ein kaputtes Feld "${key}".`);
            }
        }
    }
}

const isPlainObject = (v) => !!v && typeof v === "object" && !Array.isArray(v);
const finite = (v) => typeof v === "number" && Number.isFinite(v);
const num = (v) => (finite(Number(v)) ? Number(v) : 0);

// Die Klassen, die itemWeights.js des Servers kennt (ohne "override", das
// steht als eigene Liste in itemWeights.overrides).
const ITEM_CLASSES = ["trinket", "bisWeapon", "weapon", "set", "normal", "frequent"];
const ROSTER_STATUS = new Set(["core", "trial", "bench"]);
// Der Deckel der Wartezeit in Tagen (DROUGHT_DAYS des Servers).
const DROUGHT_DAYS = 30;

/**
 * Ein Raider in der Form von Version 3. Was eine ältere Antwort nicht hat,
 * bekommt den Wert, der dasselbe bedeutet: kein Status, Punkte = Items,
 * keine Zugehörigkeit, Wartezeit = Tage seit dem letzten Item (gedeckelt).
 * `droughtBase` gibt es nur vom Server (Version 3).
 */
function raiderV3(raider) {
    if (!isPlainObject(raider)) return raider;
    const parts = isPlainObject(raider.parts) ? raider.parts : {};
    const days = finite(raider.daysSinceLoot) ? raider.daysSinceLoot : -1;
    return {
        ...raider,
        parts: { ...parts, tenure: num(parts.tenure) },
        status: ROSTER_STATUS.has(raider.status) ? raider.status : "",
        lootPoints: finite(raider.lootPoints) ? raider.lootPoints : num(raider.lootCount),
        droughtDays: finite(raider.droughtDays) ? raider.droughtDays : (days < 0 ? DROUGHT_DAYS : Math.min(DROUGHT_DAYS, days)),
        joinedAt: num(raider.joinedAt),
        tenureDays: num(raider.tenureDays),
        bisWeapons: Array.isArray(raider.bisWeapons) ? raider.bisWeapons.map(Number).filter((n) => n > 0) : [],
    };
}

/** itemWeights einer Kategorie: Zahlen je bekannter Klasse, Ausnahmen je Item-ID. */
function itemWeightsV3(raw) {
    if (!isPlainObject(raw)) return undefined;
    const classes = {};
    for (const id of ITEM_CLASSES) {
        if (isPlainObject(raw.classes) && finite(raw.classes[id])) classes[id] = raw.classes[id];
    }
    const overrides = {};
    for (const [id, weight] of Object.entries(isPlainObject(raw.overrides) ? raw.overrides : {})) {
        if (Number(id) > 0 && finite(weight)) overrides[String(Number(id))] = weight;
    }
    return { classes, overrides };
}

/** itemClasses einer Kategorie: nur Item-IDs mit einer bekannten Klasse. */
function itemClassesV3(raw) {
    if (!isPlainObject(raw)) return undefined;
    const out = {};
    for (const [id, cls] of Object.entries(raw)) {
        if (Number(id) > 0 && ITEM_CLASSES.includes(cls)) out[String(Number(id))] = cls;
    }
    return out;
}

// Bildzeichen (Emoji samt Hautton, Variantenwähler, Verbinder) — in Namen von
// Kategorien beliebt, im Spiel aber nur Kästchen bzw. "?".
const PICTOGRAPHS = /\p{Extended_Pictographic}|\p{Emoji_Modifier}|\p{Regional_Indicator}|\u{FE0E}|\u{FE0F}|\u{200D}|\u{20E3}/gu;

/**
 * Der Name einer Kategorie, so wie das Spiel ihn zeigen kann: ohne Emoji und
 * Zeichen ausserhalb Latin-1 (statt eines "?"), ohne Trenner am Anfang und
 * Ende ("🔥 | SSC" -> "SSC"), Leerraum zusammengezogen. Bleibt nichts übrig:
 * "Kategorie <id>".
 */
function cleanCategoryName(name, id = "") {
    return cleanGameText(name) || `Kategorie ${id}`.trim();
}

/** Wie cleanCategoryName, aber ohne Ersatznamen: bleibt nichts übrig, "". */
function cleanGameText(name) {
    let text = String(name ?? "").normalize("NFC").replace(PICTOGRAPHS, "");
    // Was toLatin1() zu "?" machen würde, fällt hier ganz weg.
    text = [...text].filter((ch) => ASCII_REPLACEMENTS[ch] !== undefined || ch.codePointAt(0) <= 0xff).join("");
    text = toLatin1(text)
        .replace(/\s+/g, " ")
        .replace(/^[\s\-|·:/,;*~_.]+/, "")
        .replace(/[\s\-|·:/,;*~_]+$/, "")
        .trim();
    return text;
}

/**
 * Eine Antwort von Version 1 (ältere Server) in die Form von Version 2/3: eine
 * einzige Kategorie mit dem Filter, den das Sync-Tool mitgeschickt hat.
 */
function wrapV1(payload) {
    const filter = payload.filter && typeof payload.filter === "object" ? payload.filter : {};
    const id = filter.category !== undefined && filter.category !== null ? String(filter.category) : "";
    return {
        format: COUNCIL_FORMAT,
        version: COUNCIL_VERSION,
        generatedAt: payload.generatedAt,
        weights: payload.weights,
        fromVersion: 1,
        categories: [{
            id,
            name: filter.categoryName || "Alle Raids",
            lootSystem: "lootcouncil",
            filter: {
                role: filter.role || "",
                tiers: [],
                contents: [],
                bisTier: filter.bisTier || "",
                bisTierDerived: !!filter.bisTierDerived,
                version: "",
            },
            instances: [],
            avgLootCount: payload.avgLootCount,
            raiders: payload.raiders,
        }],
    };
}

/**
 * Version 2 oder 3 (oder eine verpackte 1) für die Datei aufbereiten: immer
 * Version 3, Namen spielfest, id als String, fehlende Raider-Felder mit
 * Vorgaben (raiderV3). `fromVersion` sagt, woher eine ältere Antwort kam; die
 * Gewichtung je Kategorie (weights, itemWeights, itemClasses) gibt es nur von
 * Version 3 — fehlt sie, rechnet das Addon wie bisher.
 */
function normalizeCouncil(payload) {
    const fromVersion = payload.fromVersion || (payload.version < COUNCIL_VERSION ? payload.version : undefined);
    const out = {
        ...payload,
        version: COUNCIL_VERSION,
        categories: payload.categories.map((category) => {
            const id = category.id !== undefined && category.id !== null ? String(category.id) : "";
            const next = {
                ...category,
                id,
                name: cleanCategoryName(category.name, id),
                raiders: category.raiders.map(raiderV3),
            };
            if (isPlainObject(category.weights)) next.weights = category.weights;
            else delete next.weights;
            const itemWeights = itemWeightsV3(category.itemWeights);
            if (itemWeights) next.itemWeights = itemWeights;
            else delete next.itemWeights;
            const itemClasses = itemClassesV3(category.itemClasses);
            if (itemClasses) next.itemClasses = itemClasses;
            else delete next.itemClasses;
            return next;
        }),
    };
    if (fromVersion) out.fromVersion = fromVersion;
    else delete out.fromVersion;
    return out;
}

const str = (v) => (v === undefined || v === null ? "" : String(v));

/**
 * Version 4 (nach Server und Spielversion gegliedert) als Datei in Version 3,
 * damit auch ein älteres Addon sie liest: `categories` ist die flache Liste
 * aller Kategorien, jede zusätzlich mit `guildId` und `gameVersion`; daneben
 * `servers` mit den Köpfen (Name, Versionen samt Realm und WoW-Gilden) — damit
 * wählt das Addon den Server nach Gilde und Realm (Council.lua) und zeigt nur
 * dessen Kategorien.
 */
function normalizeCouncilV4(payload) {
    const categories = [];
    const servers = payload.servers.map((server) => {
        const guildId = str(server.guildId);
        return {
            guildId,
            name: cleanGameText(server.name),
            label: cleanGameText(server.label),
            versions: server.versions.map((v) => {
                const id = str(v.id);
                for (const category of v.categories) categories.push({ ...category, guildId, gameVersion: id });
                return {
                    id,
                    short: str(v.short) || id,
                    realm: str(v.realm),
                    guilds: (Array.isArray(v.guilds) ? v.guilds : []).filter(isPlainObject)
                        .map((g) => ({ name: str(g.name), realm: str(g.realm), region: str(g.region) })),
                };
            }),
        };
    });
    const out = normalizeCouncil({
        format: COUNCIL_FORMAT,
        version: COUNCIL_VERSION,
        generatedAt: payload.generatedAt,
        weights: payload.weights,
        categories,
    });
    out.servers = servers;
    return out;
}

/**
 * Die Datei für einen Addon-Ordner einer Spielversion: nur deren Kategorien
 * und Server-Versionen (strenge Trennung der Versionen). Ohne `servers` (eine
 * Antwort älter als Version 4) oder bei unbekannter Version bleibt alles drin.
 * @param {object} payload  aus loadCouncil()
 * @param {string} gameVersion  tbc/classic/forever oder ""
 */
function councilForVersion(payload, gameVersion) {
    if (!payload || !Array.isArray(payload.servers) || !gameVersion) return payload;
    return {
        ...payload,
        categories: payload.categories.filter((c) => c.gameVersion === gameVersion),
        servers: payload.servers
            .map((server) => ({ ...server, versions: server.versions.filter((v) => v.id === gameVersion) }))
            .filter((server) => server.versions.length),
    };
}

/**
 * Den Payload vom Server holen (noch ungeprüft).
 * @param {{ v?: number, v2?: boolean, category?: string, role?: string }} [options]
 *   v: alle Loot-Council-Kategorien in dieser Version (3 oder 2; `v2: true`
 *   heisst 2), sonst die alte Anfrage (Version 1) mit Kategorie und Rolle.
 */
async function fetchCouncil(config, { v = 0, v2 = false, category = "", role = "" } = {}) {
    const params = new URLSearchParams();
    const version = v || (v2 ? 2 : 0);
    if (version) {
        params.set("v", String(version));
    } else {
        if (category) params.set("category", String(category));
        if (role) params.set("role", String(role));
    }
    const query = params.toString();
    try {
        return await getJson(config, `/api/ingest/council${query ? `?${query}` : ""}`);
    } catch (e) {
        // Ein EventHelper ohne diese Route antwortet 404 — das ist kein
        // Verbindungsproblem, sondern ein zu alter Server.
        if (e instanceof UploadError && e.status === 404) {
            const err = new CouncilError("Der Server kennt noch keine Council-Daten (HTTP 404) — ist der EventHelper aktuell?");
            err.status = 404;
            throw err;
        }
        throw e;
    }
}

/** fetchCouncil + validateCouncil; ein 404 (zu alter Server) ergibt null. */
async function fetchValid(config, options) {
    try {
        return validateCouncil(await fetchCouncil(config, options));
    } catch (e) {
        if (e instanceof CouncilError && e.status === 404) return null;
        throw e;
    }
}

/**
 * Die Council-Daten in der Form von Version 3 holen. Erst `?v=4` (nach Server
 * und Spielversion gegliedert, normalizeCouncilV4), dann `?v=3`; ein Server
 * ohne Version 3 antwortet darauf mit Version 1 (er kennt den Wert nicht) oder
 * 404 — dann `?v=2`, verpackt als Version 3 ohne Gewichtung. Kennt er auch
 * die nicht: die alte Anfrage mit Kategorie und Rolle aus der Konfiguration,
 * verpackt als eine Kategorie.
 * @returns {Promise<object>} geprüft, Version 3
 */
async function loadCouncil(config) {
    const grouped = await fetchValid(config, { v: 4 });
    if (grouped && grouped.version === 4) return normalizeCouncilV4(grouped);
    if (grouped && grouped.version >= 2) return normalizeCouncil(grouped);
    const first = await fetchValid(config, { v: 3 });
    if (first && first.version >= 2) return normalizeCouncil(first);
    const second = await fetchValid(config, { v: 2 });
    if (second && second.version >= 2) return normalizeCouncil(second);

    const category = config.councilCategory || "";
    const role = config.councilRole || "";
    const answer = second || first;
    // Ohne gespeicherte Kategorie/Rolle ist die Antwort schon die richtige.
    const v1 = answer && !category && !role
        ? answer
        : validateCouncil(await fetchCouncil(config, { category, role }));
    if (v1.version >= 2) return normalizeCouncil(v1);
    return normalizeCouncil(wrapV1(v1));
}

/** Wie viele verschiedene Raider in allen Kategorien zusammen stehen. */
function countRaiders(payload) {
    const seen = new Set();
    for (const category of payload.categories || []) {
        for (const raider of category.raiders || []) {
            if (!raider || typeof raider !== "object") continue;
            seen.add(String(raider.key || raider.character || "").toLowerCase());
        }
    }
    return seen.size;
}

/** Erst in eine Nachbardatei schreiben, dann umbenennen: WoW (oder ein
 * Virenscanner) sieht nie eine halb geschriebene Datei. */
function writeAtomic(file, text) {
    const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
    try {
        fs.writeFileSync(tmp, text, "utf8");
        fs.renameSync(tmp, file);
    } catch (e) {
        try {
            fs.rmSync(tmp, { force: true });
        } catch {
            // Aufräumen ist nur Kür
        }
        throw e;
    }
}

/**
 * Holen, prüfen und in jeden installierten Addon-Ordner schreiben.
 * @param {object} config  wie aus lib/config.js
 * @param {{ now?: Date, roots?: string[] }} [options]  roots nur für Tests
 * @returns {Promise<{ payload: object, categories: number, raiders: number, dirs: object[], files: string[],
 *   errors: string[] }>}  payload immer in der Form von Version 2; raiders = verschiedene Raider
 */
async function syncCouncil(config, { now = new Date(), roots } = {}) {
    const payload = await loadCouncil(config);
    // Je Addon-Ordner nur die Kategorien seiner Spielversion (Version 4).
    const text = ({ flavor }) => buildCouncilFile(councilForVersion(payload, wowPaths.versionOfFlavor(flavor)), { now });
    const { dirs, files, errors } = writeToAddonDirs(config, COUNCIL_FILE, text, { roots });
    return {
        payload, categories: payload.categories.length, raiders: countRaiders(payload), dirs, files, errors,
    };
}

/**
 * Eine Datei in jeden installierten Addon-Ordner schreiben (atomar, siehe
 * writeAtomic). Ein fehlender Addon-Ordner wird nie angelegt; ein Ordner, in
 * den sich nicht schreiben lässt, landet in `errors` und hält die übrigen
 * nicht auf. Gemeinsam für CouncilData.lua und GuildBankData.lua
 * (lib/guildbankHandouts.js).
 * @param {object} config  wie aus lib/config.js
 * @param {string} fileName  z.B. "CouncilData.lua"
 * @param {string|function({ flavor: string, dir: string }): string} text  der ganze Inhalt, oder eine
 *   Funktion, die ihn je Addon-Ordner liefert (Council-Daten je Spielversion)
 * @param {{ roots?: string[] }} [options]  roots nur für Tests
 * @returns {{ dirs: object[], files: string[], errors: string[] }}
 */
function writeToAddonDirs(config, fileName, text, { roots } = {}) {
    const dirs = wowPaths.findAddonDirs(config.extraRoots, {
        savedVariablesPath: config.savedVariablesPath || "",
        roots,
    });
    const files = [];
    const errors = [];
    for (const entry of dirs) {
        const file = path.join(entry.dir, fileName);
        try {
            writeAtomic(file, typeof text === "function" ? text(entry) : text);
            files.push(file);
        } catch (e) {
            errors.push(`${file}: ${e.message}`);
        }
    }
    return { dirs, files, errors };
}

module.exports = {
    syncCouncil, fetchCouncil, loadCouncil, validateCouncil, wrapV1, normalizeCouncil, normalizeCouncilV4, councilForVersion,
    cleanCategoryName, cleanGameText, countRaiders, buildCouncilFile, toLua, luaString, toLatin1, writeAtomic, writeToAddonDirs, CouncilError,
    COUNCIL_FORMAT, COUNCIL_VERSION, COUNCIL_SERVER_VERSION, COUNCIL_FILE, COUNCIL_GLOBAL,
};
