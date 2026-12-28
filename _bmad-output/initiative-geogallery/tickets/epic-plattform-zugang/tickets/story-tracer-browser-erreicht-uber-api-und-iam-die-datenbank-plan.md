---
title: 'Tracer: Browser erreicht über api und iam die Datenbank'
type: feature
ticket: '1'
created: '2026-12-28'
status: done
baseline_revision: '020d9c084696e9385fa9809e8aa0994d55f3e60a'
route: full
route_source: auto
risk: high
review: quick
review_source: pinned
lenses_ran: [quick]
review_loop_iteration: 0
context:
  - '{project-root}/_bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** FlagMe hat noch keinen Code. Unbewiesen ist, dass Browser, api, iam und die entfernte Datenbank über getrennte Repos mit gemeinsamen Verträgen zusammenarbeiten.

**Approach:** Ein durchgehender Pfad nativ auf macOS: Die Angular-Shell liest `/health` der api, die api fragt iam per gRPC Health über UDS, iam prüft PostgreSQL mit seiner Laufzeitrolle. `service-core` liefert Socket, Health und das Lesen der verschlüsselten Konfiguration.

## Boundaries & Constraints

**Always:** Rust 1.101, Edition 2024, gepinnte Versionen aus dem Stack; kein `unwrap`/`expect`/`panic` im Produktivcode. DB nur mit `sslmode=verify-full`. Passwörter nur per verdeckter Eingabe, nie in Argumenten, Logs oder Git; Schlüsseldateien `0600`, sonst Startabbruch. macOS-Ersatz nur unter `cfg(target_os = "macos")`; der HTTP-Port der api bindet nur `127.0.0.1`. Migration nur als eigener Schritt mit `iam_owner`; iam läuft mit `iam_app`.

**Never:** Container, H2O, TLS am Browser, Anmeldung, Methodenrechte, Deadlines, OTel, PostGIS, PGroonga. Kein Push, kein Issue, kein PR. Kein Admin-Passwort der Datenbank auf dem Mac.

**Decisions (Nutzer, 2026-12-28):** `deny.toml` erlaubt als Git-Quellen nur `Zheng-Bote/flag-me_gallery` und `Zheng-Bote/flagme-service-core`; alles andere bleibt verboten. Die vier neuen Repos werden öffentlich, Lizenz Apache-2.0 wie das Haupt-Repo. Der Plan bleibt trotz rund 2.000 Token ungeteilt.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Alles läuft | `GET /health` | 200, Envelope `code: OK`, `data`: api, iam, db = `healthy` | – |
| iam beendet | `GET /health` | 503, `code: SERVICE_DEGRADED`, iam `unhealthy`, db `unknown` | nach Neustart von iam wieder 200, api unverändert |
| DB nicht erreichbar | iam läuft | 503, iam und db `unhealthy` | iam bleibt am Leben und verbindet sich neu |
| Server ohne TLS oder falsches Zertifikat | Start iam | db `unhealthy`, nie Klartextverbindung | Log mit Fehlercode ohne Zugangsdaten |
| Falscher Schlüssel, veränderter Chiffretext, fremde AAD | Konfig lesen | Start bricht ab | Fehler ohne Inhalt |
| Unbekannter Pfad | `GET /x` | 404 im Envelope | – |
| `X-Request-ID` | gültige UUID / ungültig | übernommen / neue ID | – |

</frozen-after-approval>

## Code Map

- `contracts/` -- neu: `proto/flagme/common/v1/`, `openapi/api.yaml` (Envelope, Code-Registry), `config/` (Format, Testvektoren), `rust/` (Crate `flagme-contracts`)
- `deploy/postgres/setup.sql`, `deploy/dev/` -- neu: DB-Einrichtung für den Menschen; Start aller Prozesse
- `libs/service-core`, `services/api`, `services/iam`, `web` -- neue, vom Haupt-Repo ignorierte Repos
- `.gitignore` -- enthält Änderungen des Nutzers; nur ergänzen
- `deny.toml` -- um die zwei erlaubten Git-Quellen ergänzen; Vorlage für die Rust-Repos
- Nicht anfassen: `.github/`, `.agents/`, `.claude/`

## Tasks & Acceptance

**Execution:**
- [x] `.gitignore` -- `libs/`, `services/`, `web/`, `.dev/` ergänzen
- [x] `deny.toml` -- `allow-git` mit genau den zwei eigenen Repos
- [x] `contracts/` -- Verträge, Crate, lokaler Tag `contracts-v0.1.0` -- Grundlage aller Repos
- [x] `libs/service-core/` -- Konfig entschlüsseln, UDS-Listener (Linux: `listenfd`, macOS: selbst binden), UDS-Client, Health, CLI `flagme-config` (Schlüssel erzeugen, Wert versiegeln); Tag `v0.1.0`
- [x] `deploy/postgres/setup.sql` -- Datenbank, Schema `iam`, `iam_owner`, `iam_app` mit minimalen Rechten; führt der Mensch am Server aus
- [x] `services/iam/` -- Pool, Health mit DB-Prüfung, eigenes Migrationsprogramm, Historie in `iam._sqlx_migrations`, Prüfung der Mindestversion
- [x] `services/api/` -- axum, `/health`, Envelope, Request-ID, 404
- [x] `web/` -- Angular 22 mit Spartan/UI, Statusseite, Proxy für `/api` und `/health` (OpenCode)
- [x] `deploy/dev/` -- ein Kommando für alles, bricht mit klarer Meldung ab, wenn Konfiguration fehlt
- [x] Tests zu jeder Zeile der Matrix in den jeweiligen Repos

**Acceptance Criteria:**
- Given eingerichtete DB und Konfiguration, when das Startkommando läuft, then zeigt `http://localhost:4200` „api: gesund, iam: gesund, db: gesund“.
- Given laufende api, when ein anderer Rechner ihren Port anspricht, then kommt keine Verbindung zustande.
- Given `iam_app`, when es eine Tabelle anlegen will, then lehnt PostgreSQL ab.
- Given das Linux-Ziel, when service-core geprüft wird, then übersetzt es und der macOS-Ersatz ist nicht verfügbar.
- Given frische Klone, when jedes Repo gebaut wird, then stammen Vertragstypen nur aus `flagme-contracts`.

## Implementation Notes

- Rust-Teile und `deploy/` schrieb Claude direkt (Vorgabe des Nutzers für sicherheitskritischen Code), die Statusseite OpenCode; Build, Tests und Korrektur der Webseite liefen danach hier.
- `web` bindet die Spartan-CLI nicht ein: Sie brachte über Nx alle 16 npm-Meldungen mit. Die Komponenten liegen kopiert unter `libs/ui`.
- Migration 1 gibt `iam_app` nur Leserecht auf die Migrationshistorie. Tabellenrechte vergibt künftig jede Migration selbst.
- iam meldet bei veraltetem Schema „iam nicht gesund, db gesund“ und erholt sich nach der Migration ohne Neustart.
- Dev-Einstellungen nutzen Pfade relativ zu `.dev/`, dadurch keine Home-Pfade und kurze Socketpfade.
- Nicht geprüft: `setup.sql`, Migration und `iam_app`-Rechte gegen ein echtes PostgreSQL. TLS-Verhalten ist mit einem Ersatzserver getestet.
- Abnahme 2026-12-28 gegen PostgreSQL mit TLS auf dem Server: Statusseite dreimal gesund; iam-Ausfall und Rückkehr ohne Neustart der api; unverschlüsselte Verbindung vom Server abgelehnt; `iam_app` erhält bei `CREATE TABLE` „permission denied for schema iam“. Damit sind die vorher offenen Punkte geprüft.

## Plan Change Log

## Review Triage Log

Durchlauf 1 (quick): high 0, medium 7, low 5, false 1, maybe-false 0.

| Fund | Verdict | Weg | Beleg |
|---|---|---|---|
| setup.sql: SCRAM-Vorgabe vor `\connect` | medium | patch | Neue Sitzung verliert `SET`; jetzt nach `\connect`. |
| iam: fehlendes Schema meldet db nicht gesund | medium | patch | 42P01 gilt jetzt als zu altes Schema, mit Test. |
| Kriterien 1 und 3 ohne Beleg | medium | offen | Braucht ein echtes PostgreSQL; Abnahme mit dem Nutzer. |
| Matrixzeilen ohne Test in iam | medium | patch | Tests für Wiederholung, Startabbruch und Meldungstexte ergänzt. |
| Keine JSON-Logs | false | reject | Story 1 ordnet JSON-Logs ausdrücklich Story 4 zu. |
| Request-ID endet in der api | low | defer | Gehört zu Aufrufer-Metadaten und Logs in Story 4. |
| Vertragskopien ohne Abgleich | medium | patch + defer | Herkunfts-Tag dokumentiert, Code-Liste an den Vertragstyp gebunden; automatischer Abgleich zurückgestellt. |
| PG-Umgebungsvariablen | low | patch | Kommentar berichtigt; `verify-full` bleibt immer aktiv, die Umgebung setzt nur der Betreiber. |
| Abgelehnte Verbindung als Zeitüberschreitung | low | patch | Meldung nennt jetzt beide Ursachen. |
| Hängende Anfrage friert Seite ein | medium | patch | Abbruch nach 4 s, mit Test. |
| Test „gesund“ trifft auch „nicht gesund“ | medium | patch | Exakter Vergleich des Badge-Texts. |
| .gitignore: Änderungen des Nutzers mit committet | low | offen | Trifft zu; dem Nutzer gemeldet, nichts zurückgenommen. |
| AGENTS.md veraltet | low | defer | Agentenregeln werden nicht im Build geändert. |

## Design Notes

- iam meldet zwei Health-Einträge: gesamt (nur mit DB) und `db`. Daraus unterscheidet die api „iam weg“ von „DB weg“.
- Konfig-Datei: JSON mit `version`, `key_id`, je Eintrag Nonce und Chiffretext; AAD `<service>/<eintrag>`. Owner-Zugang liegt in eigener Datei mit eigenem Schlüssel.
- Bis zum ersten Push löst `deploy/dev/` die GitHub-Adressen der eigenen Crates per Git-Umgebungsvariablen auf die lokalen Repos auf; Cargo-`[patch]` genügt nicht, weil Cargo die Originalquelle trotzdem abruft (getestet).

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `cargo check --target x86_64-unknown-linux-gnu` in `libs/service-core` -- erwartet: erfolgreich
- `npm run build`, `npm test` in `web` -- erwartet: erfolgreich
- `buf lint contracts/proto` -- erwartet: ohne Fehler

**Manual checks (if no CLI):**
- Statusseite im Browser bei laufendem und beendetem iam sowie mit gesperrter DB-Verbindung
