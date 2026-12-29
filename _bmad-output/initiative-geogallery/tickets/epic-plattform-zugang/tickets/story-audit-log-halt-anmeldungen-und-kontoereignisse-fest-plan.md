---
title: 'Audit-Log hält Anmeldungen und Kontoereignisse fest'
type: feature
ticket: '5'
created: '2026-12-29'
status: ready-for-dev
baseline_revision: ''
route: full
route_source: auto
risk: medium
review: ''
review_source: ''
lenses_ran: []
review_loop_iteration: 0
context:
  - '{project-root}/_bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Niemand kann nachträglich sehen, wer sich wann an- oder abgemeldet hat und wann der erste Admin angelegt wurde. Die Logs sind dafür nicht gedacht und nicht dauerhaft.

**Approach:** Die api bekommt ein Audit-Modul mit eigenem Schema `audit`. iam merkt jedes Ereignis zusammen mit der eigentlichen Änderung in einer Outbox vor; die api holt es ab, schreibt es und quittiert. Spätere Stories ergänzen nur neue Ereignisarten.

## Boundaries & Constraints

**Always:** Ein Eintrag enthält nur ID, Ereignisart aus einer geschlossenen Liste, Konto-ID, Request-ID und Zeit (AD-44). Kein Fremdschlüssel auf Konten. Nur die api schreibt in `audit`; ihre Laufzeitrolle darf Einträge weder ändern noch löschen. Migrationen laufen als eigener Schritt mit der Eigentümerrolle. Beim Bootstrap bleibt die Request-ID leer, denn es gibt keine Anfrage. HTTP-Antworten bleiben unverändert.

**Never:** Anzeige oder Abfrage des Audit-Logs, Rollen und abgewiesene Aktionen (Story 6), Kontoverwaltung (Story 7), neue Aufrufkanten, brechende Vertragsänderungen, Benutzernamen, IP-Adressen oder Token im Eintrag.

**Decisions (Nutzer, 2026-12-29):**
- Alle Ereignisse aus iam laufen über die Outbox, kein zweiter Weg. AD-35 bekommt dazu einen Satz.
- Ereignisarten: Bootstrap, Passkey eingerichtet, Anmeldung, Abmeldung. Abgewiesene Anmeldungen stehen nur im Log.
- Einträge bleiben vorerst unbegrenzt; die Frist ist zurückgestellt.
- OpenCode darf für diese Story die Branches `feat/audit-log` und die Tags `contracts-v0.4.0` (Haupt-Repo) und `v0.4.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Anmeldung | gültiger Passkey | ein Eintrag mit Konto-ID und Request-ID der Anfrage | – |
| Einrichtung | gültiger Link | zwei Einträge: Passkey eingerichtet und Anmeldung, gleiche Request-ID | – |
| Abmeldung | gültige Session | ein Eintrag mit Konto-ID und Request-ID | – |
| Abmeldung ohne Wirkung | keine, unbekannte oder abgelaufene Session | kein Eintrag, Antwort weiter 200 | – |
| Zwei Abmeldungen gleichzeitig | dieselbe Session | genau ein Eintrag | – |
| Bootstrap | neuer Admin oder neuer Link | ein Eintrag mit Konto-ID, ohne Request-ID, auch wenn die api nicht läuft | – |
| Bootstrap abgewiesen | Admin hat Passkey | kein Eintrag | Exit ≠ 0 wie bisher |
| `audit` nicht beschreibbar | Schema fehlt oder Rechte fehlen | An- und Abmeldung gelingen, Ereignisse bleiben in iam und kommen später nach | Warnung im Log der api |
| Quittung geht verloren | Ereignis kommt erneut | weiterhin genau ein Eintrag | – |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/iam/v1/` -- `AuthService`, `access.yaml`; neuer Dienst additiv daneben; Crate-Version und Tag 0.4.0
- `libs/service-core/src/{db,context,secrets}.rs` -- `db::begin`, `context::request_id()`, `context::limit` wiederverwenden
- `services/iam/src/probe.rs`, `settings.rs` (`Access`), `src/bin/migrate.rs` -- braucht die api jetzt ebenso; Gemeinsames nach `service-core` (AD-36), nicht kopieren. `SERVICE` und Schema dort fest auf `iam`
- `services/iam/src/auth.rs` -- `finish_setup`, `finish_login`, `logout` und `bootstrap.rs::run` ändern jeweils in einer Transaktion
- `services/iam/tests/database.rs` -- Muster für SQL-Tests: Sperre, Abbruch bei jeder Datenbank außer `flagme_test`
- `services/api/src/{lib,main,auth}.rs` -- `AppState`, `Settings`; bisher ohne Datenbank
- `deploy/postgres/setup.sql` -- Rollen und Schema nur für iam
- `deploy/systemd/api.service` -- `PrivateNetwork=yes` und nur `AF_UNIX`; die Datenbank braucht die Netzrechte wie `iam.service`
- `deploy/dev/flagme`, `deploy/ci/linux-setup.sh`, `deploy/ci/linux-check.sh`, `.github/workflows/linux.yml` -- Zugang, Migration und Tests kennen nur iam. `restarts_on_request` erwartet ein ruhendes iam
- Nicht anfassen: `openapi/api.yaml`, `web/src/`, webauthn außer der Version

## Tasks & Acceptance

**Execution:**
- [ ] `contracts/` 0.4.0 -- `flagme.iam.v1.AuditService` mit `ListEvents` (älteste zuerst, begrenzte Anzahl) und `AckEvents` (IDs), Enum der Ereignisarten, `access.yaml` nur für `api`
- [ ] `libs/service-core` 0.4.0 -- Datenbankzugang je Rolle, Pool, Fehlerklassen und Prüfung der Schemaversion aus iam übernehmen, Service und Schema als Parameter
- [ ] `services/iam/` -- Migration `0003` mit Outbox und Rechten, `MIN_SCHEMA_VERSION` anheben; Ereignis in der Transaktion von Bootstrap, Einrichtung, Anmeldung, Abmeldung; `AuditService`; SQL-Tests je Matrixzeile
- [ ] `services/api/` -- Migration des Schemas `audit`, Programm `flagme-api-migrate`, Einstellung `access`; Modul `audit` mit Abholer; SQL-Tests, auch dass `api_app` nicht ändern oder löschen darf
- [ ] `services/webauthn/` -- nur auf `service-core` 0.4.0 heben (gleicher Stand in allen Repos)
- [ ] `deploy/postgres/setup.sql` -- `api_owner`, `api_app`, Schema `audit`; mehrfach ausführbar, bestehende Passwörter von iam müssen nicht neu gesetzt werden
- [ ] `deploy/dev/flagme` -- Zugang, Migration, SQL-Tests und `e2e` auch für die api
- [ ] `deploy/systemd/api.service`, `deploy/ci/`, `.github/workflows/linux.yml` -- Netz wie iam, Zugang und Migration; Prüfungen: Einträge nach Bootstrap vorhanden, `api_app` kann nicht ändern oder löschen, `iam_app` erreicht `audit` nicht, je mit Gegenprobe
- [ ] `web/e2e/` bzw. `deploy/dev/flagme e2e` -- nach dem Ablauf die Einträge in `audit` prüfen
- [ ] `architecture-geogallery.md` (AD-35), `deferred-work.md`, READMEs -- nachziehen

**Acceptance Criteria:**
- Given eine Anmeldung und Abmeldung im Browser, when man `audit` liest, then stehen dort beide Ereignisse mit Zeit, Konto-ID und der `X-Request-ID` der jeweiligen Antwort, ohne weitere Inhalte.
- Given ein Bootstrap bei gestoppter api, when die api danach startet, then erscheint das Ereignis innerhalb einer Minute mit der Zeit des Bootstraps.
- Given der Linux-Runner, when die api läuft, then öffnet sie weiterhin keinen TCP-Port und läuft als eigener User ohne Sonderrechte.

## Implementation Notes

## Plan Change Log

## Review Triage Log

## Design Notes

- Abgeholt wird direkt nach einer erfolgreichen Einrichtung, An- oder Abmeldung und sonst einmal je Minute. Häufigeres Fragen füllte das Log von iam und hielte es ständig wach. Die HTTP-Antwort wartet nicht darauf.
- Reihenfolge: in `audit` schreiben, festschreiben, dann quittieren. Die ID vergibt iam (`uuidv7()`), sie ist Primärschlüssel in `audit`; ein doppeltes Ereignis wird übergangen. Quittiertes löscht iam sofort.
- Die Zeit ist die der Änderung in iam, nicht die des Abholens.
- `/health` bleibt unverändert: Ein Rückstand im Audit-Log ist kein Ausfall der Galerie.
- `restarts_on_request` in `linux-check.sh` muss die api vorher stoppen, sonst weckt der Abholer iam.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `buf lint`, `buf breaking` gegen `contracts-v0.3.0` -- erwartet: ohne Fehler
- `deploy/dev/flagme test-db` und `e2e` -- erwartet: grün; braucht vorher `setup.sql` auf dem Datenbankserver (Nutzer) und `deploy/dev/flagme setup`
- Linux-Lauf der CI -- erwartet: grün
