"use strict";

/**
 * Die Oberfläche des Sync-Tools: ein kleiner HTTP-Server auf 127.0.0.1, den
 * appWindow.js als chromeloses Fenster öffnet (kein Adressbalken, keine Tabs —
 * sieht wie ein eigenständiges Programm aus, ist aber technisch weiter eine
 * Webseite).
 *
 * Warum so und nicht Electron oder ein natives GUI-Toolkit: das würde die .exe
 * vervielfachen (Electron: ~150-200 statt ~66 MB) und den SEA-Bau (Nodes
 * Single-Executable-Applications, siehe scripts/build-exe.js) zunichtemachen.
 * Edge/Chrome sind auf jedem Windows-Rechner schon da, und die Seite ist eine
 * einzige Zeichenkette, die beim Packen automatisch mitkommt.
 *
 * Abgesichert wird das Ganze auf drei Wegen, denn hier liegt ein Token, das auf
 * dem Gildenserver hochladen darf:
 *
 *   1. Es wird nur an 127.0.0.1 gebunden — von aussen ist nichts erreichbar.
 *   2. Jeder Aufruf braucht den Schlüssel, der beim Start neu ausgewürfelt und
 *      nur in die geöffnete Adresse geschrieben wird. Eine fremde Webseite, die
 *      im Hintergrund auf localhost schiesst, kennt ihn nicht.
 *   3. Das Token selbst verlässt den Server nie — die Seite bekommt nur die
 *      letzten vier Zeichen zu sehen und kann ein neues setzen.
 */
const http = require("http");
const crypto = require("crypto");
const { execFile } = require("child_process");
const config = require("./config");
const wowPaths = require("./wowPaths");
const { fetchRaidStatus } = require("./uploader");
const { PAGE } = require("./webui-page");

const HOST = "127.0.0.1";
// Frei gewählter Port oberhalb der üblichen Entwicklungsports. Ist er belegt,
// wird der nächste genommen (siehe listen()).
const DEFAULT_PORT = 8730;
const PORT_TRIES = 20;
// How long the list of installed addon folders in /api/state is reused.
const ADDON_DIRS_TTL_MS = 15 * 1000;

function json(res, status, body) {
    const text = JSON.stringify(body);
    res.writeHead(status, {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "no-store",
        // Die Antworten sind für diese eine Seite bestimmt, für sonst niemanden.
        "X-Content-Type-Options": "nosniff",
    });
    res.end(text);
}

function readBody(req) {
    return new Promise((resolve) => {
        let data = "";
        req.on("data", (chunk) => {
            data += chunk;
            if (data.length > 1e5) req.destroy();
        });
        req.on("end", () => {
            try {
                resolve(JSON.parse(data || "{}"));
            } catch {
                resolve({});
            }
        });
        req.on("error", () => resolve({}));
    });
}

/** Was die Oberfläche über die Konfiguration erfahren darf — nie das Token. */
function safeConfig(cfg) {
    return {
        baseUrl: cfg.baseUrl || "",
        hasToken: !!cfg.token,
        tokenHint: cfg.token ? String(cfg.token).slice(-4) : "",
        savedVariablesPath: cfg.savedVariablesPath || "",
        pollSeconds: cfg.pollSeconds || 15,
        // Explicit module switches only; a module that is missing here is
        // "automatic" (state.levelHelper.enabled says what that came to).
        modules: { ...(cfg.modules || {}) },
    };
}

/**
 * @param {object} runner  aus createRunner()
 * @param {{ onQuit?: () => void, updater?: object }} [options]  onQuit: nach
 *   /api/quit aufgerufen (index.js reicht hier process.exit rein — hier drin
 *   nie direkt aufrufen, sonst würde ein Test, der den Server startet, den
 *   Testlauf mitbeenden). updater: aus lib/updater.js, für den Update-Hinweis.
 * @returns {{ start: () => Promise<string> , stop: () => void }}
 */
function createWebUI(runner, { onQuit, updater } = {}) {
    const key = crypto.randomBytes(16).toString("hex");
    let server = null;
    let url = "";

    const authorized = (req, parsed) => parsed.searchParams.get("key") === key;

    // The installed addon folders with their versions. The page asks every
    // 3 s; looking through every drive that often is not needed for a list
    // that changes when someone installs WoW or an addon update.
    let addonDirsCache = null;
    let addonDirsAt = 0;
    function addonDirs(toolVersion) {
        if (!addonDirsCache || Date.now() - addonDirsAt > ADDON_DIRS_TTL_MS) {
            try {
                addonDirsCache = wowPaths.describeAddonDirs(runner.config.extraRoots, {
                    savedVariablesPath: runner.config.savedVariablesPath || "",
                    toolVersion: toolVersion || "",
                }).map((d) => ({
                    flavor: d.flavor, label: d.label, dir: d.dir, version: d.version, outdated: d.outdated,
                }));
            } catch {
                addonDirsCache = [];
            }
            addonDirsAt = Date.now();
        }
        return addonDirsCache;
    }

    const server_ = http.createServer(async (req, res) => {
        const parsed = new URL(req.url, `http://${HOST}`);

        // Der Rumpf jeder POST-Anfrage wird gelesen, auch wenn der Endpunkt ihn
        // nicht braucht und auch wenn gleich abgewiesen wird: antwortet der
        // Server, bevor die Anfrage vollständig eingelesen ist, bricht Node die
        // Verbindung ab (ECONNRESET beim Aufrufer) — und eine abgewiesene
        // Anfrage soll als 403 ankommen, nicht als Verbindungsfehler.
        const body = req.method === "POST" ? await readBody(req) : {};

        if (!authorized(req, parsed)) {
            // Bewusst wortkarg: wer den Schlüssel nicht hat, erfährt auch nicht,
            // was es hier zu holen gäbe.
            json(res, 403, { error: "Ungültiger Schlüssel. Bitte das Fenster über die EventHelperSync.exe öffnen." });
            return;
        }

        try {
            if (req.method === "GET" && parsed.pathname === "/") {
                res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
                res.end(PAGE);
                return;
            }

            if (req.method === "GET" && parsed.pathname === "/api/state") {
                const s = runner.state;
                json(res, 200, {
                    version: s.version,
                    file: s.file,
                    fileMtime: s.fileMtime,
                    sessions: s.sessions,
                    readError: s.readError,
                    envelopeMissing: !!s.envelopeMissing,
                    lastCheck: s.lastCheck,
                    lastUpload: s.lastUpload,
                    lastError: s.lastError,
                    uploading: s.uploading,
                    council: s.council || null,
                    guildBank: s.guildBank || null,
                    handouts: s.handouts || null,
                    events: s.events || null,
                    levelHelper: s.levelHelper || null,
                    log: s.log,
                    logLimit: s.logLimit || s.log.length,
                    intervals: s.intervals || null,
                    connection: s.connection || null,
                    // Servers and game versions of the key (/api/ingest/me, #51).
                    me: s.me || null,
                    fileVersion: s.fileVersion || "",
                    // A newer release on GitHub for the tool and/or the addon (lib/updater.js).
                    update: updater ? updater.snapshot() : null,
                    config: safeConfig(runner.config),
                    candidates: wowPaths.discover(runner.config.extraRoots)
                        .map((c) => ({
                            path: c.path, flavor: c.flavor, label: wowPaths.flavorLabel(c.flavor), account: c.account,
                        })),
                    // Where the tool writes council data and handouts, with
                    // the addon version found there (settings view).
                    addonDirs: addonDirs(s.version),
                    // Nur wenn nichts gefunden wurde: dann ist "wo wurde gesucht?"
                    // die einzige Frage, die weiterhilft. Sonst nur Rauschen.
                    searchedRoots: s.file ? [] : wowPaths.searchedRoots(runner.config.extraRoots),
                });
                return;
            }

            if (req.method === "POST" && parsed.pathname === "/api/settings") {
                const current = config.load();

                // Ein von Hand eingetippter Pfad hat Vorrang vor der Auswahl —
                // er wird ja nur ausgefüllt, wenn die Auswahl nicht reicht. Er
                // darf auch ein Ordner sein; resolveUserPath() findet die Datei.
                const manual = String(body.manualPath || "").trim();
                let savedVariablesPath = String(body.savedVariablesPath || "").trim();
                if (manual) {
                    const resolved = wowPaths.resolveUserPath(manual);
                    if (resolved.error) {
                        json(res, 400, { error: resolved.error });
                        return;
                    }
                    savedVariablesPath = resolved.path;
                }

                const next = {
                    ...current,
                    baseUrl: String(body.baseUrl || "").trim().replace(/\/+$/, ""),
                    savedVariablesPath,
                    pollSeconds: Math.min(600, Math.max(5, Number(body.pollSeconds) || 15)),
                };
                // Council-Kategorie und -Rolle stellt seit Version 2 die
                // Webseite ein; was davon noch in der Konfiguration steht
                // (Rückfall für ältere Server), bleibt über `...current` stehen.
                // Ein leeres Feld heisst "unverändert lassen" — sonst wäre das
                // Token nach jedem Speichern der anderen Werte weg.
                const token = String(body.token || "").trim();
                if (token) next.token = token;
                // Module switches: only what the form sends is changed (the
                // setup step sends none), so "automatic" stays automatic.
                if (body.modules && typeof body.modules === "object") {
                    const modules = { ...(current.modules || {}) };
                    if (typeof body.modules.levelhelper === "boolean") modules.levelhelper = body.modules.levelhelper;
                    next.modules = modules;
                }

                config.save(next);
                runner.reload();
                // A new file can mean another WoW installation.
                addonDirsCache = null;
                json(res, 200, { ok: true, config: safeConfig(config.load()) });
                return;
            }

            // Raid-Abende hier ab- oder anwählen. Nimmt eine Liste entgegen,
            // damit "alle angezeigten abwählen" ein Aufruf bleibt und nicht
            // fünfzig.
            if (req.method === "POST" && parsed.pathname === "/api/sessions") {
                const ids = Array.isArray(body.sessionIds) ? body.sessionIds : [body.sessionId];
                const excluded = runner.setExcluded(ids, body.excluded === true);
                json(res, 200, { ok: true, excludedSessions: excluded });
                return;
            }

            if (req.method === "POST" && parsed.pathname === "/api/upload") {
                const results = await runner.uploadNow();
                json(res, 200, { ok: true, results });
                return;
            }

            // "Council-Daten holen": sofort vom Server holen und in die
            // Addon-Ordner schreiben (lib/council.js), statt auf den
            // Viertelstunden-Takt zu warten.
            if (req.method === "POST" && parsed.pathname === "/api/council") {
                const result = await runner.refreshCouncil({ force: true });
                const council = runner.state.council || {};
                if (!result) {
                    const message = council.lastError ? council.lastError.message : "Council-Daten nicht geholt.";
                    json(res, 502, { error: message });
                    return;
                }
                json(res, 200, { ok: true, council });
                return;
            }

            // "Ausgabeliste holen": report what was ticked in game, then fetch
            // the guild bank handouts at once (lib/guildbankHandouts.js)
            // instead of waiting for the 5-minute interval.
            if (req.method === "POST" && parsed.pathname === "/api/handouts") {
                await runner.reportHandoutsDone({ force: true });
                const result = await runner.refreshHandouts({ force: true });
                const handouts = runner.state.handouts || {};
                if (!result) {
                    const message = handouts.lastError ? handouts.lastError.message : "Ausgabeliste nicht geholt.";
                    json(res, 502, { error: message });
                    return;
                }
                json(res, 200, { ok: true, handouts });
                return;
            }

            // "Events holen": fetch the upcoming raid events at once
            // (lib/events.js) instead of waiting for the 15-minute interval.
            // A server without the route is no error: the tile says so.
            if (req.method === "POST" && parsed.pathname === "/api/events") {
                const result = await runner.refreshEvents({ force: true });
                const events = runner.state.events || {};
                if (!result && !events.unsupported) {
                    const message = events.lastError ? events.lastError.message : "Events nicht geholt.";
                    json(res, 502, { error: message });
                    return;
                }
                json(res, 200, { ok: true, events });
                return;
            }

            // "Verbindung testen" / "Verbinden": with address and token from
            // the form, if given, so they can be checked before they are
            // saved; empty fields fall back to the saved values.
            if (req.method === "POST" && parsed.pathname === "/api/test") {
                const override = {};
                const baseUrl = String(body.baseUrl || "").trim().replace(/\/+$/, "");
                const token = String(body.token || "").trim();
                if (baseUrl) override.baseUrl = baseUrl;
                if (token) override.token = token;
                await runner.testConnection(override);
                json(res, 200, { ok: true });
                return;
            }

            // "Jetzt prüfen": look at the addon file now instead of at the
            // next poll (uploads if it changed, like every poll).
            if (req.method === "POST" && parsed.pathname === "/api/check") {
                await runner.tick();
                json(res, 200, { ok: true, lastCheck: runner.state.lastCheck });
                return;
            }

            // Für die Raid-Liste: welche der letzten Raids schon Loot haben, und
            // welche der lokalen Sessions dafür bereitstehen. Ein Aufruf gegen
            // den echten Server bei jeder Anfrage — das Token bleibt dabei hier
            // im Node-Prozess, die Seite bekommt es nie zu sehen.
            if (req.method === "GET" && parsed.pathname === "/api/raids") {
                let raids;
                try {
                    ({ raids } = await fetchRaidStatus(runner.config, runner.state.sessions));
                } catch (e) {
                    // The raid list is the request the window makes most
                    // often: it keeps the connection pill current.
                    if (runner.noteConnection) runner.noteConnection(e);
                    throw e;
                }
                if (runner.noteConnection) runner.noteConnection(null);
                json(res, 200, { raids });
                return;
            }

            // Nur eine einzelne Raid-Zeile hochladen (der rote Knopf in der
            // Liste), statt wie /api/upload die ganze Datei.
            if (req.method === "POST" && parsed.pathname === "/api/upload-one") {
                const sessionId = String(body.sessionId || "").trim();
                if (!sessionId) {
                    json(res, 400, { error: "sessionId fehlt." });
                    return;
                }
                const results = await runner.uploadOne(sessionId);
                json(res, 200, { ok: true, results });
                return;
            }

            // Der ↗-Knopf an einer Raid-Zeile: das Event (oder dessen Loot)
            // im echten Browser öffnen statt im eigenen App-Fenster — ein
            // window.open() darin würde nur ein weiteres chromeloses Popup
            // aufmachen, kein normales Fenster mit Adressleiste. Nur Adressen
            // des eingestellten Servers erlaubt, damit das hier kein offener
            // Redirector für beliebige URLs wird.
            if (req.method === "POST" && parsed.pathname === "/api/open-external") {
                const url = String(body.url || "");
                const base = String(runner.config.baseUrl || "").replace(/\/+$/, "");
                // Plus the release page ("Was ist neu?" next to the update notice).
                const releases = updater ? updater.state.releasesPage : "";
                const allowed = (base && url.startsWith(base + "/"))
                    || (releases && (url === releases || url.startsWith(releases + "/")));
                if (!allowed) {
                    json(res, 400, { error: "Nur Adressen des eingestellten Servers erlaubt." });
                    return;
                }
                openInBrowser(url);
                json(res, 200, { ok: true });
                return;
            }

            // "Nach Updates suchen": ask GitHub now instead of at the next
            // six-hour interval.
            if (req.method === "POST" && parsed.pathname === "/api/update/check") {
                if (!updater) {
                    json(res, 404, { error: "Keine Update-Prüfung in diesem Lauf." });
                    return;
                }
                json(res, 200, { ok: true, update: await updater.check() });
                return;
            }

            // "Update installieren": the addon in every outdated folder, then
            // the .exe. With restarting the new version comes up with its own
            // window; the page closes this one itself.
            if (req.method === "POST" && parsed.pathname === "/api/update/install") {
                if (!updater) {
                    json(res, 404, { error: "Keine Update-Prüfung in diesem Lauf." });
                    return;
                }
                const result = await updater.install();
                json(res, 200, { ok: true, ...result, update: updater.state });
                return;
            }

            // Der ✕-Knopf im Fenster: beendet den ganzen Sync-Tool, nicht nur
            // das Browserfenster. Wichtig, weil die .exe keine Konsole hat
            // (scripts/exeResources.js) — ohne das hier gäbe es sonst keine
            // sichtbare Möglichkeit, den Hintergrundprozess zu beenden.
            if (req.method === "POST" && parsed.pathname === "/api/quit") {
                json(res, 200, { ok: true });
                runner.stop();
                // Erst antworten, dann beenden — sonst bekäme die Seite nie
                // die Bestätigung, dass es geklappt hat.
                if (onQuit) setTimeout(onQuit, 50);
                return;
            }

            json(res, 404, { error: "Unbekannter Pfad." });
        } catch (e) {
            json(res, 500, { error: e.message || "Unerwarteter Fehler." });
        }
    });

    /**
     * Ab dem Vorgabeport aufwärts probieren, bis einer frei ist.
     * Port 0 heisst "irgendeinen freien" — dann vergibt ihn das Betriebssystem,
     * und wir melden zurück, welcher es geworden ist.
     */
    function listen(port, attemptsLeft) {
        return new Promise((resolve, reject) => {
            const onError = (e) => {
                server_.removeListener("listening", onListening);
                if (e.code === "EADDRINUSE" && port !== 0 && attemptsLeft > 0) {
                    resolve(listen(port + 1, attemptsLeft - 1));
                } else {
                    reject(e);
                }
            };
            const onListening = () => {
                server_.removeListener("error", onError);
                resolve(server_.address().port);
            };
            server_.once("error", onError);
            server_.once("listening", onListening);
            server_.listen(port, HOST);
        });
    }

    async function start(preferredPort) {
        // Sorgfältig unterschieden: 0 ist ein gültiger Wunsch ("irgendeiner"),
        // undefined/"" heisst "nimm den Vorgabeport".
        const wanted = preferredPort === undefined || preferredPort === null || preferredPort === ""
            ? DEFAULT_PORT
            : Number(preferredPort);
        const port = await listen(Number.isFinite(wanted) ? wanted : DEFAULT_PORT, PORT_TRIES);
        server = server_;
        url = `http://${HOST}:${port}/?key=${key}`;
        return url;
    }

    function stop() {
        if (!server) return;
        // Offene Verbindungen mitschliessen: die Seite hält per Keep-Alive eine
        // Verbindung, und close() allein würde auf deren Ende warten — das
        // Programm bliebe beim Beenden hängen.
        if (server.closeAllConnections) server.closeAllConnections();
        server.close();
        server = null;
    }

    return { start, stop, get url() { return url; }, get key() { return key; } };
}

/** Die Oberfläche im Standardbrowser öffnen. Fehlschläge sind nicht schlimm. */
function openInBrowser(url) {
    try {
        if (process.platform === "win32") {
            // Über cmd, weil "start" ein eingebauter Befehl ist. Der leere
            // Titel-Parameter ist nötig, sonst schluckt start die URL als Titel.
            execFile("cmd", ["/c", "start", "", url], { windowsHide: true });
        } else if (process.platform === "darwin") {
            execFile("open", [url]);
        } else {
            execFile("xdg-open", [url]);
        }
        return true;
    } catch {
        return false;
    }
}

module.exports = { createWebUI, openInBrowser, safeConfig, DEFAULT_PORT };
