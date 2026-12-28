---
title: 'Erster Admin richtet seinen Passkey ein und meldet sich an'
type: feature
ticket: '2'
created: '2026-12-28'
status: built
baseline_revision: '1edce940fe8fff779d4bd8f666c1623ff0da8507'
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

**Problem:** Niemand kann sich bei FlagMe anmelden. Der Passkey-Weg über einen eigenen Prüfdienst ist der unsicherste Teil des Epics.

**Approach:** Ein Kommando in iam legt den ersten Admin an und gibt einen Einmal-Link aus. Darüber registriert er im Browser einen Passkey und ist angemeldet. Der neue, zustandslose Service webauthn prüft Registrierung und Anmeldung, iam besitzt alle Daten, die api setzt das Cookie.

## Boundaries & Constraints

**Always:** Link- und Session-Token sind 32 zufällige Byte, gespeichert und protokolliert wird höchstens ihr SHA-256. Der Link-Token steht im URL-Fragment. Einlösen von Link und Zwischenstand ist atomar in der Datenbank. User Verification ist Pflicht, Attestation „none“. Cookie `__Host-flagme_session` mit `Secure; HttpOnly; SameSite=Strict; Path=/`. Die api fragt iam bei jedem Request, ohne Cache. Abweisungen nennen nach außen keinen Grund, der Konten verrät. Jede Migration vergibt die Rechte von `iam_app` selbst.

**Never:** Rollen, Gruppen, TOTP, Kontoverwaltung, Audit, CSRF-Token, Rate Limit, `SO_PEERCRED`. Kein eigener Krypto-Code für WebAuthn. Kein Push, Issue oder PR ohne Freigabe.

**Decisions (Nutzer, 2026-12-28):**
- Anmeldung ohne Benutzername über auffindbare Passkeys.
- Der Link ist erst nach erfolgreicher Einrichtung verbraucht. „Zweites Öffnen“ der Story meint das Öffnen danach. Jeder neue Start macht den vorigen Zwischenstand ungültig.
- Eine Session endet nach 7 Tagen ohne Nutzung, spätestens nach 30 Tagen.
- SQL-Tests laufen gegen eine eigene Datenbank `flagme_test` auf dem Server, nie gegen `flagme`.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Erster Bootstrap | kein Admin | Konto und Link, 24 h gültig | – |
| Erneuter Bootstrap | Admin ohne Passkey | neuer Link, alter ungültig | – |
| Bootstrap nach Einrichtung | Admin hat Passkey | nichts geändert | Exit ≠ 0 mit Meldung |
| Zwei Bootstraps gleichzeitig | kein Admin | ein Konto, ein gültiger Link | – |
| Einrichtung | gültiger Link, YubiKey | Passkey gespeichert, angemeldet | – |
| Link benutzt, ersetzt, älter als 24 h, unbekannt | Start | – | 410 `SETUP_LINK_INVALID`, immer gleich |
| Anmeldung | registrierter Passkey | neue Session, `GET /api/v1/me` 200 mit `userId` | – |
| Challenge wiederverwendet oder abgelaufen, falsche Origin, falsche Signatur, Zähler zurück | Abschluss | keine Session | 401 `LOGIN_FAILED` bzw. 400 `SETUP_FAILED` |
| Kein, falsches oder abgelaufenes Cookie | `GET /api/v1/me` | – | 401 `UNAUTHENTICATED` im Envelope |
| Einrichtung abgebrochen | Link erneut geöffnet | neuer Zwischenstand, Einrichtung möglich | alter Zwischenstand: 400 `SETUP_FAILED` |
| Session 7 Tage ungenutzt oder 30 Tage alt | `GET /api/v1/me` | – | 401 `UNAUTHENTICATED` |
| Abmelden | Session | Session gelöscht, Cookie entfernt, altes Cookie gilt nicht mehr | ohne Session ebenso 200 |
| webauthn beendet | Einrichtung oder Anmeldung | – | 503 `SERVICE_UNAVAILABLE`; `/health` zeigt webauthn `unhealthy` |

</frozen-after-approval>

## Code Map

- `contracts/` -- neu: `proto/flagme/iam/v1/`, `proto/flagme/webauthn/v1/`, je `access.yaml`; `openapi/api.yaml` um Setup, Login, Logout, `me`, neue Codes und `webauthn` in `/health`; Crate erzeugt gRPC-Code; Tag `contracts-v0.2.0`
- `libs/service-core/src/health.rs` -- `uds_channel` wiederverwenden; Tag `v0.2.0`
- `services/webauthn/` -- neues Repo nach dem Muster von `services/iam` ohne `db`; webauthn-rs 0.6.3 mit `danger-allow-state-serialisation`, `conditional-ui`
- `services/iam/` -- `probe.rs`, `settings.rs`, `src/bin/migrate.rs` als Muster; `MIN_SCHEMA_VERSION` anheben
- `services/api/src/` -- `envelope.rs`, `request_id.rs` wiederverwenden; `health.rs` erweitern
- `web/src/app/` -- Statusseite bleibt unter eigener Route
- `deploy/dev/flagme`, `deploy/postgres/setup.sql` -- um webauthn, `bootstrap` und Testdatenbank erweitern
- Nicht anfassen: `.github/`, `.agents/`, `.claude/`

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` -- Protos, OpenAPI, Codes, `access.yaml`, Crate
- [x] `services/webauthn/` -- vier RPCs (Registrierung und Anmeldung, je Start und Abschluss), Health; Tests mit Software-Authenticator
- [x] `services/iam/migrations/` -- Konten, Passkeys, Einrichtungslinks, Zwischenstände, Sessions; höchstens ein Bootstrap-Admin per eindeutigem Index
- [x] `services/iam/src/` -- Setup, Login, Session, Bootstrap-Programm `flagme-iam-bootstrap`; SQL-Tests je Matrixzeile, Abbruch bei jeder anderen Datenbank als `flagme_test`
- [x] `services/api/src/` -- Endpunkte, Cookie, Principal je Request, Abbildung der Fehler
- [x] `web/` -- Einrichten, Anmelden, angemeldete Startseite, Abmelden (OpenCode)
- [x] `deploy/` -- webauthn starten, `deploy/dev/flagme bootstrap <name>`
- [x] `web/e2e/` -- kompletter Ablauf in Chrome mit virtuellem Authenticator

**Acceptance Criteria:**
- Given eingerichtete Umgebung, when eine Person den Link in Chrome öffnet und ihren YubiKey nutzt, then ist sie angemeldet und kann sich nach dem Abmelden mit demselben Schlüssel wieder anmelden.
- Given ein Dump des Schemas iam und alle Logs, when nach Link- und Session-Token gesucht wird, then kommt keiner im Klartext vor.
- Given das Linux-Ziel, when api und webauthn geprüft werden, then übersetzen beide.

## Implementation Notes

- Abgelaufene Zwischenstände und Sessions löscht ein einzelner Hintergrundlauf in iam (jede Minute), damit sich gleichzeitige Anmeldungen nicht blockieren. Gültigkeit prüft jede Abfrage selbst.
- `web/e2e/passkey.mjs` steuert Chrome direkt über CDP, ohne neue Abhängigkeit. SQL-Tests und Browser-Durchlauf starten nur über `deploy/dev/flagme test-db` und `e2e`, beide gegen `flagme_test`; `npm run e2e` entfällt.
- Das Cookie hat `Max-Age` 30 Tage; über das Ende entscheidet iam.

## Plan Change Log

## Review Triage Log

| Finding | Verdict | Route | Evidence |
|---|---|---|---|
| Einrichtung gelingt in iam, Nutzer sieht 503 | medium | patch | Zweiter Aufruf nur für `userId` entfiel; iam liefert den Principal im Abschluss mit. |
| `finish_login` hält Transaktion während webauthn | medium | patch | Pool hat 5 Verbindungen, Aufruf darf 10 s dauern. Jetzt Vergleich mit dem geprüften Stand beim Speichern; Test mit gleichzeitigen Anmeldungen. |
| Deadlines nicht nach AD-11 | medium | defer | Ticket von Story 4 liefert genau das. |
| Request-ID fehlt in gRPC und Logs | medium | defer | Schon als Aufgabe für Story 4 vermerkt. |
| `ceremonyId` war UUIDv4 | low | patch | Verstoß gegen AD-4, jetzt `uuidv7()`. |
| Defekte als `UNAVAILABLE` | medium | patch | Nur Ausfälle bleiben 503, Defekte werden 500; Test. |
| OpenAPI ohne 500 | low | patch | In allen sechs neuen Pfaden ergänzt. |
| Verification nennt `npm run e2e` | low | reject | Betrifft nur diesen Plan; Ersatz steht in den Implementation Notes. |
| YubiKey-Lauf nicht belegt | false | reject | Kein Fehler im Code; die Abnahme durch den Nutzer folgt. |

## Design Notes

- webauthn-rs registriert ohne Vorgabe keinen auffindbaren Schlüssel. Für die Anmeldung ohne Benutzername setzt webauthn in den Optionen `residentKey: required`; geprüft wird weiter allein durch webauthn-rs.
- `localhost` ist RP-ID in dev, Origin `http://localhost:4200`; beide stehen in den Einstellungen von webauthn.
- Geprüft: webauthn-rs 0.6.3 besteht `cargo deny`; Chrome sendet `__Host-`-Cookies über `http://localhost`.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `cargo check --target x86_64-unknown-linux-gnu` in service-core, api, webauthn -- erwartet: erfolgreich
- `buf lint` und `buf breaking` gegen `contracts-v0.1.0` -- erwartet: ohne Fehler
- `npm run build`, `npm test`, `npm run e2e` in `web` -- erwartet: erfolgreich

**Manual checks (if no CLI):**
- Einrichten, Abmelden, Anmelden mit echtem YubiKey in Chrome
