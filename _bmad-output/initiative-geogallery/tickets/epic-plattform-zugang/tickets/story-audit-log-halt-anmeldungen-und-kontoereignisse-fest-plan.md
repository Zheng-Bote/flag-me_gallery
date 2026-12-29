---
title: 'Audit-Log hält Anmeldungen und Kontoereignisse fest'
type: feature
ticket: '5'
created: '2026-12-29'
status: built
baseline_revision: 'a4feb572b2efab4702a9534f3efc76bd750b0aa4'
route: full
route_source: auto
risk: medium
review: quick
review_source: pinned
lenses_ran: [quick]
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
- [x] `contracts/` 0.4.0 -- `flagme.iam.v1.AuditService` mit `ListEvents` (älteste zuerst, begrenzte Anzahl) und `AckEvents` (IDs), Enum der Ereignisarten, `access.yaml` nur für `api`
- [x] `libs/service-core` 0.4.0 -- Datenbankzugang je Rolle, Pool, Fehlerklassen und Prüfung der Schemaversion aus iam übernehmen, Service und Schema als Parameter
- [x] `services/iam/` -- Migration `0003` mit Outbox und Rechten, `MIN_SCHEMA_VERSION` anheben; Ereignis in der Transaktion von Bootstrap, Einrichtung, Anmeldung, Abmeldung; `AuditService`; SQL-Tests je Matrixzeile
- [x] `services/api/` -- Migration des Schemas `audit`, Programm `flagme-api-migrate`, Einstellung `access`; Modul `audit` mit Abholer; SQL-Tests, auch dass `api_app` nicht ändern oder löschen darf
- [x] `services/webauthn/` -- nur auf `service-core` 0.4.0 heben (gleicher Stand in allen Repos)
- [x] `deploy/postgres/setup.sql` -- `api_owner`, `api_app`, Schema `audit`; mehrfach ausführbar, bestehende Passwörter von iam müssen nicht neu gesetzt werden
- [x] `deploy/dev/flagme` -- Zugang, Migration, SQL-Tests und `e2e` auch für die api
- [x] `deploy/systemd/api.service`, `deploy/ci/`, `.github/workflows/linux.yml` -- Netz wie iam, Zugang und Migration; Prüfungen: Einträge nach Bootstrap vorhanden, `api_app` kann nicht ändern oder löschen, `iam_app` erreicht `audit` nicht, je mit Gegenprobe
- [x] `web/e2e/` bzw. `deploy/dev/flagme e2e` -- nach dem Ablauf die Einträge in `audit` prüfen
- [x] `architecture-geogallery.md` (AD-35), `deferred-work.md`, READMEs -- nachziehen

**Acceptance Criteria:**
- Given eine Anmeldung und Abmeldung im Browser, when man `audit` liest, then stehen dort beide Ereignisse mit Zeit, Konto-ID und der `X-Request-ID` der jeweiligen Antwort, ohne weitere Inhalte.
- Given ein Bootstrap bei gestoppter api, when die api danach startet, then erscheint das Ereignis innerhalb einer Minute mit der Zeit des Bootstraps.
- Given der Linux-Runner, when die api läuft, then öffnet sie weiterhin keinen TCP-Port und läuft als eigener User ohne Sonderrechte.

## Implementation Notes

- Eigene Repos, je Branch `feat/audit-log` (lokal angelegt). Ausgangsstände: `libs/service-core` 17541175f7739c26186df2f436dfccfa34a9a82d, `services/api` 666ef6e3ecf6ea9859755e2d17724b039ce375a2, `services/iam` 1fefa5136efb64ec4f6497851f8b44f886ed2c72, `services/webauthn` c4484dbccf98efc20f421a2af5f47df376787eff, `web` 16f0bd18d51b2a78038ca2cee00ac143410e462b.
- Die Tags `contracts-v0.4.0` und `v0.4.0` gibt es noch nicht. Bis zum Push lokal gegen die Arbeitsstände bauen, ohne dass lokale Pfade in einem Manifest oder Lockfile bleiben. Nichts pushen, taggen oder committen; Lockfiles, die die neuen Tags brauchen, als offen melden.
- Auf dem Datenbankserver fehlen `api_owner`, `api_app` und das Schema `audit`, bis der Nutzer `setup.sql` ausführt. Dateien mit Passwörtern oder Schlüsseln unter `.dev/config` nicht lesen und nicht ändern; nie gegen die Datenbank `flagme` testen.

## Plan Change Log

## Review Triage Log

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Ab 100 unbekannten Ereignissen kommen neuere nicht mehr an | low | reject | Tritt nur auf, solange iam neuer ist als die api, und braucht über 100 Ereignisse neuer Art in dieser Zeit. Nichts geht verloren; mit der neuen api löst sich der Stau. Die Behebung bräuchte einen Cursor im Vertrag |
| „Innerhalb einer Minute“ gilt nicht, wenn der erste Durchgang scheitert | low | reject | Stimmt, aber das Kriterium nennt keinen Ausfall; dafür gilt die Matrix: „kommen später nach“. Kürzere Wiederholung wäre zusätzliche Logik |
| Zeitlimit des Abholers fest statt aus der Konfiguration (AD-11) | low | defer | AD-11 nennt das Relay ausdrücklich. Braucht eine neue Einstellung und eine öffentliche Funktion in `service-core`; gehört zum nächsten Eintrag |
| Outbox-Übergabe nicht in `service-core` (AD-36) | low | defer | Heute gibt es genau eine Outbox und keine zweite Umsetzung. Ärger droht erst mit der Outbox von catalog (AD-15) |
| `audit` nicht beschreibbar: Warnung ungeprüft | medium | patch | Keine Prüfung sieht nach der Warnung. An- und Abmeldung selbst sind belegt: `services/api/tests/auth.rs` läuft ganz ohne Datenbank und Abholer |
| Zwei Schutzprüfungen ohne Gegenprobe | low | patch | `TRUNCATE` und `api_app` → iam; der Kopf des Skripts verspricht zu jedem Schutz eine |
| `contracts.sh` vergleicht mit dem neuesten Tag (eigener Befund) | medium | defer | Bestand schon vorher: Ist das neue Tag gepusht, vergleicht der Lauf die Verträge mit sich selbst. Für 0.4.0 von Hand gegen `contracts-v0.3.0` geprüft: nichts bricht |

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
