# EventHelper Sync

Bringt den vergebenen Raid-Loot aus **RCLootcouncil** und **Gargul** automatisch in den EventHelper-Bot — ohne nach dem Raid zwei Export-Dialoge durchzuklicken und zwei Formate von Hand einzufügen.

Und in die Gegenrichtung den **Loot-Council ins Spiel**: Bedarf und erhaltener Loot je Raider, als Fenster und direkt im Item-Tooltip beim Verteilen (siehe [Loot-Council im Spiel](#loot-council-im-spiel)).

Das Repo enthält zwei Teile:

| Ordner | Was es ist | Wo es läuft |
|---|---|---|
| [`addon/`](addon/) | WoW-Addon (Lua) | im Spiel |
| [`sync/`](sync/) | Sync-Tool (Node.js) | auf dem PC des Raidleaders |

---

## Warum zwei Teile?

**Ein WoW-Addon kann nicht ins Netz.** Blizzards Lua-Sandbox hat keine Sockets, kein HTTP und keinen Dateizugriff ausserhalb der eigenen SavedVariables. Ein Addon allein kann also prinzipiell nichts hochladen. Die Kette sieht deshalb so aus:

```
   im Spiel                          auf dem PC                    Server
   ────────                          ──────────                    ──────
RCLootCouncilLootDB ─┐
                     ├─► EventHelper Sync ─► SavedVariables ─► Sync-Tool ─► POST /api/ingest/loot
GargulDB.AwardHistory┘      (Addon)            (Datei)          (Node)              │
                                                                                    ▼
                                                                          Historie & Loot
                                                                           → Addon-Inbox
                                                                           → 1× bestätigen
```

Was das Addon dabei liefert, das ein normaler Export **nicht** kann:

- **Beide Addons in einem Rutsch.** Wer mit RCLootcouncil arbeitet und nebenbei per Gargul verteilt, bekommt sonst zwei Exporte in zwei Formaten.
- **Eine echte Uhrzeit für Gargul-Loot.** Garguls CSV-Export enthält nur ein Datum. Der Zeitstempel liegt in `GargulDB.AwardHistory[…].timestamp` — das Addon liest ihn direkt und macht damit die automatische Zuordnung zum richtigen Raid-Abend überhaupt erst zuverlässig.
- **Die Instanz für Gargul-Loot.** Gargul speichert nicht, wo ein Item gefallen ist. Das Addon schreibt beim Betreten einer Raid-Instanz eine Zeile mit und beschriftet die Session damit.
- **Raid-Abende statt eines Klumpens.** Der Loot wird über die Zeitstempel in Sessions gebündelt, damit jeder Raid-Abend seinem eigenen Raid-Helper-Event zugeordnet werden kann. Der Name des Abends kommt von der **häufigsten** Instanz seiner Items, nicht von der ersten — sonst gibt ein Zwei-Item-Abstecher nach Gruul einem ganzen SSC-Abend seinen Namen. Fanden zwei Raids in einem Abend statt, heisst er „SSC + Tempest Keep".
- **Bank- und Entzauber-Items bleiben draussen** (siehe unten).

Doppelt importiert wird dabei nichts: Jede Zeile behält die ID ihres Ursprungs-Addons (RCLootcouncils `id`, Garguls `checksum`), und der EventHelper dedupliziert darüber. Ein Upload über dieses Addon und ein von Hand eingefügter Export derselben Vergabe fallen zu einem Item zusammen.

---

## Installation

### 1. Addon

Den Ordner `addon/EventHelperSync` nach

```
<WoW>/<Variante>/Interface/AddOns/EventHelperSync
```

kopieren. `<Variante>` ist der Ordner deines Clients — bei den **TBC-Anniversary-Realms `_anniversary_`**, bei **WoW Forever `_forever_`** (vor dem Start `_classic_beta_`), sonst `_classic_era_`, `_classic_` oder `_retail_`. Danach im Spiel einloggen und einmal `/reload` ausführen. Wer auf mehreren Clients spielt, kopiert den Ordner in jeden davon.

> Das Sync-Tool sucht die Varianten selbst und erkennt auch künftige Ordner, die Blizzard anlegt — es muss also nicht wissen, welcher es bei dir ist.

Prüfen, ob es etwas sieht:

```
/ehs
```

Die Ausgabe nennt beide Quellen und die gefundenen Raid-Sessions:

```
[EventHelper] 2 Raid-Session(s), 5 Item(s) exportbereit.
[EventHelper] Quellen: RCLootcouncil gefunden, Gargul gefunden.
[EventHelper]  · 20.07.2026 21:03 — Serpentshrine Cavern, 3 Item(s)
[EventHelper]  · 21.07.2026 20:40 — Tempest Keep, 2 Item(s)
```

### Module wählen

Das Addon besteht aus drei Teilen, die selten dieselbe Person braucht. Beim ersten Einloggen (auch nach dem Update auf 1.15.0) fragt ein kleines Fenster, welche davon an sein sollen:

```
 ┌─ EventHelper Sync - Module ───────────────────────────────────┐
 │ Welche Teile brauchst du? Was aus ist, siehst du im Spiel nicht.│
 │                                                               │
 │ [ An ●]  Loot-Sync                                            │
 │          Loot aus RCLootCouncil und Gargul hochladen …        │
 │ [● Aus]  Loot-Council                                         │
 │          Bedarf je Raider, Tooltip, Vorschlag neben RCLC …    │
 │ [ An ●]  Gildenbank                                           │
 │          Scan, Ausgabeliste, Post, Entnahme …                 │
 │                                                               │
 │ Später ändern: /ehs module            [Später] [Übernehmen]   │
 └───────────────────────────────────────────────────────────────┘
```

| Modul | Was dazugehört | Für wen |
|---|---|---|
| **Loot-Sync** | Loot sammeln und exportieren, Upload-Knopf, Raid-Abende im Fenster, Rechtsklick an der Minimap | Loot-Verteiler, Raidleitung |
| **Loot-Council** | Council-Fenster (`/ehc`), Zeilen im Item-Tooltip, [Vorschlag neben RCLootCouncil](#eventhelper-vorschlag-in-rclootcouncil) | der Council |
| **Gildenbank** | Scan beim Öffnen der Bank, Ausgabeliste (`/ehb`), Post und Entnahme, eigener Minimap-Knopf | Bankverwaltung |

Vorbelegt ist alles **an**, so wie es vor der Frage war. Ein Klick auf die Zeile oder den Schalter schaltet um, mindestens ein Modul muss an bleiben. **Später** speichert nichts und fragt beim nächsten Einloggen wieder. Ändern lässt sich die Wahl jederzeit mit `/ehs module`, über „Module wählen" im Minimap-Menü oder direkt mit den Schaltern im Bereich **Einstellungen**, und zwar **ohne `/reload`**: ein ausgeschaltetes Modul zeigt sofort keine Knöpfe, Tooltip-Zeilen und Fenster mehr, ein eingeschaltetes ist sofort da. Wer ein ausgeschaltetes Modul aufruft (`/ehc`, `/ehb`, …), bekommt im Chat gesagt, wie es wieder angeht. `/ehs status` und `/ehs diag` nennen die Module in der ersten Zeile.

Die Wahl gilt für den ganzen Account (sie steht in den SavedVariables neben allem anderen).

### Das Fenster im Spiel

Der Knopf an der **Minimap** öffnet es — oder `/ehs`. Seit 1.16 ist es **ein** Fenster mit einer Leiste links: ein Eintrag pro eingeschaltetem Modul, darunter die Einstellungen. Rechts steht der gewählte Bereich. Loot-Council und Gildenbank-Ausgabe sind keine eigenen Fenster mehr, sondern Bereiche hier. Das Fenster merkt sich seine Position und den zuletzt gewählten Bereich, Esc schliesst es.

```
 ┌─ EventHelper Sync  v1.16.0 ───────────────────────────────────────────────────────────── x ┐
 │ ┌───────────────────┐ │ Loot-Sync                               [ Speichern & hochladen (34) ] │
 │ │ Loot-Sync     34  │ │ RCLootCouncil gefunden · Gargul gefunden  lädt die UI neu, das Tool holt es │
 │ │ 58 Abende         │ │ ┌──────────────────┬───────────────────┬────────────────────────────┐ │
 │ └───────────────────┘ │ │ 52 von 58        │ 1535              │ 34                         │ │
 │   Loot-Council        │ │ Raid-Abende ausg.│ Items exportbereit│ Items noch nicht gespeichert│ │
 │   SSC/TK Mittwoch     │ └──────────────────┴───────────────────┴────────────────────────────┘ │
 │   Gildenbank      16  │ [Alle Raids    v] (Nur ungespeicherte)(Nur ausgewählte) [Alle ausw.][Alle abw.] │
 │   Ausgabeliste        │  DATUM      ZEIT         RAID               ITEMS SPIELER BOSSE QUELLE OFFEN │
 │ ───────────────────── │ ☑ So 02.08.26 19:39-21:18 unbekannt            34      19     -  Gargul    34 │
 │   Einstellungen       │ ☑ Mo 27.07.26 21:05-21:24 Gruul's Lair         35      15     2  RCLC       - │
 │   Module, Knöpfe      │ ☐ So 26.07.26 20:03-21:33 unbekannt            33      17     -  Gargul     - │
 │                       │ 58 Raid-Abende.                                       Export als Text │
 └────────────────────────────────────────────────────────────────────────────────────────────┘
```

Alle Fenster des Addons (auch Modulwahl, Export, Upload-Knopf und Vorschlag neben RCLootCouncil) sind aus denselben Bausteinen gebaut (`UIKit.lua`): ein Rahmen mit Titelleiste und X, eine rote **Haupthandlung** pro Bereich, Schalter statt Häkchen für an/aus, Auswahl-Chips für Filter, − / + für Zahlen, ein Spaltenkopf über jeder Liste. Dieselbe Handlung heisst überall gleich: **Speichern & hochladen**.

Der Bereich **Loot-Sync** beantwortet auf einen Blick, was sonst niemand sieht. Jede Zeile beantwortet für sich, ob dieser Abend hochgehört: **Wochentag** (Raids haben feste Tage), Zeitspanne, Raid, wie viele **Items** an wie viele **Spieler**, wie viele **Bosse**, aus welcher **Quelle** und wie viel davon noch **offen** ist. Mehr steht im Tooltip.

**Filter und Sammelauswahl**, weil eine Gilde nach ein paar Monaten bei fünfzig Abenden landet: nach Raid filtern, nur ungespeicherte zeigen — und „Alle abwählen" wirkt auf *das, was der Filter gerade zeigt*. „Alle Karazhan-Abende abwählen" sind damit zwei Klicks statt fünfzig.

**Bank und Entzaubern fliegen raus.** Items, die gar nicht an einen Raider gingen, gehören nicht in die Loot-Historie. Erkannt wird das nicht am Antworttext — den benennt jede Gilde anders — sondern an dem, was die Addons selbst dazu sagen:

| Addon | Kennzeichen |
|---|---|
| RCLootcouncil | `isAwardReason` — genau das setzt es bei „Banking", „Disenchant" und jedem anderen Award-Reason |
| Gargul | der Pseudo-Empfänger `\|\|de\|\|`, den es für entzauberte Items einträgt |

Ein normaler Wurf mit der Antwort „PvP/Bank" bleibt dabei drin — der ging ja an einen Spieler.

**Abwählen, was nicht interessiert.** Der Pug vom Dienstag, die Runde mit Freunden — Häkchen weg, und der Abend wird nicht hochgeladen. Die Auswahl wird gespeichert und gilt dauerhaft. Abgewählte Abende bleiben sichtbar, nur blass: man muss sie ja wiederfinden können, um sie zurückzuholen.

**Die Einstellungen** sind ein eigener Bereich, nicht mehr unter der Tabelle: oben die drei [Module](#module-wählen) mit Schaltern, darunter ein Block pro Modul (Loot-Sync: Zeitraum, neuer Abend ab, Bank/Entzaubern weglassen, Upload-Knopf · Gildenbank: Ausgabeliste automatisch öffnen, eigener Minimap-Knopf · Loot-Council: Vorschlag neben RCLootCouncil) und „Allgemein" (Minimap-Knopf, Diagnose). Ein ausgeschaltetes Modul zeigt in seinem Block nur, dass es aus ist. Direkt dorthin: `/ehs einstellungen`.

**Der Minimap-Knopf** trägt die EventHelper-Marke (Kalender mit Haken, ab 1.16.2 — dieselbe wie auf der Webseite und im Sync-Tool; nach dem Update einmal das Spiel neu starten, sonst kennt WoW das neue Bild noch nicht). Er zeigt schon von aussen, ob etwas ansteht — goldener Ring heisst ungespeicherter Loot. Linksklick öffnet das Fenster, **Rechtsklick ein Menü** mit allem, was die eingeschalteten Module können (Speichern & hochladen, Loot-Council, Gildenbank-Ausgabe mit Zahl der offenen Posten, Einstellungen, Module wählen). Ohne das Menüsystem des Clients speichert der Rechtsklick wie früher sofort. Die alten Abkürzungen gehen weiter: Shift-Linksklick oder Mittelklick öffnet den [Loot-Council](#loot-council-im-spiel), Strg-Linksklick die Gildenbank-Ausgabe. Ziehen verschiebt den Knopf um die Minimap.

**Der Gildenbank-Knopf** (eine Truhe) daneben ist nur für die [Gildenbank-Ausgabe](#gildenbank-ausgabe-im-spiel): goldener Ring und eine kleine Zahl, solange Posten offen sind; Linksklick öffnet/schliesst den Bereich, Rechtsklick dasselbe Menü, Ziehen verschiebt ihn (eigene Position). Der Tooltip zeigt „N Posten offen", ggf. „M abgehakt, wird beim nächsten Sync gemeldet" und den Stand der Liste. Ausblenden: `/ehs bankbutton` oder der Haken „Gildenbank-Knopf an der Minimap".

**Befehle**

| Befehl | Wirkung |
|---|---|
| `/ehs` | das Fenster öffnen (auf dem zuletzt gewählten Bereich) |
| `/ehs upload` | Speichern & hochladen, statt auszuloggen (lädt die UI neu) |
| `/ehs status` | der Stand kurz im Chat |
| `/ehs einstellungen` | das Fenster auf den Einstellungen |
| `/ehs module` | [Module wählen](#module-wählen): Loot-Sync, Loot-Council, Gildenbank an/aus |
| `/ehs diag` | **findet er nichts? Das hier sagt, woran es liegt** |
| `/ehs minimap` | Minimap-Knopf ein-/ausblenden |
| `/ehs bankbutton` | Gildenbank-Knopf an der Minimap ein-/ausblenden |
| `/ehs button` | Upload-Knopf ein-/ausblenden |
| `/ehs export` | Export als JSON in einer Kopierbox (Weg ohne Sync-Tool) |
| `/ehs council` oder `/ehc` | das [Loot-Council-Fenster](#loot-council-im-spiel) öffnen |
| `/ehc <Name>` | Loot-Council: zur Kategorie mit diesem Namen wechseln |
| `/ehs vorschlag` oder `/ehc vorschlag` | den [EventHelper-Vorschlag](#eventhelper-vorschlag-in-rclootcouncil) neben RCLootCouncil auf-/zumachen (auch `/ehs suggest`) |
| `/ehs bank` oder `/ehb` | die [Gildenbank-Ausgabe](#gildenbank-ausgabe-im-spiel) öffnen |
| `/ehs days <n>` | wie viele Tage zurück exportiert werden (Standard: 21) |
| `/ehs debug` | Debug-Ausgaben umschalten |

### Der Upload-Knopf

Sobald Loot vergeben wurde, der noch nicht auf der Platte liegt, erscheint ein verschiebbarer Knopf **„Speichern & hochladen (n)"**. Ein Klick speichert und lädt die UI neu — danach holt das Sync-Tool die Daten binnen Sekunden ab. Kein Ausloggen nötig.

Der Knopf verschwindet wieder, sobald nichts mehr offen ist, und ist im Kampf gesperrt (ein Reload mitten im Bosskill wäre schlecht). Wer ihn gar nicht sehen will: `/ehs button`, dann tut es `/ehs upload`.

> **Warum ein Knopf und keine Automatik?**
> WoW schreibt SavedVariables nur beim Ausloggen oder bei einem Reload — [eine API, die das Schreiben erzwingt, gibt es nicht](https://warcraft.wiki.gg/wiki/Saving_variables_between_game_sessions). Ein Reload ließe sich auslösen, aber [`ReloadUI()` ist von Blizzard auf Hardware-Events beschränkt](https://warcraft.wiki.gg/wiki/API_ReloadUI): es muss von einem echten Klick oder Tastendruck kommen. Ein automatischer Reload nach jedem Bosskill wäre also blockiert. Der Knopf ist die Bauform, die diese Beschränkung zulässt — er meldet sich von allein, gedrückt wird er von Hand.

### 2. Token im Admin-Menü erzeugen

Im EventHelper unter **Einstellungen → Loot-Sync → Token erstellen**. Pro Rechner ein eigenes Token, damit sich ein einzelnes gezielt zurückziehen lässt.

> Das Token wird **genau einmal** angezeigt. Der Server speichert nur einen Hash — es lässt sich später nicht erneut abrufen. Geht es verloren, einfach ein neues erstellen und das alte zurückziehen.

Nur Voll-Admins sehen diesen Tab: ein Token meldet sich ohne Discord-Login an.

### 3. Sync-Tool

Es gibt zwei Wege — der erste braucht **kein** installiertes Node.js.

#### a) Als fertige `EventHelperSync.exe`

Die `.exe` aus den [Releases](https://github.com/mst1987/eventhelper-addon/releases) herunterladen und **doppelklicken**. Beim ersten Start zeigt das Fenster die **Einrichtung** (Server-Adresse, Token, gefundenes WoW); „Verbinden" prüft die Verbindung und speichert erst dann, danach beobachtet es von selbst. Ab dann genügt ein Doppelklick zum Starten.

Dabei öffnet sich **nur** ein eigenes Fenster — keine Konsole, kein Browser-Tab, und ab 1.16.0 auch **keine Browser-Titelleiste**. Die `.exe` ist als Windows-GUI-Programm gebaut (siehe „Wie die `.exe` gebaut wird"); das Fenster ist ein kleines eigenes Programm mit WebView2 (`sync/webview-host/Host.cs`, `lib/webviewHost.js`). Die Kopfzeile der App ist die Titelleiste: an Logo und Titel lässt sich das Fenster ziehen, der Rand ändert die Grösse, daneben sitzen **Minimieren** und **✕** (beendet den Sync). Das Fenster passt sich an seinen Inhalt an: schmal, und nur so hoch wie nötig. Unter Windows 11 hat es runde Ecken.

Die Rückfall-Kette in `lib/appWindow.js`, falls das eigene Fenster nicht geht (keine WebView2-Laufzeit, kein .NET Framework 4.6.2, WebView2 startet nicht): Edge oder Chrome mit `--app=…` wie bis 1.15 (ohne Adressleiste und Tabs, aber mit Edges Titelleiste), sonst ein normaler Browser-Tab. Technisch bleibt es in allen drei Fällen dieselbe lokale Seite auf `127.0.0.1`:

```
 ┌──────────────────────────────────────────────────────────────┐
 │ ◆ EventHelper Sync          ● Verbunden     [Verlauf][⚙][✕] │
 │   V1.12.0 · PULSE-GDKP.DE:3005                               │
 ├──────────────────────────────────────────────────────────────┤
 │ ↻ Neue Daten fürs Spiel: Council von 21:48 · im Spiel /reload│
 │ ┌ LOOT-UPLOAD ─────────── ● ┐ ┌ LOOT-COUNCIL ────────── ● ┐ │
 │ │ 2 Abende bereit           │ │ 1 Kategorie · 12 Raider   │ │
 │ │ [Alles hochladen]         │ │ TBC Montag · Stand 21:48  │ │
 │ └───────────────────────────┘ └───────────────────────────┘ │
 │ ┌ GILDENBANK ──────────── ● ┐ ┌ AUSGABELISTE ────────── ● ┐ │
 │ │ Pulse · 242 Stapel        │ │ Nichts offen              │ │
 │ └───────────────────────────┘ └───────────────────────────┘ │
 │ Raid-Abende  [Bereit 2] Wartet 1  Erledigt 24  Kommend 7    │
 │  ↑ SSC + TK · Mi, 1.10.2026 · 14 Items   [Hochladen] [↗][✕] │
 │  ↑ Unbekannter Raid · kein Termin gefunden [Hochladen]  [✕] │
 ├──────────────────────────────────────────────────────────────┤
 │ Addon-Datei geprüft vor 15 s                  [Jetzt prüfen] │
 └──────────────────────────────────────────────────────────────┘
```

Die **Übersicht** zeigt oben die Verbindung (Verbunden / Keine Verbindung / Nicht eingerichtet), darunter einen Hinweis, wenn Council-Daten oder Ausgabeliste neu geschrieben wurden, seit WoW zuletzt seine SavedVariables geschrieben hat (dann im Spiel `/reload`), vier Kacheln (Loot-Upload, [Loot-Council](#loot-council-im-spiel), Gildenbank, Ausgabeliste — ein Klick auf Council bzw. Gildenbank öffnet die Seite auf der Webseite) und die Raid-Abende in vier Reitern: **Bereit**, **Wartet** (liegt unbestätigt in der Addon-Inbox, „Bestätigen" öffnet sie), **Erledigt** (importiert oder kein Loot) und **Kommend**. „Hochladen" an einer bereiten Zeile lädt **genau diesen einen Raid** hoch — nicht die ganze Datei; „Alles hochladen" in der Kachel die ganze Datei. ↗ öffnet den Raid auf der Webseite. Lange Listen zeigen die ersten 8, der Rest kommt mit „Weitere N anzeigen".

**Einstellungen** (⚙) ist eine eigene Ansicht: Server und Token (mit „Verbindung testen", auch vor dem Speichern), Addon-Datei, die gefundenen Addon-Ordner mit Spielvariante und Addon-Version (ein älteres Addon als das Tool ist als „veraltet" markiert), „Pfad selbst angeben", das Prüfintervall, „Jetzt ausführen" (Loot hochladen, Council holen, Ausgabeliste holen) und die Version samt „Nach Updates suchen" (siehe [Updates](#updates)). Der **Verlauf** (Uhr-Symbol) zeigt die letzten Meldungen, filterbar nach Erfolgen und Problemen, und kopiert sie auf Wunsch in die Zwischenablage.

**Ohne bekannten Raid-Termin** (z.B. ein Pug-Abend ohne Raid-Helper-Event) landet trotzdem unter „Bereit" — nur ohne Raid-Namen, mit einem kleinen ✕ daneben, um genau diesen Abend abzuwählen. Das Fenster darf jederzeit zu — der Upload läuft im Hintergrund weiter. Wieder aufrufen: die `.exe` noch einmal doppelklicken. Sie merkt, dass schon eine läuft, öffnet deren Fenster und beendet sich (`lib/instance.js`) — es laufen nie zwei nebeneinander. Ganz beenden: das ✕ oben rechts im Fenster.

**Die Abwahl ist die letzte Entscheidung vor dem Senden.** Ein abgewählter Abend erreicht den Server gar nicht erst und muss dort auch nicht von Hand verworfen werden.

> Das ist bewusst eine **zweite** Stelle neben der Abwahl im Spiel: dort entscheidet man beim Spielen, hier vor dem Absenden — und hier sieht man, was die bisherigen Uploads bewirkt haben.

> **Absicherung:** Der Server hört nur auf `127.0.0.1` und verlangt einen Schlüssel, der bei jedem Start neu ausgewürfelt wird — eine fremde Webseite, die im Hintergrund auf localhost schiesst, kommt nicht heran. Das Token selbst verlässt den Rechner nie: die Seite sieht nur seine letzten vier Zeichen und kann ein neues setzen.

Ohne Oberfläche (z.B. als Dienst): `EventHelperSync.exe watch --no-ui` — läuft dann ganz unsichtbar. Die übrigen Befehle (`init`, `once`, `status`) schreiben in die Konsole und gibt es deshalb nur mit Node.js (Weg b); die `.exe` antwortet darauf mit einem Hinweisdialog.

> Die Datei enthält die Node-Laufzeit und ist deshalb ~66 MB gross. Sie ist nicht signiert — Windows SmartScreen fragt beim ersten Start nach („Weitere Informationen" → „Trotzdem ausführen").

Selbst bauen: `cd sync && npm install && npm run build:exe` (braucht Node 20+), Ergebnis liegt in `sync/dist/`.

#### LevelHelper-Bestzeiten

Wer das Addon **LevelHelper** spielt (WoW Forever, Ordner `_forever_`), lädt mit dem Sync-Tool seine Dungeon-Läufe und Erfolgs-Zusammenfassungen zum EventHelper hoch (`POST /api/ingest/levelhelper`, Format `levelhelper-runs` v1). Das Tool liest dafür `LevelHelper.lua` aus dem Account-Ordner (Gildenbretter `guildBoards`, ggf. `guildRoster`) und aus den Ordnern der eigenen Charaktere (Erfolge); Läufe, die auf mehreren Brettern oder in mehreren Accounts stehen, gehen nur einmal hoch.

- **Modul:** „LevelHelper-Bestzeiten" – automatisch an, sobald eine `LevelHelper.lua` existiert; ⚙ → Module schaltet es fest ein oder aus.
- **Kachel** LEVELHELPER in der Übersicht: „12 Runs · 4 Gold", „Zuletzt hochgeladen …" und ein Statuspunkt (grün hochgeladen, blau lädt hoch, rot Fehler, gelb Server zu alt).
- **Nur Änderungen:** je Lauf und Charakter wird ein Hash in der Konfiguration (`levelHelperUploads`) gemerkt; hochgeladen wird, wenn eine LevelHelper-Datei geschrieben wurde (Ausloggen, `/reload`). Eine Anfrage je Installation, Account und Gilde, höchstens 500 Läufe und 200 Charaktere.
- **Fehler:** wie beim Loot-Upload – Meldung im Verlauf, neuer Versuch nach 5 Minuten oder bei der nächsten Dateiänderung. Antwortet der Server mit 404 (älterer EventHelper), steht einmal „Server kennt LevelHelper-Upload noch nicht" im Verlauf, und es wird bis zum nächsten Start des Tools nicht mehr versucht.

#### Updates

Ab 1.14.0 muss niemand mehr neu herunterladen. Das Sync-Tool fragt beim Start und dann alle 6 Stunden das neueste [Release](https://github.com/mst1987/eventhelper-addon/releases) ab (ohne Anmeldung, weit unter GitHubs Grenze von 60 Abrufen pro Stunde). Gibt es eine neuere Version des Tools **oder** ist in einem der gefundenen Addon-Ordner ein älteres Addon installiert, erscheint oben in der Übersicht ein grüner Hinweis:

```
 │ ⤓ Update auf v1.15.0 verfügbar                 Was ist neu?  [Installieren] │
 │   Installiert: Sync-Tool 1.14.0 · Addon TBC Anniversary 1.14.0            │
```

**Installieren** spielt alles Veraltete ein (`lib/updater.js`):

- **Addon:** Das Zip aus dem Release wird in **jeden** gefundenen Addon-Ordner geschrieben (TBC Anniversary, Forever, …). `CouncilData.lua`, `GuildBankData.lua` und `EventsData.lua` bleiben stehen, denn die schreibt das Tool selbst. Danach im Spiel `/reload`. Kommen neue Dateien in der `.toc` dazu, sagt der Hinweis „WoW neu starten“, weil WoW die erst nach einem Neustart lädt.
- **Sync-Tool:** Die neue `.exe` wird geladen, die laufende umbenannt (`EventHelperSync.old.exe`, Windows erlaubt das auch bei einer laufenden Datei), die neue an ihren Platz gesetzt und gestartet. Das alte Fenster schliesst sich, das neue öffnet sich von selbst. Die alte Datei räumt die neue Version beim Start weg.

Jede Datei wird vor dem Einspielen gegen Grösse und den SHA-256 geprüft, den GitHub zu jedem Release-Anhang angibt. Stimmt etwas nicht, wird nichts angefasst. Liegt die `.exe` in einem Ordner ohne Schreibrecht (etwa unter `C:\Program Files`), sagt der Hinweis das, und die neue Version muss von Hand geladen werden.

In den **Einstellungen** steht unter „Version“, was installiert ist, was das neueste Release ist und wann zuletzt geprüft wurde, dazu **Nach Updates suchen**. Mit Node.js gestartet (Weg b) kann sich das Tool nicht selbst ersetzen: Das Addon wird trotzdem aktualisiert, für das Tool gibt es nur den Link zum Release (`git pull`).

#### b) Mit Node.js

Braucht **Node.js 18 oder neuer** ([nodejs.org](https://nodejs.org)).

```bash
cd sync
npm install
npm run init      # fragt nach Server-Adresse, Token und WoW-Ordner
npm start         # beobachtet die Datei und lädt hoch
```

`npm run init` sucht die WoW-Installation selbst und listet die gefundenen Accounts zur Auswahl. Die Konfiguration landet in `~/.eventhelper-sync.json` (nicht im Programmordner — sie enthält das Token).

**Weitere Befehle:**

| Befehl | Wirkung |
|---|---|
| `npm start` | dauerhaft beobachten und hochladen |
| `npm run once` | einmal hochladen und beenden |
| `npm run status` | zeigen, was gefunden wurde, ohne zu senden |
| `npm run init` | Konfiguration (neu) anlegen |
| `npm run council` | Council-Daten einmal holen und in die Addon-Ordner schreiben |
| `npm run handouts` | Gildenbank-Ausgabeliste einmal holen und in die Addon-Ordner schreiben |

---

## Wie es sich im Betrieb anfühlt

**WoW schreibt die SavedVariables nur beim Ausloggen oder bei einem Reload.** Das ist die einzige Stelle, an der etwas von Hand passieren muss — und dafür gibt es den Upload-Knopf: ein Klick in der Raidpause, und der bisherige Abend ist hochgeladen.

Das Sync-Tool darf ruhig dauerhaft laufen. Es lädt bei jeder Änderung der Datei erneut hoch, und das ist Absicht:

- Eine Session, die schon in der Inbox liegt, **wächst** dort — sie stapelt sich nicht zu mehreren Karten.
- Eine Session, die im Menü **übernommen** wurde, bekommt späteren Loot desselben Abends **automatisch** ins gleiche Event angehängt. Nach dem einen Klick muss niemand mehr etwas tun.
- Eine **verworfene** Session kommt nicht zurück.

Typische Ausgabe:

```
[21:47:12] EventHelper Loot-Sync 1.0.0 — Ziel: https://pulse-gdkp.de:3005
[21:47:12] Beobachte C:\...\WTF\Account\PULSE\SavedVariables\EventHelperSync.lua
[21:47:12] WoW schreibt die Datei erst beim Ausloggen oder nach /reload.
[22:31:05] Datei hat sich geändert — lade hoch.
[22:31:06] eh-1784574000-serpentshrine-cavern: neu in der Inbox — 12 Item(s), vorgeschlagen: SSC/TK Mittwoch
[22:31:06] 1 Session(s) warten im Admin-Menü unter Historie & Loot -> Addon-Inbox auf Bestätigung.
[23:58:41] Datei hat sich geändert — lade hoch.
[23:58:42] eh-1784574000-serpentshrine-cavern: 7 Item(s) direkt zu „SSC/TK Mittwoch" ergänzt (12 bereits vorhanden)
```

### Ohne Sync-Tool

Wenn auf dem Rechner nichts laufen soll: `/ehs export` im Spiel, **Strg+A / Strg+C**, und im Admin-Menü unter **Historie & Loot → Import** einfügen. Der Server erkennt das Format von selbst.

---

## Loot-Council im Spiel

Die Council-Seite des EventHelper rechnet aus der Loot-Historie für jeden Raider einen **Bedarf** — wie lange sein letztes Item her ist, wie viel er im Vergleich zum Schnitt bekommen hat, wie viel seiner BiS-Liste noch fehlt. Genau das will man beim Verteilen im Spiel sehen, nicht in einem Browser daneben. Die Daten fliessen dafür in die Gegenrichtung:

```
   Server                              auf dem PC                                   im Spiel
   ──────                              ──────────                                   ────────
GET /api/ingest/council ─► Sync-Tool ─► CouncilData.lua in jedem installierten ─► /reload ─► Fenster (/ehc)
 (Bedarf, erhaltener Loot,  (Node)      Interface/AddOns/EventHelperSync                    + Item-Tooltip
  fehlende BiS-Teile)                   (_anniversary_, _forever_, …)
```

**Warum eine Lua-Datei?** Ein Addon kann nichts aus dem Netz holen und keine fremden Dateien lesen. Was es aber tut: beim Laden jede `.lua`-Datei ausführen, die in seiner `.toc` steht. Das Sync-Tool schreibt die Daten deshalb als `CouncilData.lua` direkt in den Addon-Ordner (im Repo liegt dort ein leerer Platzhalter). WoW liest Addon-Dateien nur beim Einloggen und bei `/reload` — neue Daten sind also **nach dem nächsten `/reload`** im Spiel.

Das sieht nur, wer das Addon hat: es wird nichts an den Raid geschickt.

### Wann geholt wird

- beim Start des Sync-Tools, danach **alle 15 Minuten**,
- nach jedem Upload,
- auf Klick: ⚙ → Jetzt ausführen → **„Council holen"**, oder `npm run council` (mit Node.js).

Geschrieben wird in **jeden** installierten Addon-Ordner, den die Suche findet — wer auf TBC Anniversary und WoW Forever raidet, hat in beiden denselben Stand. Ein fehlender Addon-Ordner wird nie angelegt. Die Datei wird erst daneben geschrieben und dann umbenannt, WoW sieht also nie eine halbe. Zeichen, die die Spielschrift nicht kennt (`–`, `…`, typografische Anführungszeichen, Emoji), werden dabei zu ASCII bzw. `?`; Umlaute bleiben.

Ein Fehler beim Holen (Server nicht erreichbar, Server noch ohne diese Route, Ordner schreibgeschützt) hält den Upload nie an. Er steht im Verlauf und in der Kachel „Loot-Council" der Oberfläche.

**Welche Kategorien, welche Filter?** Das stellt die Webseite ein, nicht das Sync-Tool (ab 1.11.0): geholt wird jede Raid-Kategorie, deren Lootsystem unter *Einstellungen → Kategorien* **Loot-Council** ist — jede genau so, wie die Loot-Council-Seite sie zeigt (Rolle, Tiers/Raids, BiS-Liste; ausgeplante Raider fehlen). Die Kachel „Loot-Council" sagt „N Kategorien · M Raider". Gibt es keine solche Kategorie, sagen das die Kachel und das Fenster im Spiel. Ab 1.14.0 fragt das Sync-Tool Version 3 an (alle Rollen, Roster-Status, Gewichtung); ein Server ohne Version 3 bekommt `?v=2` nachgeschoben (dann ohne Abzeichen und Gewichtung, nur Caster/Heiler), ein noch älterer (nur Version 1) weiter die alte Anfrage mit Kategorie/Rolle aus einer älteren Konfiguration; das Ergebnis wird als eine Kategorie geschrieben.

### Das Fenster

Ein Bereich im [Hauptfenster](#das-fenster-im-spiel): `/ehs council`, `/ehc`, der Eintrag „Loot-Council" in der Leiste, das Minimap-Menü oder Shift-Linksklick bzw. Mittelklick auf den Minimap-Knopf:

```
 │ Loot-Council                                          [ SSC/TK Mittwoch (auto) ] [?] │
 │ Stand: 05.10. 21:30, vor 2 Std.                                                       │
 │ SSC/TK Mittwoch · T5 · BiS T5 · 24 Raider                                             │
 │ (Alle)(Caster)(Heiler)(Tank)(Nahkampf)(Fernkampf)                                     │
 │  RAIDER               BEDARF                    ERHALTEN           BIS       ZULETZT  │
 │  Neuling Probe Arkan  ████████████▓▓▓▓▓▒▒░  95  0 Items · 0 Pkt    BiS -     noch nie │
 │  Gemli Shadow         ██████████▓▓▓▓▒░░░   82  3 Items · 5,5 Pkt  BiS 9/16  vor 12 T. │
 │  Messer Probe Kampf   ████████▓▓▓▓▒░       64  2 Items · 1,5 Pkt  BiS 4/17  vor 3 Std.│
 │  …                                                                  (Mausrad scrollt) │
      █ Wartezeit (45 %)   ▓ Loot-Anteil (30 %)   ▒ BiS-Lücke (10 %)   ░ Zugehörigkeit (15 %)
```

Eine kompakte Zeile pro Raider, nach Bedarf sortiert: Name in Klassenfarbe, das **Abzeichen „Probe" bzw. „Ersatz"** aus dem Roster der Kategorie (Stamm bekommt keins), die Spezialisierung, ein **Balken aus den Teilen des Bedarfs** — jeder Teil ist *Gewicht × Wert*, zusammen ergeben sie den Bedarf; mit der Gewichtung der Kategorie (Council-Daten Version 3) vier Teile mit **Zugehörigkeit**, sonst drei —, die Bedarfszahl, wie viele zählende Items er schon hat **und wie viele Punkte die zählen** („3 Items · 5,5 Pkt": Trinkets und BiS-Waffen zählen mehr, häufige Drops weniger, so wie auf der Webseite eingestellt), sein BiS-Stand und wann er zuletzt etwas bekam. Mehr steht nicht in der Zeile; der **Tooltip** einer Zeile zeigt den Roster-Status, die Teile mit Erklärung, „Dabei seit", die erhaltenen Items (neueste zuerst, mit Datum, Item-Link, Boss, Grund und Punkten) und wie viele BiS-Teile noch offen sind. Das `?` erklärt die Farben. Escape schliesst das Fenster, die Position wird gespeichert.

**Kategorie wählen:** der Knopf neben dem Titel (auf WoW Forever ein Menü, sonst schaltet Links-/Rechtsklick weiter) oder `/ehc <Name>` (Anfang des Namens genügt, `/ehc kara`). Die Wahl wird gemerkt. Betritt man eine **Raid-Instanz**, zu der genau eine Kategorie passt (Instanzname/Zone gegen die Instanzen der Raidvorlage der Kategorie), gilt diese von selbst — der Knopf zeigt dann „(auto)"; passen keine oder mehrere, bleibt die eigene Wahl. Ohne Wahl gilt die erste Kategorie. Die **Rollen-Knöpfe** in der zweiten Zeile — Alle | Caster | Heiler | Tank | Nahkampf | Fernkampf (ab 1.14.0; Jäger sind Fernkampf) — filtern innerhalb der Kategorie; zeigt die Webseite für eine Kategorie nur Caster, bleiben die anderen leer und sagen warum. Tanks, Nahkampf und Fernkampf kommen nur mit Council-Daten Version 3 (Server ab #670). `/ehs status` listet die Kategorien.

### Im Item-Tooltip

Auf jedem Item-Tooltip — Loot-Fenster, RCLootcouncils Abstimmungsfenster, Taschen, Item-Links im Chat — steht, wem das Item als **BiS fehlt**, nach Bedarf sortiert, höchstens fünf — aus der gewählten (oder zur Instanz passenden) Kategorie; ist keine gewählt, aus allen, jeder Raider einmal:

```
Loot-Council:
Gemli (Shadow) Bedarf 82 - 2 Items
Naphfß (Resto) Bedarf 64 - 3 Items
... und 3 weitere
```

Auf WoW Forever hängt das an `TooltipDataProcessor`, auf TBC Anniversary an `OnTooltipSetItem` von `GameTooltip` und `ItemRefTooltip`. Der Abschnitt steht nie doppelt in einem Tooltip.

### Vergaben seit dem letzten Sync

Die Council-Daten sind der Stand des Servers beim letzten Sync (`generatedAt`). Was danach im Raid vergeben wird, steht aber schon in der Historie von RCLootCouncil bzw. Gargul — das Addon liest sie ohnehin für den Upload. Fenster und Item-Tooltip rechnen diese Vergaben deshalb **sofort und ohne Sync oder `/reload`** mit, als vorläufige Werte (ab 1.12.0):

- **Welche Vergaben:** nur die mit Zeitstempel **nach** `generatedAt`, mit denselben Ausnahmen wie der Upload (Award-Reasons wie Bank/Entzaubern, solange *„Bank- und Entzauber-Items weglassen"* an ist; Garguls `||de||`). Dieselbe Vergabe aus RCLootCouncil **und** Gargul (gleicher Spieler, gleiches Item, höchstens 5 Minuten auseinander) zählt einmal. Der Spieler wird über den Namen ohne Realm gefunden, Gross-/Kleinschreibung egal.
- **Wie gezählt wird — wie auf dem Server:** der Grund kommt aus dem Antworttext (dieselben Muster wie `lootReasons.js`: BiS, Mainspec, Upgrade, Kleines Upgrade und Unbekanntes **zählen**; Offspec, PvP, Greed, Entzaubert, Bank nicht). Eine zählende Vergabe: Items +1, letzter Loot = jetzt (Wartezeit 0). Eine nicht zählende: „dazu N Offspec/Bank" +1. Fehlt das Item dem Raider als BiS-Teil, ist es abgehakt (BiS +1, eine Kopie bei doppelten Ringen) — ausser es wurde entzaubert oder ging in die Bank. Danach werden **Schnitt und Bedarf aller Raider** der Kategorie neu gerechnet (`needScore` des Servers: Wartezeit/30 Tage, Anteil gegen den Schnitt, BiS-Lücke, Gewichte aus den Daten) und neu sortiert.
- **Mit der Gewichtung der Kategorie (Council-Daten Version 3, ab 1.14.0) genau wie der Server:** eine zählende Vergabe zählt mit dem **Gewicht ihrer Item-Klasse** — eine Ausnahme der Kategorie vor allem, dann „BiS-Waffe", wenn die Waffe auf der BiS-Liste des Empfängers steht, sonst die Klasse des Items aus den Daten (Trinket, Waffe, Set, häufig), sonst „normal". Die Punkte wachsen um das Gewicht. Die **Wartezeit** wird nur teilweise zurückgestellt: vor der Vergabe wächst sie um die Tage seit der letzten (höchstens 30), dann wird sie mit `max(0, 1 − Gewicht)` malgenommen — ein Trinket (2) stellt ganz zurück, ein häufiger Drop (0,5) halbiert sie; danach kommen die ganzen Tage seit der Vergabe dazu. **Alle Raider** der Kategorie werden zum jetzigen Zeitpunkt gerechnet (Tage seit dem letzten Item, Zugehörigkeit aus „Dabei seit"), der Anteil gegen den Schnitt der Punkte, die Teile mit den genauen Anteilen der Webseite. Ohne neue Vergabe bleibt alles beim Stand des Servers. Ein Test rechnet das gegen Daten aus dem echten Server-Code nach (`addon-test/fixtures/council-v3-server.json`).
- **Welche Kategorie:** nennt die Vergabe eine Instanz (RCLootCouncil; bei Gargul die eigene Zonen-Zeitleiste), zählt sie in den Kategorien, deren Raidvorlage diese Instanz hat; sonst in jeder Kategorie, in der der Raider steht.
- **Sichtbar:** ein orangenes `*` hinter der Bedarfszahl bei eigenen Vergaben, ein graues, wenn sich nur der Schnitt (mit Gewichtung auch: die Tage) verschoben hat. Der Zeilen-Tooltip sagt „inkl. N Vergabe(n) seit dem letzten Sync (vorläufig)" und listet sie (mit Grund, „zählt nicht", „BiS"); die Kopfzeile „vorläufig: N Vergaben seit 05.10. 21:30". Der Item-Tooltip zeigt die neuen Zahlen und lässt Raider weg, die das Teil gerade bekommen haben.
- **Wann:** beim Öffnen des Fensters, beim Item-Tooltip (höchstens einmal pro Sekunde nachgesehen) und alle 3 Sekunden bei offenem Fenster. Nachgesehen wird nur, ob die Historien gewachsen sind; gerechnet nur dann. Ohne RCLootCouncil/Gargul ändert sich nichts.
- **Nach dem nächsten Sync** sind diese Vergaben in den Zahlen des Servers; ihr Zeitstempel liegt dann vor dem neuen `generatedAt`, und sie fallen hier von selbst wieder heraus.

Was der Server genauer weiss und das Spiel nicht: ob ein Item im Tier-/Raid-Filter der Kategorie liegt (hier zählt es immer), zu welchem Raid-Event (und damit welcher Kategorie) eine Vergabe gehört, ob jemand ein BiS-Teil wirklich trägt, und Raider, die erst durch diese Vergabe in die Kategorie kämen. Deshalb „vorläufig".

### EventHelper-Vorschlag in RCLootCouncil

Läuft in **RCLootCouncil** eine Abstimmung (ab 1.13.0), öffnet sich rechts am Abstimmungsfenster ein schmales Fenster im Stil des Loot-Council-Fensters: für jedes Item der Sitzung, wer es nach den Council-Daten **und** den Antworten in RCLootCouncil am ehesten bekommen sollte. Vergeben wird weiter in RCLootCouncil — das Fenster schickt nichts an den Raid.

```
 ┌ EventHelper-Vorschlag          [TBC Montag (auto)] [x] ┐
 │ Sitzung: 4 Items · Stand 21:48 · 1 Vergabe vorläufig *  │
 │ ─────────────────────────────────────────────────────── │
 │▌[i] Zhar'doom, Greatstaff of the Devourer      [Caster] │
 │     Vorschlag: Gemli (BiS, Bedarf 82)                   │
 │ [i] Slippers of the Seacaller                  [Heiler] │
 │     Heiler-Item, Kategorie zählt nur Caster             │
 │ ─────────────────────────────────────────────────────── │
 │ (1) Gemli Shadow                                    82  │
 │     Antwort BiS · BiS fehlt · +10 iLvl · letztes …  Bedarf│
 │ (2) Zibbo Fire                                     64*  │
 │ (3) Wlok Destro                                     71  │
 │ (4) Naphfss Balance   (grau: BiS fehlt, keine Antwort)  │
 │ Wlok hat mehr Bedarf als Zibbo, steht aber hinter       │
 │ BiS-Antworten.                                          │
 │ Reihenfolge: RCLC-Antwort, dann BiS-Lücke, dann Bedarf. │
 └─────────────────────────────────────────────────────────┘
```

- **Oben** die aktive Council-Kategorie (wie im Loot-Council-Fenster, Klick wechselt, „(auto)" in der passenden Raid-Instanz), der Stand der Daten und wie viele Vergaben seit dem Sync schon vorläufig eingerechnet sind (`*`).
- **Je Item eine Zeile:** Symbol, Name in Qualitätsfarbe, der Vorschlag (oder „Noch keine Antworten in RCLC", „Vergeben an …") und ein Schild **Caster**, **Heiler**, **Tank**, **Nahkampf**, **Fernkampf**, **Physisch** (ab 1.14.0) oder **-**. Klick auf die Zeile wählt das Item — auch in RCLootCouncil; wechselt man dort das Item, folgt das Fenster. Mehr als fünf Items: Mausrad.
- **Für das gewählte Item die Rangliste:** Platz, Name in Klassenfarbe mit Abzeichen **Probe**/**Ersatz** (Roster-Status, Council-Daten Version 3) und Spezialisierung, warum („Antwort BiS · BiS fehlt · +10 iLvl · letztes Item vor 12 Tagen", „heute 1 Item *"), rechts der Bedarf in den Farben des Council-Fensters (`*` = vorläufig). Der Tooltip einer Zeile zeigt alles ungekürzt.
- **Reihenfolge:** zuerst die Antwort in RCLootCouncil — BiS/Need/Mainspec vor Upgrade vor kleinem Upgrade vor Offspec/Greed/Transmog (grau); wer passt (auch Autopass), fehlt. In derselben Stufe zuerst, wem das Item als BiS fehlt, dann der Bedarf. Wer nicht in den Council-Daten steht, aber geantwortet hat, steht hinter den Council-Raidern derselben Stufe („nicht im Council", ohne Bedarf). Wem das Item als BiS fehlt, der aber noch nicht geantwortet hat, steht grau am Ende. Steht jemand mit mehr Bedarf weiter unten, sagt eine Zeile unter der Liste warum.
- **Welche Antwort welche Stufe ist,** liest das Addon aus dem Text der Knöpfe (dieselbe Regel wie für die Vergabegründe des Servers: „BiS", „Need", „Mainspec" → 1, „Upgrade"/„Major" → 2, „Minor"/„Kleines Upgrade" → 3, „Offspec", „Greed", „Transmog" → 4, „Pass"/„Kein Interesse" → raus). Ein eigener Knopf mit anderem Text zählt nach seiner Position (erster Knopf = Stufe 1, …, ab dem vierten Stufe 4).
- **Für welche Rolle:** steht das Item auf der BiS-Liste eines Raiders der Kategorie, zählt dessen Rolle (Caster vor Heiler vor Tank vor Nahkampf vor Fernkampf, falls mehrere es wollen); sonst die Werte des Items, in dieser Reihenfolge: Verteidigung/Ausweichen/Parieren/Blockwertung → **Tank** (auch mit Zaubermacht, Schutz-Paladin); Zaubertreffer/-krit/-tempo/Durchschlag → Caster; Heilung deutlich über Schaden → Heiler, sonst Zauberschaden → Caster; Angriffskraft, Beweglichkeit, Stärke, Waffenkunde, Rüstungsdurchschlag, Treffer/Krit für Nah-/Fernkampf → **Physisch** (nur Fernkampf-Angriffskraft → **Fernkampf**; Treffer/Krit ohne Zusatz nur, wenn keine Intelligenz/Willenskraft dabei ist); Mana-Regeneration/Willenskraft → Heiler; nur Intelligenz → Caster; fast nur Ausdauer → Tank. Marken ohne Werte bekommen „-" und trotzdem einen Vorschlag. Zeigt die Kategorie auf der Webseite nur eine Rolle, gibt es für Items einer anderen Rolle keinen Vorschlag, sondern den Hinweis, in RCLootCouncil normal abzustimmen; ein **physisches** Item passt zu Nahkampf, Fernkampf und Tank.

Das Fenster hängt am Abstimmungsfenster und wandert mit; wird das zugemacht (oder im Kampf eingeklappt), geht es mit. Findet das Addon das Abstimmungsfenster nicht, steht es frei und lässt sich ziehen. `x` schliesst es bis zur nächsten Abstimmung; `/ehs vorschlag` (oder `/ehc vorschlag`) öffnet und schliesst es von Hand. Im Hauptfenster (`/ehs`) schaltet „EventHelper-Vorschlag bei RCLootCouncil-Abstimmung" das automatische Öffnen ab.

Sehen kann es nur, wer in RCLootCouncil die Abstimmung sieht (Council-Mitglied). Getestet gegen **RCLootCouncil Classic 1.5.1** (TBC Anniversary); das Retail-RCLootCouncil hat dieselben Namen. Fehlt RCLootCouncil oder sieht seine Schnittstelle anders aus, passiert nichts.

---

## Gildenbank-Ausgabe im Spiel

Raider fragen im EventHelper Gegenstände aus dem Gildenbank-Bestand an, die Orga bestätigt sie. Was bestätigt ist, muss jemand im Spiel aus der Bank holen und weitergeben — die Liste dafür kommt auf demselben Weg wie die Council-Daten ins Spiel, und was dort abgehakt wird, geht zurück:

```
   Server                                         auf dem PC                       im Spiel
   ──────                                         ──────────                       ────────
GET  /api/ingest/guildbank/handouts ─► Sync-Tool ─► GuildBankData.lua ─► /reload ─► Fenster (/ehs bank)
POST /api/ingest/guildbank/handouts ◄─ Sync-Tool ◄─ EventHelperSyncDB.guildBankDone ◄─ abhaken, /ehs upload
```

### Wann geholt und gemeldet wird

- Geholt wird beim Start des Sync-Tools, danach **alle 5 Minuten**, nach jedem Upload, nach jedem hochgeladenen Gildenbank-Scan (der Bestand ändert sich) und nach jeder Meldung. Auf Klick: ⚙ → Jetzt ausführen → **„Ausgabeliste holen"**, oder `npm run handouts`.
- Gemeldet wird, sobald die Addon-Datei abgehakte Posten enthält, die noch nicht gemeldet sind — also nach `/ehs upload`, `/reload` oder dem Ausloggen. Höchstens 200 je Anfrage. Gemeldete Posten merkt sich das Tool (30 Tage), sie gehen nicht doppelt raus; danach holt es die Liste sofort neu, und nach dem nächsten `/reload` verschwinden sie im Spiel. Ein Fehler (Server weg, 5xx) wird nach 5 Minuten oder bei der nächsten Änderung der Datei erneut versucht. Doppelt melden schadet nicht: der Server antwortet dann mit „schon ausgegeben".

### Das Fenster

Ein Bereich im [Hauptfenster](#das-fenster-im-spiel): `/ehs bank`, `/ehb`, der eigene Gildenbank-Knopf an der Minimap, der Eintrag „Gildenbank" in der Leiste (mit der Zahl der offenen Posten), das Minimap-Menü, Strg-Linksklick auf den EventHelper-Minimap-Knopf — und **von selbst, wenn die Gildenbank geöffnet wird** und etwas offen ist (abschaltbar in den Einstellungen). Hat sie sich so von selbst geöffnet, schliesst sie sich auch mit der Bank; war das Fenster schon offen, wechselt es nur auf diesen Bereich und bleibt.

```
 │ Gildenbank-Ausgabe [Gildenbank offen]                     [ Speichern & hochladen (1) ] │
 │ Stand: 05.10. 21:30, vor 1 Std. - Pulse (Thunderstrike)                                  │
 │ 3 Posten offen - 1 abgehakt, wird beim nächsten Sync gemeldet                            │
 │ (Offen)(Alle)                                                                            │
 │     FÜR          ITEM                                  TAB          BESTAND               │
 │ [ ] Anna        [?] 3x Super Healing Potion            Tab 3           4 da               │
 │ [ ] Naphfß      [?] 2x Super Healing Potion            Tab 3         nur 1!               │
 │ [x] Zibbo       [#] 2x Bold Living Ruby (durchgestr.)  Tab 1/2        14 da               │
```

Der Bereich zeigt 13 Zeilen à 30 px mit Spaltenkopf (Mausrad scrollt, die Spur rechts zeigt die Position), Icons 24 px, Name und Gegenstand in normaler Schriftgrösse. Eine Zeile pro Posten, nach Empfänger gruppiert: Häkchen, Name in Klassenfarbe (hat der Raider keinen Charakter hinterlegt, steht sein Discord-Name in Grau), Icon, Menge und Gegenstand in Qualitätsfarbe, der Bank-Tab und wie viele da sind. Reicht der Bestand nicht, steht dort in Gelb **„nur 1!"** — offene Posten desselben Gegenstands teilen sich den Bestand der Reihe nach. Ist die Gildenbank offen und wurde bei diesem Besuch gescannt, zählt der **live** gezählte Bestand, sonst der Stand des letzten hochgeladenen Scans. Gezeigt werden die Posten der Gildenbank dieses Charakters (Client, Realm, Gilde); gibt es die nicht, die Banken dieses Clients bzw. alle, mit Hinweis in der Kopfzeile.

Abhaken legt den Posten unter `EventHelperSyncDB.guildBankDone` ab (`{ id, via = "manual", by = "Name-Realm", at }`), die Zeile wird gedimmt und durchgestrichen, „Offen" blendet sie aus. Haken wieder weg nimmt es zurück, solange es noch nicht gemeldet ist. `/ehs upload` speichert auch, wenn nur abgehakt wurde. Der Tooltip einer Zeile zeigt Zweck, wer angefragt und wer bestätigt hat, den Bestand je Tab und „Abhaken, wenn rausgegeben." bzw. den Hinweis auf die Fehlmenge.

### Aus der Gildenbank nehmen (Klick auf eine Zeile)

Ist die Gildenbank offen, nimmt ein **Klick auf eine Zeile** (nicht auf das Häkchen) den Posten aus der Bank in die Taschen, **Shift-Klick** alle offenen Posten dieses Empfängers. Genommen wird, was in den Taschen noch fehlt (was schon drin ist, zählt wie am Briefkasten mit). Abgehakt wird dabei **nichts** — das passiert beim Senden der Post oder per Häkchen.

- Die Stapel werden live aus den sichtbaren Tabs gelesen; sah der Scan oder der Server den Gegenstand in einem Tab, den der Client gerade nicht zeigt, wird der Tab erst abgefragt (`QueryGuildBankTab`).
- Reihenfolge: ein genau passender Stapel, sonst ganze kleinere Stapel, sonst wird vom kleinsten ausreichenden Stapel abgeteilt. Ganze Stapel gehen mit `AutoStoreGuildBankItem` in die Taschen, Teilmengen mit `SplitGuildBankItem` und `PickupContainerItem` in einen freien Taschenplatz. Jeder Schritt wartet, bis die Gegenstände wirklich in den Taschen sind; der gespeicherte Scan wird für den Tab neu gelesen.
- Das Tageslimit je Tab (`GetGuildBankTabInfo`, verbleibende Entnahmen; -1 = unbegrenzt) wird beachtet: es wird genommen, was geht, der Rest steht im Chat („Super Healing Potion: 1 von 2 nicht genommen - Tageslimit des Tabs erreicht."). Ohne freien Taschenplatz passiert nichts („Kein freier Taschenplatz - erst Platz schaffen."). Nie im Kampf.
- **Der Client handelt nur auf dem aktuellen Tab** (ab 1.16.3): Blizzards Gildenbank nimmt immer aus `GetCurrentGuildBankTab()`, Baganator wählt vor jedem Aufnehmen den Tab des Gegenstands, und der Server meldet Änderungen nur für den aktuellen Tab. Deshalb laufen die Schritte nach Tab gruppiert (der gezeigte zuerst); vor den Schritten eines Tabs wird er gewählt (`SetCurrentGuildBankTab` + `QueryGuildBankTab`, warten auf `GUILDBANKBAGSLOTS_CHANGED`), danach wieder der vorher gezeigte. Mit Baganator springt dessen Ansicht dabei kurz auf den Tab und zurück. Vor 1.16.3 klappte das Nehmen nur, wenn zufällig der richtige Tab gezeigt wurde.
- Danach steht in der Zeile in Grün **„in den Taschen"** und im Chat „Aus der Gildenbank genommen: 2x Bold Living Ruby"; solange es läuft, „wird geholt ...". Bei geschlossener Bank tut der Klick nichts, der Tooltip sagt „Klick bei offener Gildenbank: in die Taschen nehmen".
- **Klappt es nicht**, hört es auf, leert den Cursor und nennt die übrigen Plätze im Chat („Tab 3 Platz 1: 1x Arcane Powder (von 49, Shift-Klick teilt den Stapel)"); ist Blizzards Gildenbankfenster sichtbar und zeigt den Tab, sind sie dort gold umrandet (mit Baganator nicht – dann reichen die Chatzeilen). Davor steht, warum:
  - der Server lehnt ab (`UI_ERROR_MESSAGE` während des Nehmens): „Gildenbank lehnt ab: …" mit der Meldung des Spiels;
  - keine Antwort in der Zeit oder ein Client-Aufruf wirft einen Fehler: „Entnehmen hat nicht geklappt (…)". Der nächste Klick versucht es wieder;
  - nur ein echtes `ADDON_ACTION_BLOCKED`/`ADDON_ACTION_FORBIDDEN` für dieses Addon gilt für die ganze Sitzung („… ist auf diesem Client gesperrt") – danach nennt jeder Klick gleich die Plätze.
- **Diagnose:** die letzten 30 Schritte stehen in `EventHelperSyncDB.withdrawLog` (nach `/reload` oder Logout in `WTF\Account\<Konto>\SavedVariables\EventHelperSync.lua`): je Eintrag `t` (Zeit), `kind` (`start`, `query`, `tab`, `act`, `done`, `timeout`, `refused`, `info`, `error`, `blocked`, `stop`, `restore`), `tab`, `slot`, `cur` (aktueller Tab in dem Moment), `item`, `count`, `before`/`after` (dieser Gegenstand in den Taschen), `wait` (was nicht kam: `query`, `tab`, `slot`, `cursor`, `bags`), `reason`, `err` (Meldung des Spiels oder Fehler), `blocked`. Mit `/ehs debug` stehen dieselben Zeilen live im Chat.

Dieselbe Logik gibt es als API in `GuildBankHandouts.lua`: `EHS:GetHandouts()` (offene Posten dieses Charakters, nach Empfänger gruppiert), `EHS:MarkHandedOut(ids, via, by)`, `EHS:UnmarkHandedOut(ids)`, `EHS:IsHandedOut(id)`, `EHS:HandoutCounts()`, und `EHS:OnGuildBankEvent(fn)` in `GuildBank.lua` meldet „open", „close" und „scan".

### Ausgabe per Post (am Briefkasten)

Am Briefkasten wechselt das Fenster in den **Post-Modus** (und öffnet sich von selbst, wenn etwas offen ist — dieselbe Einstellung wie bei der Bank; es schliesst sich dann auch mit dem Briefkasten):

```
 ┌ Gildenbank-Ausgabe ──────────────────────────────────────────────────────────── [x] ┐
 │ Stand: 06.10. 19:10, vor 5 Min.                                                     │
 │ 4 Spieler offen - Gesendetes wird automatisch abgehakt            Briefkasten offen │
 │ ─────────────────────────────────────────────────────────────────────────────────── │
 │▌Thrall    [#] 2x Bold Living Ruby          in der Post               [Vorbereitet]  │
 │▌          [#] 3x Super Mana Potion                                                  │
 │ Jaina     [#] 5x Flask of Supreme Power    in den Taschen            [   Post    ]  │
 │ Uther     [#] 2x Smooth Dawnstone          fehlt 1 in den Taschen                   │
 │ Anna      [?] 1x Super Healing Potion      kein Charakter                           │
 └─────────────────────────────────────────────────────────────────────────────────────┘
```

Eine Zeile **je Spieler** mit bis zu drei Posten (sonst zwei und „+N weitere"), daneben, ob alles **in den Taschen** ist oder in Gelb **„fehlt N in den Taschen"** (Posten desselben Gegenstands teilen sich den Taschenbestand der Reihe nach). Ohne hinterlegten Charakter („kein Charakter") und bei der anderen Fraktion („andere Fraktion") gibt es keinen Knopf, ebenso wenn etwas fehlt. Der Tooltip zeigt die Posten mit Zweck und das **Porto** (30 Kupfer je Anhang, zahlt der Absender).

**„Post"** (nur ausserhalb des Kampfes):

1. wechselt auf „Nachricht senden" und füllt **Empfänger** (`Name`, auf einem anderen Realm `Name-Realm`), **Betreff** „Gildenbank: N Posten" und **Text** (Kopfzeile „Gildenbank-Ausgabe", darunter ein Posten je Zeile mit Zweck, nur Latin-1; was nicht in 500 Zeichen passt, wird zu „+N weitere"),
2. hängt genau die vorgemerkten Mengen an, Schritt für Schritt mit kurzen Pausen: ein passender Stapel wird ganz genommen, von einem grösseren wird erst die Menge in einen freien Taschenplatz abgeteilt (`SplitContainerItem`) und dann angehängt (`ClickSendMailItemButton`); jeder Schritt wartet, bis der Anhang wirklich da ist,
3. höchstens **12 Anhänge** pro Brief — passt nicht alles hinein, bleibt der Rest offen und die Zeile bietet nach dem Senden wieder „Post" an.

Danach steht in der Zeile in Gold **„in der Post"** / **„Vorbereitet"**. Das Addon ruft **nie** selbst `SendMail` auf — **Senden klickt der Spieler**. Ab 1.15.1 merken sich mehrere Zeugen Empfänger und Anhänge des abgehenden Briefs (ist das Modul Gildenbank aus, tun sie nichts), alle ohne Taint (`hooksecurefunc` / `HookScript`): der Senden-Knopf (`PreClick` sieht die Anhänge, bevor etwas rausgeht, `OnClick` danach), das globale `SendMail` (das ruft Blizzards `SendMailFrame_SendMail` auf beiden Clients auf) und `C_Mail.SendMail`, falls ein Client es hat. Sie schreiben in **einen** Schnappschuss — ein Brief, den drei Zeugen sehen, wird einmal abgehakt. Bei `MAIL_SEND_SUCCESS` werden genau die vorbereiteten Posten abgehakt, deren Gegenstände wirklich drin waren (`via = "mail"`), und der Chat meldet „Post an Thrall gesendet: 2 Posten abgehakt." plus „Der Server erfährt es erst nach /reload …". Hat kein Zeuge den Klick gesehen, gelten für den vorbereiteten Brief der zuletzt gesehene Empfänger (Empfängerfeld) und die zuletzt gesehenen Anhänge (`MAIL_SEND_INFO_UPDATE`) — nie für einen anderen Empfänger.

Still bleibt dabei nichts: wird nichts abgehakt, sagt der Chat warum — „keine vorbereitete Post erkannt" (ein Brief ohne „Post" an jemanden mit offenen Posten; ein Brief an jemand anderen bleibt still), „Post ging an … statt an …", „die Anhänge passten zu keinem vorbereiteten Posten" oder bei `MAIL_FAILED` „Post nicht gesendet".

**Speichern & hochladen** (ab 1.15.1, ab 1.16 mit diesem Wort). Der Server erfährt die Haken erst über die SavedVariables, und die schreibt WoW nur bei `/reload` oder beim Ausloggen. Solange Haken nicht auf der Platte sind, zeigt der Bereich (an Bank und Briefkasten) oben rechts den Knopf **„Speichern & hochladen (N)"** und am Briefkasten die Zeile „N Spieler offen - M abgehakt, der Server erfährt es nach /reload". Der Klick speichert und lädt die UI neu (wie `/ehs upload`), danach meldet das Sync-Tool die Haken.

**Wenn der Client das Anhängen sperrt** (offen bei WoW Forever): Wirft ein Aufruf einen Fehler, bleibt der Cursor leer oder meldet der Client `ADDON_ACTION_BLOCKED`/`ADDON_ACTION_FORBIDDEN` für dieses Addon, hört es auf. Empfänger, Betreff und Text bleiben ausgefüllt, der Chat nennt die Plätze („Tasche 1 Platz 4: 2x Bold Living Ruby (von 5, Shift-Klick teilt den Stapel)") und in den offenen Taschen sind sie gold umrandet — hineinziehen, Senden, abgehakt wird trotzdem. Das merkt sich das Addon für die Sitzung und geht beim nächsten Brief gleich so vor.

Was noch in der Gildenbank liegt, holt ein Klick auf die Zeile an der offenen Bank in die Taschen ([siehe oben](#aus-der-gildenbank-nehmen-klick-auf-eine-zeile)). Am Briefkasten hat das Fenster 6 Zeilen à 60 px mit bis zu drei Posten (Icons 18 px).

---

## Events im Spielkalender

Der Bereich **„Events"** im Hauptfenster listet die kommenden Raids und Events aus dem EventHelper (Bot, Webseite, Raid-Helper) und trägt sie auf Klick als **Gilden-Event mit Anmeldung** in den Blizzard-Kalender ein. Das Sync-Tool holt die Liste alle 15 Minuten (`EventsData.lua`), im Spiel gilt der Stand nach dem letzten `/reload`.

- **Nie automatisch:** Jede Änderung am Kalender ist ein Klick auf den Knopf der Zeile — „Im Kalender anlegen", „Aktualisieren" (Zeit oder Titel geändert) oder „Im Kalender löschen" (abgesagt oder im EventHelper gelöscht, Wort „entfällt"). Muss der Client einen Eintrag erst laden, heisst der Knopf danach „Jetzt aktualisieren" / „Jetzt löschen".
- **Nur eigene Einträge:** Das Addon schreibt ans Ende der Beschreibung die Kennung `[EH <id>]` und ändert oder löscht nur Einträge, die sie tragen. Ein gleichnamiger Eintrag ohne Kennung steht als „fremder Eintrag" in der Liste und bleibt unangetastet. „entfällt" erkennt das Addon nur für Einträge, die es selbst angelegt oder zugeordnet hat (`EventHelperSyncDB.calendarEvents`).
- **Je Client:** Ein Event mit `gameVersion` eines anderen Clients (`tbc`, `forever`) erscheint dort nicht, `classic` nie; Events ohne Angabe überall.
- **Realm-Zeit:** Datum und Uhrzeit rechnet das Addon von Unix-Sekunden in die Uhr des Realms um (`C_DateAndTime.GetCurrentCalendarTime` gegen `GetServerTime`, auf die Viertelstunde gerundet).
- **Rechte:** Ohne Gilde oder wenn der Kalender keine Events zulässt (`C_Calendar.CanAddEvent`) bleiben die Knöpfe gesperrt; der Tooltip sagt warum. `CanEditGuildEvent` sperrt nicht: Auf WoW Forever meldet es selbst für den Gildenleiter `false`. Fehlt einem Rang das Recht, meldet der Server das beim Anlegen (Chat „Kalender: …“).
- Die Zahl an der Leiste zählt die Zeilen mit offenem Klick. Der Knopf „Kalender öffnen" öffnet den Blizzard-Kalender. Ist der Stand älter als drei Tage, wird die Stand-Zeile rot.

---

## Fehlersuche

| Symptom | Ursache / Abhilfe |
|---|---|
| `/ehs` meldet „RCLootcouncil nicht geladen" | Das Addon ist im AddOn-Menü deaktiviert, oder es wurde noch nie Loot damit vergeben. |
| **„findet nichts zum Hochladen"** | **`/ehs diag` im Spiel** — die Ausgabe sagt an jeder Stufe, was gefunden wurde (siehe unten). |
| `/ehs` findet 0 Items | Der Loot ist älter als das Export-Fenster. `/ehs days 60` |
| Sync-Tool: „Keine EventHelperSync.lua gefunden" | Erstens: war das Addon im Spiel schon einmal geladen? Falls ja, listet die Oberfläche die durchsuchten Orte auf — ist dein WoW-Ordner nicht dabei, ihn unter **„Pfad selbst angeben"** eintragen. Der blosse WoW-Ordner genügt. |
| Der Upload-Knopf taucht nicht auf | Es liegt nichts Ungespeichertes an — `/ehs` zeigt den Stand. Oder er wurde per `/ehs button` abgeschaltet. |
| Minimap-Knopf ist weg | `/ehs minimap` schaltet ihn wieder ein, den Gildenbank-Knopf `/ehs bankbutton`. |
| Ein Raid-Abend wird nicht hochgeladen | Wurde er per ✕ neben der Zeile abgewählt? Abgewählte Abende bleiben abgewählt und tauchen in „Bereit zum Hochladen" nicht mehr auf. |
| Die Oberfläche öffnet sich nicht | Die `.exe` noch einmal doppelklicken — läuft sie schon, öffnet das ihr Fenster erneut. Die Adresse samt Schlüssel steht außerdem in `~/.eventhelper-sync.running.json` und lässt sich von Hand aufrufen (ohne den Schlüssel antwortet sie mit 403). Öffnet sich statt des eigenen Fensters ein Edge-Fenster mit Titelleiste, fehlt WebView2 oder es ließ sich nicht starten; der Grund steht dann in `%LOCALAPPDATA%\EventHelperSync\window.log`. Kein installierter Edge/Chrome gefunden: das Fenster öffnet sich dann als normaler Browser-Tab statt chromelos — technisch dieselbe Seite. Scheitert der Start ganz, sagt ein Fehlerdialog warum. |
| Knopf ist grau | Du bist im Kampf. Nach dem Kampf wird er wieder klickbar. |
| Loot-Council: „Noch keine Council-Daten" | Läuft das Sync-Tool, und steht in seiner Kachel „Loot-Council" „… Raider"? Danach im Spiel `/reload` — Addon-Dateien liest WoW nur beim Laden. |
| Kachel: „kein Addon-Ordner gefunden" | Das Addon liegt nicht unter `<WoW>/<Variante>/Interface/AddOns/EventHelperSync`, oder WoW an einem Ort, den die Suche nicht kennt — unter ⚙ „Pfad selbst angeben". |
| Kachel Loot-Council: „Der Server kennt noch keine Council-Daten" | Der EventHelper ist älter als diese Funktion (Route `GET /api/ingest/council` fehlt). |
| Loot-Council: „neuer als dieses Addon" | Sync-Tool und Server sprechen eine neuere Version des Formats — das Addon aktualisieren. |
| SmartScreen blockiert die `.exe` | Die Datei ist nicht signiert. „Weitere Informationen" → „Trotzdem ausführen", oder Weg (b) mit Node benutzen. |
| Sync-Tool: „API-Token unbekannt oder zurückgezogen" | Token wurde im Menü gelöscht, oder falsch kopiert. Neu erstellen und im Fenster unter ⚙ eintragen (mit Node: `npm run init`). |
| Sync-Tool: „… nicht erreichbar" | `baseUrl` prüfen (mit `https://` und Port), Server erreichbar? |
| WoW an einem ungewöhnlichen Ort installiert | In `~/.eventhelper-sync.json` `savedVariablesPath` direkt auf die Datei zeigen lassen. |
| In der Inbox steht „mehrere Raids an diesem Tag" | Zwei Raid-Helper-Events am selben Tag — das Event in der Auswahlliste selbst wählen. |
| Gildenbank-Post gesendet, auf der Webseite aber noch offen | Im Spiel ist sie abgehakt (Chat: „… Posten abgehakt"), der Server erfährt es erst nach `/reload`: „Speichern & hochladen" in der Gildenbank-Ausgabe oder `/ehs upload`, dann meldet das Sync-Tool die Haken. Sagt der Chat „nichts abgehakt", steht dort der Grund (nicht über „Post" vorbereitet, anderer Empfänger, Anhänge passten nicht). |

### `/ehs diag` — warum findet er nichts?

„Nichts zum Hochladen" hat mehrere mögliche Ursachen, die von aussen gleich aussehen. Der Befehl geht die Kette Stufe für Stufe durch und zählt, statt zu raten:

```
[EventHelper] --- Diagnose ---  (Addon 1.1.1)
[EventHelper] RCLootcouncil
[EventHelper]   LibStub/Ace:      da
[EventHelper]   Addon geladen:    ja
[EventHelper]   Quelle:           GetHistoryDB()
[EventHelper]   Spieler/Einträge: 12 / 143
[EventHelper]   ältester/jüngster: 04.06.2026 20:41  bis  02.08.2026 22:58
[EventHelper] Gargul
[EventHelper]   GargulDB:         da
[EventHelper]   Tabellen:         AwardHistory(37), GDKP(2), Settings(0)
[EventHelper]   AwardHistory:     da
[EventHelper]   Einträge:         37  davon mit Zeitstempel: 37
[EventHelper] Zeitraum
[EventHelper]   eingestellt:      21 Tage, also alles ab 13.07.2026 15:32
[EventHelper]   im Zeitraum:      18 Vergabe(n)
[EventHelper]   davon RCLC/Gargul: 11 / 7
[EventHelper] Raid-Abende
[EventHelper]   gebildet:         3
[EventHelper]   [dabei]     02.08.2026 — Tempest Keep, 7 Item(s)
[EventHelper]   [abgewählt] 30.07.2026 — Karazhan, 4 Item(s)
[EventHelper] Export
[EventHelper]   landet in der Datei: 2 Session(s), 14 Item(s)
```

Woran man was erkennt:

| Zeile | Bedeutung |
|---|---|
| `Addon geladen: nein` / `GargulDB: fehlt` | Das Loot-Addon ist im AddOn-Menü nicht aktiv. |
| `vorhanden: … <- passt nicht` | RCLootcouncils Historie liegt unter einem anderen Fraktion/Realm-Schlüssel als erwartet — die tatsächlich vorhandenen werden mit ausgegeben. |
| `AwardHistory: fehlt`, aber `Tabellen:` zeigt andere | Gargul legt seine Historie in dieser Version woanders ab. |
| `Einträge: 0` | Die Historie ist leer (frisch geleert?). |
| `im Zeitraum: 0 Vergaben`, obwohl Einträge da sind | Der Loot ist älter als der eingestellte Zeitraum → `/ehs days 60`. |
| `[abgewählt]` | Dieser Abend wurde im Fenster abgewählt und wird nicht hochgeladen. |
| `landet in der Datei: nichts` | Am Ende bleibt nichts übrig — die Zeile darüber sagt, warum. |

---

## Entwicklung

```bash
cd sync
npm test          # Jest: Lua-Parser, Uploader, Council-Daten, Oberfläche
npm run lint

cd ../addon-test
npm install
npm test          # Lua-Specs des Addons (fengari) + Latin-1-Prüfung, danach flavors/ (TBC Anniversary und WoW Forever)
```

`addon-test/` führt die Addon-Dateien in **fengari** (Lua 5.3 in JavaScript) gegen eine nachgebaute WoW-API (`mock/wow.lua`) aus — übernommen aus den Test-Harnessen von DuoLevel und ProfessionKit. Der Ordner ist bewusst eigenständig: er ist weder Abhängigkeit des Sync-Tools noch Teil des Addon-Zips. Jeder Spec in `addon-test/spec/` läuft in einem frischen Lua-Zustand, richtet erst den Client ein (welche Events er kennt, `WOW_PROJECT_ID`, Gildenbank) und ruft dann `loadAddon()` auf. Dazu prüft der Lauf, dass kein Text im Addon Zeichen ausserhalb von Latin-1 enthält (die Spielschrift zeigt dafür nur Kästchen).

Der Lua-Parser (`sync/lib/luaParser.js`) führt die SavedVariables **nicht** als Code aus, sondern liest sie als Daten — in dem Verzeichnis schreibt jedes beliebige Addon.

`addon-test/flavors/` (zweiter Teil von `npm test`) lädt alle Dateien der `.toc` vorab gegen eine eigene nachgebaute WoW-API (`flavors/mock/wow.lua`) — einmal Classic-artig (TBC Anniversary: `GetItemInfo`, `UIDropDownMenu`, `OnTooltipSetItem`) und einmal Retail-artig (WoW Forever: nur `C_Item`/`C_AddOns`, `TooltipDataProcessor`, `MenuUtil`, unbekannte Ereignisse werfen, ohne die Classic-Vorlagen). Die Council-Daten dafür schreibt der echte Serializer aus `sync/lib/council.js`. Für Version 3 kommen sie sogar vom echten Server-Code: `addon-test/fixtures/council-v3-server.json` hat `councilRoster()` + `councilSyncPayloadV3()` des EventHelper mit nachgebauten Daten erzeugt — samt einer Vergabe nach dem Sync und den Zahlen, die der Server mit ihr rechnet; `flavors/spec/council-v3.spec.lua` prüft, dass das Addon beides genau trifft. Neu erzeugen: `addon-test/fixtures/council-v3-server.gen.test.js` nach `test/web/loot/` des Server-Repos kopieren und dort `COUNCIL_V3_FIXTURE=<Pfad zur json> npx jest test/web/loot/council-v3-server.gen.test.js` laufen lassen (die Datei danach wieder löschen). Vorher prüft `latin1.js`, dass jeder String im Addon nur Zeichen enthält, die die Spielschrift darstellen kann (kein `→`, `–`, `…`, keine typografischen Anführungszeichen). Der Ordner liegt bewusst neben `addon/EventHelperSync`, nicht darin — er kommt nicht ins Release-Zip.

> Ist der Addon-Ordner im Spiel per Junction mit diesem Repo verbunden, überschreibt das Sync-Tool die eingecheckten Platzhalter `CouncilData.lua`, `GuildBankData.lua` und `EventsData.lua`. Damit `git status` sauber bleibt: `git update-index --skip-worktree addon/EventHelperSync/CouncilData.lua addon/EventHelperSync/GuildBankData.lua addon/EventHelperSync/EventsData.lua`.

### Das Format

Addon, Sync-Tool und Server sprechen `eventhelper-loot` Version 1. Serverseitig liegt es in `src/utils/lootImport.js` (`parseEventHelperSessions`). Wird es geändert, muss die Version auf **beiden** Seiten mitwachsen — der Server lehnt einen Payload mit höherer Version ab, statt ihn halb zu lesen.

```jsonc
{
  "format": "eventhelper-loot",
  "version": 1,
  "generatedAt": 1784581200,      // Unix-Sekunden
  "realm": "Thunderstrike",
  "reporter": "Gemli-Thunderstrike",
  "client": { "addon": "1.0.0", "sync": "1.0.0" },
  "sessions": [{
    "sessionId": "eh-1784574000-serpentshrine-cavern",  // stabil über Re-Uploads
    "startedAt": 1784574000,
    "endedAt": 1784581200,
    "instance": "Serpentshrine Cavern",
    "items": [{
      "source": "rclc",            // "rclc" | "gargul" — bleibt der Dedup-Schlüssel
      "rawId": "1784574268-1",     // RCLootcouncils id bzw. Garguls checksum
      "itemId": 29920,
      "itemName": "Phoenix-Ring of Rebirth",
      "player": "Naphfß-Thunderstrike",
      "class": "SHAMAN",
      "response": "Off Spec",
      "offspec": true,
      "boss": "Lady Vashj",
      "instance": "Serpentshrine Cavern",
      "note": "",
      "replacedGear": ["Ancestral Ring of Conquest"],
      "awardedAt": 1784574268,
      "awardedBy": "Gemli-Thunderstrike",
      "gdkpCost": 15000            // nur Gargul; reist mit, wird noch nicht ausgewertet
    }]
  }]
}
```

#### Gildenbank: `eventhelper-guildbank` Version 1

Öffnet jemand mit dem Addon die Gildenbank, liest `GuildBank.lua` alle sichtbaren Tabs nacheinander aus (der Server drosselt die Abfragen) und legt **nur den letzten Scan** unter `EventHelperSyncDB.guildBank` ab. Im Chat steht danach „Gildenbank gescannt: X Tabs, Y Gegenstände" — auf die Platte kommt der Scan wie der Loot erst mit `/ehs upload`, `/reload` oder dem Ausloggen. Im Kampf wird nicht gescannt.

Das Sync-Tool lädt den Scan per `POST /api/ingest/guildbank` (dasselbe Token) hoch, sobald sein `scannedAt` neuer ist als der zuletzt angenommene Scan **dieser** Gildenbank. Der Schlüssel einer Gildenbank ist `client.project` + `guild.realm` + `guild.name`; den Stand je Schlüssel merkt sich das Tool in `~/.eventhelper-sync.json` (`guildBankUploads`). Schlägt der Upload fehl, steht das im Verlauf und im Fenster, und das Tool versucht es nach 5 Minuten oder bei der nächsten Änderung der Datei erneut — der Loot-Upload läuft davon unberührt weiter.

```jsonc
{
  "format": "eventhelper-guildbank",
  "version": 1,
  "generatedAt": 1784574100,          // Unix-Sekunden
  "client": { "project": "tbc", "build": "2.5.5" },   // project: "tbc" | "forever" | "classic"
  "guild": { "name": "Pulse", "realm": "Thunderstrike", "faction": "Alliance" },
  "scannedBy": "Gemli-Thunderstrike",
  "scannedAt": 1784574100,            // Unix-Sekunden, Ende des Scans
  "money": 123456789,                 // Kupfer
  "tabs": [{
    "index": 1,                       // Tab-Nummer im Spiel; nicht sichtbare Tabs fehlen
    "name": "Mats",
    "items": [{ "itemId": 22445, "count": 20, "slot": 1 }]   // slot 1-98, ein Eintrag je Stapel
  }]
}
```

`client.project` kommt aus `WOW_PROJECT_ID` (5 = TBC, 1 = Forever/Retail, 2 = Classic Era), ersatzweise aus der Interface-Nummer. `build` ist die Versionsnummer aus `GetBuildInfo()`.

### Das Council-Format

Für die Gegenrichtung sprechen Server, Sync-Tool und Addon `eventhelper-council` **Version 3** (ab 1.14.0; davor Version 2). Serverseitig liefert es `GET /api/ingest/council?v=3` (ohne `category`) im Repo `d:/programming/eventhelper` (`docs/loot-import.md`, „Council-Daten v3", Hülle `{ data }`, Fehler `{ error: { code, message } }`, Token wie beim Upload). Wird es geändert, muss die Version auf **beiden** Seiten mitwachsen — das Sync-Tool lehnt eine höhere Version ab, statt sie halb zu schreiben, und das Addon zeigt dann einen Hinweis statt halber Daten.

**Version 3** ist Version 2 (unten) mit diesen Ergänzungen:

```jsonc
{
  "format": "eventhelper-council",
  "version": 3,
  "generatedAt": 1791397800,
  "weights": { … },                     // = die weights der ersten Kategorie, nur der Bequemlichkeit halber
  "categories": [{
    "id": "c1", "name": "SSC/TK Mittwoch", "lootSystem": "lootcouncil", "filter": { "role": "", … }, "instances": [ … ],
    "avgLootCount": 1.5,
    "avgLootPoints": 2.3,
    // Die Gewichtung der Kategorie (ihre eigene, sonst die des Servers):
    "weights": {
      "drought": 33, "share": 29, "need": 14, "tenure": 24,   // in %, gerundet: Balken und Legende
      "shares": { "drought": 0.3333333333333333, "share": 0.2857142857142857, "need": 0.14285714285714285, "tenure": 0.23809523809523808 },
      "droughtDays": 30,                // Deckel der Wartezeit
      "tenureDays": 60,                 // ab so vielen Tagen ist die Zugehörigkeit voll
      "scope": "category"               // "global" = die des Servers
    },
    "itemWeights": {
      "classes": { "trinket": 3, "bisWeapon": 2, "weapon": 1.5, "set": 1, "normal": 1, "frequent": 0.5 },
      "overrides": { "30099": 2.5 }     // Ausnahmen je Item-ID
    },
    "itemClasses": { "30626": "trinket", "30082": "weapon", "30245": "set", "30021": "frequent" },   // "normal" fehlt
    "raiders": [{
      "key": "messer", "character": "Messer", "classFile": "ROGUE", "specLabel": "Kampf-Schurke",
      "role": "melee",                  // "caster" | "healer" | "tank" | "melee" | "ranged"
      "need": 44, "parts": { "drought": 34, "share": 36, "need": 100, "tenure": 33 },
      …,                                // die übrigen Felder von Version 2, items[] dazu mit "weight", "weightClass"
      "status": "trial",                // "core" | "trial" | "bench" | "" (Kategorie ohne Roster)
      "lootPoints": 1.5,
      "droughtDays": 10.1,              // die Wartezeit, mit der der Server gerechnet hat (eine Nachkommastelle)
      "droughtBase": 9.083333,          // der Zähler direkt nach der neuesten zählenden Vergabe (30 ohne Vergabe)
      "joinedAt": 1789669800,           // „dabei seit", 0 = unbekannt
      "tenureDays": 20,
      "bisWeapons": [30082, 32027, 29949]   // Waffen auf seiner BiS-Liste: für ihn "bisWeapon"
    }]
  }]
}
```

- `itemClasses` sind die Drops der Instanzen der Raidvorlage der Kategorie, **ohne** den Teil, der vom Empfänger abhängt (eine Waffe steht als `weapon` da) und ohne Ausnahmen. Das Addon nimmt: Ausnahme > `bisWeapon` (Waffe in `bisWeapons` des Empfängers) > `itemClasses` > `normal` — die Reihenfolge von `itemWeights.js` des Servers.
- Eine Vergabe nach `generatedAt` rechnet das Addon damit genau wie der Server: Punkte `+ Gewicht`; Wartezeit `D = min(30, droughtBase + Tage seit lastAwardAt)` (ohne Vergabe 30), `D × max(0, 1 − Gewicht)`, danach `+ ganze Tage seit der Vergabe`, gedeckelt, eine Nachkommastelle; Anteil `(Schnitt − Punkte) / max(1, Schnitt)` über die Punkte aller Raider der Kategorie; Zugehörigkeit `min(1, ganze Tage seit joinedAt / tenureDays)`; Bedarf `Σ shares × Teil`.
- **Ältere Server:** antwortet einer auf `?v=3` mit Version 1 (er kennt den Wert nicht) oder 404, fragt das Sync-Tool `?v=2` nach, dann die alte Anfrage. Es schreibt immer Version 3: eine ältere Antwort mit `fromVersion` (1 oder 2), die neuen Raider-Felder mit gleichbedeutenden Vorgaben (`status: ""`, `lootPoints` = `lootCount`, `parts.tenure: 0`, `droughtDays` = Tage seit dem letzten Item, gedeckelt, `joinedAt: 0`, `tenureDays: 0`, `bisWeapons: []`) und **ohne** `weights`/`itemWeights`/`itemClasses` je Kategorie — eine solche Kategorie rechnet das Addon wie bisher (drei Teile, ein Item = 1), ohne Abzeichen. Das Addon liest Version 1, 2 und 3.
- Unbekannte Item-Klassen, kaputte Ausnahmen und unbekannte Status lässt das Sync-Tool weg; Zeichen ausserhalb Latin-1 (`–` in einer Spezialisierung) werden wie überall zu ASCII bzw. `?`.

Version 2 ist eine Liste von Kategorien (nur die mit Lootsystem Loot-Council, sonst `[]`), jede mit den Filtern der Webseite und einer Raider-Liste in der Form von Version 1 (plus `key`):

```jsonc
{
  "format": "eventhelper-council",
  "version": 2,
  "generatedAt": 1791234567,
  "weights": { "drought": 50, "share": 40, "need": 10 },
  "categories": [{
    "id": "1234567890",                 // im Addon gemerkt: EHS.db.settings.councilCategory
    "name": "SSC/TK Mittwoch",          // das Sync-Tool nimmt Emoji heraus
    "lootSystem": "lootcouncil",
    "filter": { "role": "caster", "tiers": ["t5"], "contents": [], "bisTier": "t5", "bisTierDerived": false, "version": "tbc" },
    "instances": [{ "id": "ssc", "name": "Höhle des Schlangenschreins", "short": "SSC", "zoneNames": [] }],   // für die Auto-Wahl
    "avgLootCount": 3.4,
    "raiders": [{ "key": "gemli", "character": "Gemli", … }]   // wie unten
  }]
}
```

Antwortet ein älterer Server auf `?v=2` mit Version 1 (oder 404), stellt das Sync-Tool die alte Anfrage `?category=&role=` (aus der Konfiguration) und schreibt das Ergebnis als eine Kategorie in der Form von Version 3 (`fromVersion = 1`). Das Addon versteht alles, auch eine Version-1- oder Version-2-Datei eines älteren Sync-Tools. Version 1 (`role` dort nur `"caster"` | `"healer"`):

```jsonc
{
  "format": "eventhelper-council",
  "version": 1,
  "generatedAt": 1791234567,          // Unix-Sekunden, wie alle Zeiten hier
  "filter": { "category": "", "categoryName": "", "role": "", "bisTier": "t6", "bisTierDerived": true },
  "categories": [{ "id": "123", "name": "SSC/TK Mittwoch" }],   // Auswahl im Sync-Tool
  "weights": { "drought": 50, "share": 40, "need": 10 },        // Gewichte in Prozent
  "avgLootCount": 3.4,
  "raiders": [{                       // Bedarf absteigend, dann Name
    "character": "Gemli",
    "classFile": "PRIEST",            // RAID_CLASS_COLORS-Schlüssel, "" wenn unbekannt
    "specLabel": "Shadow",
    "role": "caster",                 // "caster" | "healer"
    "need": 82,                       // 0..100
    "parts": { "drought": 100, "share": 60, "need": 40 },   // je 0..100, ungewichtet
    "lootCount": 2, "lootTotal": 5, "otherCount": 1,
    "lastAwardAt": 1791000000,        // 0 = noch nie
    "daysSinceLoot": 12,              // -1 = noch nie
    "bis": { "tier": "t6", "source": "wowsims", "owned": 9, "total": 16, "missing": [30000, 30001] },
    "items": [{ "itemId": 30000, "itemName": "…", "awardedAt": 1791000000,
                "boss": "Lady Vashj", "reason": "Main Spec", "event": "SSC/TK Mittwoch" }]   // neueste zuerst, höchstens 25
  }]
}
```

Das Sync-Tool schreibt daraus `CouncilData.lua` — dieselbe Struktur als Lua-Tabelle, Arrays als Sequenzen:

```lua
-- Generated by EventHelper Sync 1.14.0 at 2026-10-05T19:30:00.000Z. Do not edit; it is overwritten.
EventHelperSync_Council = {
  format = "eventhelper-council",
  version = 3,
  categories = { ... },
  ...
}
```

### Das Ausgabe-Format

`eventhelper-guildbank-handouts` Version 1, serverseitig `GET`/`POST /api/ingest/guildbank/handouts` (Repo `d:/programming/eventhelper`, `docs/loot-import.md`, „Ausgabeliste für das Addon"). Auch hier lehnt das Sync-Tool eine höhere Version ab. Das Sync-Tool schreibt die Antwort als `GuildBankData.lua` mit der globalen Variable `EventHelperSync_GuildBankHandouts`:

```jsonc
{
  "format": "eventhelper-guildbank-handouts", "version": 1, "generatedAt": 1791294674,
  "banks": [{                          // auch Banken ohne Posten, damit das Addon die Liste leeren kann
    "key": "tbc:spineshatter:die gilde", "gameVersion": "tbc", "realm": "Spineshatter", "guild": "Die Gilde",
    "faction": "Alliance", "scannedAt": 1791000000,
    "handouts": [{
      "id": "ad8f943938a6", "itemId": 24027, "name": "Bold Living Ruby",
      "icon": "inv_jewelcrafting_livingruby_03",   // "" = unbekannt
      "quality": 3,                                // -1 = unbekannt
      "amount": 2, "purpose": "Gruul",
      "character": { "name": "Zibbo", "realm": "Spineshatter", "faction": "Alliance", "classFile": "PRIEST" },  // null = kein Charakter
      "requestedBy": "Anna", "requestedAt": 1791294665, "confirmedBy": "Arthas", "confirmedAt": 1791294665,
      "inBank": 14,
      "tabs": [{ "index": 1, "name": "Edelsteine", "count": 10 }]
    }]
  }]
}
```

Zurück geht `POST { "done": [{ "id", "via": "manual" | "mail", "by": "Name-Realm", "at": <Unix-Sekunden> }] }` mit höchstens 200 Einträgen; die Antwort teilt jede id in `ok`, `duplicate`, `notConfirmed` oder `unknown` — jede davon gilt als erledigt. Die gemeldeten ids merkt sich das Tool in `~/.eventhelper-sync.json` (`guildBankDoneReported`).

### Das Event-Format

`eventhelper-events` Version 2 (Version 1 wird weiter gelesen), serverseitig `GET /api/ingest/events` (Token wie beim Upload). Die Antwort enthält die Events von jetzt − 6 Stunden bis + 28 Tage, aufsteigend nach Start, abgesagte mit `cancelled: true`; gelöschte fehlen. Das Sync-Tool lehnt eine Version über 2 ab, sortiert noch einmal (Start, dann id) und schreibt `EventsData.lua` mit der globalen Variable `EventHelperSync_Events`:

```jsonc
{
  "format": "eventhelper-events", "version": 2,
  "generatedAt": 1791236400,           // Unix-Sekunden (der Server schickt ISO)
  "syncVersion": "1.20.2",
  "events": [{
    "id": "eh-123",                    // "eh-<id>" oder "rh-<id>" (Raid-Helper), wird zur Kennung [EH eh-123]
    "title": "Karazhan Mittwoch",
    "startTime": 1791410400,           // Unix-Sekunden
    "endTime": 1791421200,             // oder null (dann zählt Start + 3 Stunden)
    "leader": "Arthas",                // "" = keine Leitung
    "signups": 9,                      // oder null
    "cancelled": false,
    "category": "Raid", "server": "Thunderstrike",   // "" = nicht anzeigen
    "gameVersion": "tbc",              // "tbc" | "forever" | "classic" | "" (kleingeschrieben)
    "url": "https://...",
    "invites": {                       // optional (Version 2): nur für den Schlüssel der Raidleitung
      "group": "Raid 1",               // "" = nur ein Raid; jeder Raid hat seinen eigenen Termin (eigene id)
      "chars": [{ "name": "Devi Res", "class": "MAGE" }]   // Setup-Reihenfolge, ohne Bank und Abmeldungen
    }
  }]
}
```

Version 2 liefert der Bot nur auf Anfrage: Das Sync-Tool ruft `GET /api/ingest/events?v=2` ab, ohne `?v` antwortet der Bot weiter mit Version 1 ohne `invites`.

Der Kalender-Titel ist der Event-Titel, auf 31 Byte gekürzt (an einer Zeichengrenze). Die Beschreibung lautet „Angelegt von EventHelper. Anmeldung im Discord oder auf der Website[, Leitung: <Name>]. [EH <id>]".

Mit `invites` lädt das Addon die Setup-Chars beim Anlegen gleich in den Kalender-Termin ein (`C_Calendar.EventInvite`, höchstens 99 neben dem eigenen Char, der eigene Char wird übersprungen). Steht der Termin schon, heißt der Knopf „Setup einladen": er öffnet den Termin, liest die Einladungsliste und lädt nur die fehlenden Chars nacheinander ein (alle 0,5 s, wartet bei `CALENDAR_ACTION_PENDING`). Im Kampf passiert nichts. Am Ende steht im Chat „N eingeladen, M schon eingeladen, K fehlgeschlagen". In Gruppen lädt das Addon niemanden ein.

### Aufbau des Addons

| Datei | Aufgabe |
|---|---|
| `Core.lua` | Ereignisse, Slash-Befehle, Neuaufbau des Exports, `FlushAndReload()` |
| `Modules.lua` | Module an/aus (`ModuleOn`, `SetModule`), die Abfrage beim ersten Einloggen |
| `UIKit.lua` | die Bausteine aller Fenster: Rahmen mit Titelleiste, Knöpfe, Schalter, Chips, − / +, Auswahl, Etiketten, Spaltenkopf, Bildlaufspur, Karten |
| `MainWindow.lua` | das Hauptfenster mit der Leiste; Bereiche melden sich mit `EHS:RegisterPage` an, `ShowMain` / `ToggleMain` |
| `Zones.lua` | Zeitleiste der besuchten Raid-Instanzen (für Gargul-Loot ohne Instanz) |
| `Collect.lua` | beide Historien auslesen und auf eine Zeilenform bringen |
| `Sessions.lua` | Zeilen zu Raid-Abenden bündeln |
| `Export.lua` | Envelope bauen (ohne abgewählte Abende), JSON kodieren |
| `GuildBank.lua` | Gildenbank beim Öffnen scannen (TBC: `GUILDBANKFRAME_OPENED`, Forever: `PLAYER_INTERACTION_MANAGER_FRAME_SHOW`), letzter Scan nach `EventHelperSyncDB.guildBank` |
| `Button.lua` | Upload-Knopf: erscheint bei ungespeichertem Loot, Klick löst den Reload aus |
| `Minimap.lua` | Knopf an der Minimap, mit Hinweisring bei Ungespeichertem; der Gildenbank-Knopf daneben |
| `LootPage.lua` | Bereich Loot-Sync: Haupthandlung, drei Zahlen, Filter, Raid-Abende zum Abwählen |
| `SettingsPage.lua` | Bereich Einstellungen: Module, ein Block pro Modul, Allgemein |
| `UI.lua` | Kopierbox hinter `/ehs export` |
| `CouncilData.lua` | Platzhalter; das Sync-Tool überschreibt ihn mit den Council-Daten |
| `Council.lua` | Council-Logik ohne Fenster: Daten prüfen, Item → Raider, denen es fehlt, Vergaben seit dem Sync vorläufig dazurechnen (Zählregel und Bedarfsformel des Servers; mit Gewichtung der Kategorie Item-Klassen, Teil-Rückstellung der Wartezeit, Zugehörigkeit), Rollen, Roster-Abzeichen, Texte und Farben |
| `CouncilUI.lua` | Bereich Loot-Council, Item-Tooltip, `/ehc` |
| `RCLCSuggest.lua` | EventHelper-Vorschlag ohne Fenster: Antwort-Stufen, Rolle des Items (Caster/Heiler/Tank/Nahkampf/Fernkampf/Physisch/-), Rangliste und Texte je Item |
| `RCLCSuggestUI.lua` | EventHelper-Vorschlag neben RCLootCouncils Abstimmung: Haken ins Abstimmungs-Modul, Andocken, `/ehs vorschlag` |
| `GuildBankData.lua` | Platzhalter; das Sync-Tool überschreibt ihn mit der Gildenbank-Ausgabeliste |
| `GuildBankHandouts.lua` | Ausgabe-Logik ohne Fenster: Daten prüfen, Banken dieses Charakters, Bestand und Fehlmenge, Abhaken (`guildBankDone`), API für die Post-Ausgabe |
| `GuildBankMail.lua` | Ausgabe per Post: Briefkasten erkennen, Taschen zählen, Brief ausfüllen und Anhänge planen/anhängen, Fallback bei gesperrtem Anhängen, Senden sehen (Senden-Knopf, `SendMail`, `C_Mail.SendMail`), Abhaken bei `MAIL_SEND_SUCCESS` |
| `GuildBankWithdraw.lua` | Aus der Gildenbank nehmen (Klick auf eine Zeile): Stapel live lesen, planen (Tageslimit), `AutoStoreGuildBankItem` / `SplitGuildBankItem`, Fallback bei Sperre |
| `GuildBankUI.lua` | Bereich „Gildenbank-Ausgabe", `/ehs bank`, `/ehb`, öffnet sich mit der Gildenbank und am Briefkasten (Post-Modus) |
| `EventsData.lua` | Platzhalter; das Sync-Tool überschreibt ihn mit den kommenden Events |
| `Events.lua` | Kalender-Logik ohne Fenster: Daten prüfen, Versionsfilter, Realm-Zeit, Kalender lesen und zuordnen (`calendarEvents`), Zustände, Rechte, Anlegen/Aktualisieren/Löschen per Klick |
| `EventsUI.lua` | Bereich „Events": Liste, Tooltips, Stand-Zeile, Leerzustände, Zahl an der Leiste |

Und im Sync-Tool:

| Datei | Aufgabe |
|---|---|
| `lib/luaParser.js` | SavedVariables als Daten lesen, nicht als Code ausführen |
| `lib/wowPaths.js` | die Addon-Datei über alle Client-Varianten und Accounts finden, ebenso die installierten Addon-Ordner |
| `lib/uploader.js` | eine Session pro Anfrage hochladen; Gildenbank-Scan lesen und hochladen |
| `lib/council.js` | Council-Daten holen, prüfen, als `CouncilData.lua` in jeden Addon-Ordner schreiben |
| `lib/guildbankHandouts.js` | Ausgabeliste holen, prüfen, als `GuildBankData.lua` schreiben; abgehakte Posten lesen und melden |
| `lib/events.js` | kommende Events holen, prüfen, als `EventsData.lua` in jeden Addon-Ordner schreiben |
| `lib/runner.js` | der laufende Betrieb samt Zustand (letzter Upload, Fehler, Verlauf, Gildenbank, Council, Ausgabeliste, Events) |
| `lib/appWindow.js` | das chromelose Edge/Chrome-Fenster, Hinweisdialoge der `.exe` |
| `lib/instance.js` | höchstens eine laufende Instanz; ein zweiter Start öffnet deren Fenster |
| `lib/webui.js` | der lokale HTTP-Server hinter der Oberfläche |
| `lib/webui-page.js` | die Seite als eine Zeichenkette — kein Build-Schritt, packt sich mit |
| `lib/webui-icons.js` | die WoW-Icons der Kacheln als Daten-URIs (das Fenster lädt nichts aus dem Netz) |

### Ein Release bauen

Ein Release entsteht durch einen Tag — den Rest macht [`.github/workflows/release.yml`](.github/workflows/release.yml):

```bash
# 1. Version in beiden Dateien angleichen:
#    addon/EventHelperSync/EventHelperSync.toc   ## Version: 1.1.0
#    sync/package.json                           "version": "1.1.0"
# 2. committen, dann taggen:
git tag v1.1.0
git push origin v1.1.0
```

Der Workflow läuft auf einem Windows-Runner (die `.exe` braucht eine Windows-`node.exe` als Grundlage), prüft Tests und Lint, baut beides und hängt es an das Release:

| Datei | Inhalt |
|---|---|
| `EventHelperSync-1.1.0.zip` | der Ordner `EventHelperSync`, direkt nach `Interface/AddOns/` entpackbar |
| `EventHelperSync.exe` | das Sync-Tool, ohne Node.js lauffähig |

Stimmt die Version im Tag nicht mit der in der `.toc` überein, bricht der Workflow ab — ein Zip, dessen `.toc` etwas anderes behauptet als das Release, klärt später niemand mehr auf.

Sobald das Release veröffentlicht ist, sehen es alle laufenden Sync-Tools (ab 1.14.0) beim nächsten Abruf und bieten es zum Installieren an (siehe [Updates](#updates)). Deshalb dürfen sich die **Dateinamen nicht ändern**: `EventHelperSync.exe` und `EventHelperSync-<version>.zip` mit dem Ordner `EventHelperSync/` darin. Ein Entwurf oder ein als Pre-Release markiertes Release zählt für GitHubs `releases/latest` nicht, so lässt sich eine Version erst prüfen und dann freigeben.

Zum Ausprobieren ohne Release: **Actions → Release → Run workflow**. Dann werden beide Dateien gebaut und als Artefakt angehängt, aber kein Release angelegt.

### Wie die `.exe` gebaut wird

`sync/scripts/build-exe.js` nutzt Nodes eingebaute [Single Executable Applications](https://nodejs.org/api/single-executable-applications.html) statt eines externen Packers — das Verfahren gehört zu Node selbst und braucht keine Werkzeugkette mit eigener Versionspflege. Die Schritte: esbuild bündelt `index.js` samt `lib/` zu einer Datei, `node --experimental-sea-config` macht daraus einen Blob, `postject` spleisst ihn in eine Kopie der `node.exe`. Danach wird aus „Node.js" ein eigenes Programm (`scripts/exeResources.js`):

- **Icon und Versionsinfos** per [resedit](https://github.com/jet2jet/resedit-js) — Explorer, Taskleiste und Task-Manager zeigen „EventHelper Sync" mit eigenem Icon. Das geschieht bewusst *nach* postject: auf der unveränderten, signierten `node.exe` hinterlässt resedit eine Relocation-Tabelle, die postjects PE-Parser als beschädigt meldet.
- **PE-Subsystem Konsole → GUI.** Ein Konsolenprogramm bekommt beim Doppelklick immer ein Konsolenfenster, bevor JavaScript überhaupt läuft; nachträglich verstecken hiesse, es blitzt auf. Als GUI-Programm entsteht gar keins. Meldungen, die sonst in der Konsole stünden, zeigt die `.exe` als Dialog.

Das Icon ist die EventHelper-Marke (Kalender mit Haken, dieselbe wie das Favicon der Webseite). Es liegt als `sync/assets/icon.svg` (Quelle); `npm run build:icon` rendert daraus mit dem installierten Edge/Chrome `sync/assets/icon.ico` und die beiden Bilder des Addons, `addon/EventHelperSync/media/logo.tga` (Wappen der Fenster, Icon in der Addon-Liste) und `logo-round.tga` (Minimap-Knopf) — alle eingecheckt. Dasselbe Motiv steckt als Favicon in `lib/webui-page.js` und ist damit das Icon des Fensters — von Hand mitziehen. Ein neues Bild im Addon-Ordner lädt WoW erst nach einem Neustart; der Updater meldet das deshalb wie eine geänderte `.toc`, und `addon-test` prüft, dass jedes genannte Bild als `.tga` da ist.

**Das eigene Fenster (ab 1.16.0).** `sync/webview-host/Host.cs` ist ein kleines WinForms-Programm (.NET Framework 4.x, auf Windows 10/11 vorinstalliert) mit einem WebView2 darin, ohne Rahmen. `scripts/buildHost.js` baut es während `npm run build:exe` — ohne .NET SDK, mit dem `csc.exe` des .NET Framework (`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`) gegen das offizielle NuGet-Paket `Microsoft.Web.WebView2`. Version und SHA-512 des Pakets stehen fest in `buildHost.js`; das Paket wird einmal geladen und in `sync/build/cache/` aufgehoben. `EventHelperSyncWindow.exe` und die drei DLLs (`Microsoft.Web.WebView2.Core.dll`, `…WinForms.dll`, `WebView2Loader.dll`, zusammen ~1 MB) reisen als SEA-Assets in der `.exe` mit (braucht Node ab 20.12 zum Bauen) und werden beim Start nach `%LOCALAPPDATA%\EventHelperSync\host\<version>\` ausgepackt — nur, wenn dort noch nichts mit demselben SHA-256 liegt; Ordner älterer Versionen werden weggeräumt. Das WebView2-Profil liegt in `%LOCALAPPDATA%\EventHelperSync\webview2`.

- Fehlen `csc.exe` oder das Paket (offline, anderes Betriebssystem), entsteht die `.exe` ohne eigenes Fenster und öffnet wie bisher Edge `--app`. Mit `EHS_REQUIRE_HOST=1` (setzt der Release-Workflow) bricht der Bau stattdessen ab.
- Seite und Fenster sprechen über `window.chrome.webview.postMessage`: `drag` (Fenster ziehen), `edge` (Grösse am Rand ändern), `minimize`, `close`, `resize` (die Grösse aus `fitWindow()`, in CSS-Pixeln, DPI-gerecht umgerechnet). Ohne `window.chrome.webview` (Edge, Tab) läuft nichts davon.
- Das Fenster gehört zum Sync-Prozess (`--parent-pid`) und schliesst sich, wenn der endet. Zumachen per Taskleiste oder Alt+F4 lässt den Sync weiterlaufen, wie bisher beim Edge-Fenster; ein zweiter Doppelklick holt das offene Fenster nach vorn bzw. öffnet ein neues.

### Interface-Version

`EventHelperSync.toc` steht auf `## Interface: 20506, 16001` — eine Liste, die beide Clients lesen:

| Zahl | Client | Ordner |
|---|---|---|
| `20506` | TBC Anniversary (2.5.6, Classic-API) | `_anniversary_` |
| `16001` | WoW Forever (Retail/Midnight-Client, `WOW_PROJECT_MAINLINE`) | `_forever_` (vorher `_classic_beta_`) |

Die TBC-Zahl stammt aus den `_TBC.toc` der aktuell installierten Addons (Gargul, WeakAuras, Details, Questie u.a. stehen dort alle auf `20506`, passend zum Client 2.5.6). Bei einem Client-Update reicht es, die Zahl anzupassen.

WoW Forever ist kein Classic-Client: dort fehlen `GetItemInfo`, `GetAddOnMetadata` und Co. (nur `C_Item`, `C_AddOns`), unbekannte Ereignisse werfen schon bei `RegisterEvent`, und die Schrift kennt nur Latin-1. Das Addon fragt deshalb jede Funktion ab, die es nicht auf beiden Clients gibt, meldet Ereignisse über `EHS:RegisterEvents()` (in `pcall`), nimmt für den Raid-Filter `MenuUtil` statt `UIDropDownMenu` und scrollt die Raid-Tabelle notfalls selbst, falls `FauxScrollFrame` fehlt. RCLootcouncil und Gargul dürfen dort fehlen — dann steht „nicht geladen" im Fenster, mehr passiert nicht.

---

## Lizenz

MIT
