---
title: 'Rollen bestimmen, was ein Konto tun darf'
type: feature
ticket: '6'
created: '2026-12-30'
status: built
baseline_revision: '5abd371d2e367f8dc9ae52983b84666775078ee4'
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

**Problem:** Jedes angemeldete Konto ist heute gleich: Es gibt weder Rollen noch Berechtigungen, und kein Service kann eine Aktion ablehnen.

**Approach:** Die Verträge bekommen eine geschlossene Liste von Berechtigungen und die Zuordnung der drei Standardrollen. iam speichert die Rolle am Konto und liefert die Berechtigungen im Principal; der Service, dem die Daten gehören, prüft sie. Eine Ablehnung wird 403 im Envelope und ein Eintrag im Audit-Log.

## Boundaries & Constraints

**Always:** Geprüft wird beim Datenbesitzer, nie in der api (AD-10). Verlangt wird eine Berechtigung, nie eine Rolle. Unbekannte Rolle oder Berechtigung erlaubt nichts. Rollen ändern nie, was ein Konto an Bildern sieht. Der erste Admin hat immer die Rolle Admin, auch der schon angelegte. Ein Rollenwechsel wirkt ab der nächsten Anfrage. Ereignisse aus iam laufen nur über die Outbox (AD-35). Schema- und Vertragsänderungen nur additiv (AD-28).

**Never:** Konten anlegen, Rollen zuweisen oder ändern, Gruppen, Oberfläche (alles Story 7); Rate Limit (Story 10); Besitzregeln für Bilder und Alben (R29); vom Admin änderbare Rollen; neue Aufrufkanten zwischen Services.

**Decisions (Nutzer, 2026-12-30):**
- Zuordnung freigegeben. Viewer: keine Berechtigung. Editor: `image.upload`, `image.edit`, `image.delete` (Papierkorb), `album.edit`. Admin: alle, also zusätzlich `image.purge` (endgültig löschen), `image.manage` (Sichtbarkeit fremder Inhalte, nie Privates), `album.publish`, `user.read`, `user.manage`, `system.admin`. Weitere Berechtigungen gibt es nicht.
- Die Admin-Aktion ist die Kontenliste `GET /api/v1/accounts`; sie verlangt `user.read`.
- Ein Konto hat genau eine Rolle.
- Der Audit-Eintrag einer Ablehnung nennt zusätzlich die fehlende Berechtigung; andere Einträge haben dort nichts.
- Der Plan bleibt ungeteilt.
- OpenCode darf für diese Story die Branches `feat/roles-permissions` und die Tags `contracts-v0.5.0` (Haupt-Repo) und `v0.5.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Erlaubt | Admin ruft die Admin-Aktion auf | 200 mit Daten, kein Audit-Eintrag | – |
| Verboten | Viewer oder Editor, gleiche Anfrage | 403, `code` `FORBIDDEN`, keine Daten | ein Eintrag „Aktion abgewiesen“ mit Konto-ID, Request-ID und `user.read` |
| Ohne Session | kein oder ungültiges Cookie | 401 wie bisher, kein Eintrag | – |
| Anonym | anonymer Principal erreicht iam | – | abgewiesen, kein Eintrag, da kein Konto |
| Rolle geändert | Admin wird Viewer, Session läuft weiter | nächste Anfrage 403 | – |
| Outbox nicht beschreibbar | Viewer ruft auf | keine Daten | 500 oder 503 wie bei anderen Datenbankfehlern |
| Verbotener Aufrufer | gRPC `PERMISSION_DENIED` ohne Grund (AD-38) | weiterhin 503, nicht 403 | kein Eintrag |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/common/v1/{principal,error}.proto` -- `UserPrincipal.permissions` gibt es schon; `ErrorReason` erweitern
- `contracts/rust/src/lib.rs` -- `ApiCode`, `api_code()`; Tests zählen die Gründe (`5`) und prüfen `access.yaml` je Proto-Datei; Muster für eingebettete YAML: `access.rs`. Codegen-Liste in `codegen/src/main.rs`
- `contracts/openapi/api.yaml` -- `Code`-Liste muss `ApiCode::ALL` gleichen; Kopie in `web/contracts/`, daraus `npm run gen:api`; `web/src/app/api/envelope.ts` zählt die Codes auf
- `libs/service-core/src/caller.rs` -- `principal()` nimmt den Principal nur von der api an, bisher ungenutzt; hierher die Prüfung der Berechtigung (AD-36). `rejection.rs` -- Fehler mit Grund
- `services/iam/src/service.rs` -- `principal(account)` mit leeren Berechtigungen; `auth.rs` -- `SignedIn`, `resolve_session`, `open_session` geben nur die Konto-ID zurück; `bootstrap.rs::run` -- legt den Admin an
- `services/iam/src/audit.rs`, `services/api/src/audit.rs` -- Ereignisarten; `kind` hat in beiden Schemata einen `CHECK`
- `services/api/src/auth.rs` -- `resolve`, `Failure`, `failure()`; `envelope.rs` -- `Meta` kennt noch kein `count`
- `services/iam/tests/database.rs` -- `world()` löscht Tabellen namentlich; `deploy/ci/linux-check.sh` -- `request`, `db_admin`, `expect`/`sabotaged`; zählt in `recorded`/`waiting` Einträge
- Nicht anfassen: webauthn außer der Version, `deploy/postgres/setup.sql`, Seiten in `web/src/app/pages`

## Tasks & Acceptance

**Execution:**
- [x] `contracts/permissions/` -- `permissions.yaml` (Liste) und `roles.yaml` (Zuordnung) nach der freigegebenen Zuordnung, README
- [x] `contracts/` 0.5.0 -- Enums `Permission` und `Role` im Crate, per Test gleich den YAML-Dateien; `ErrorReason` für fehlende Berechtigung → `FORBIDDEN`; `AccountService/ListAccounts` mit Principal, `limit`/`offset` und Gesamtzahl, `access.yaml` nur für `api`; Ereignisart „Aktion abgewiesen“ und optionales Feld für die Berechtigung in `AuditEvent`; `GET /api/v1/accounts` in OpenAPI
- [x] `libs/service-core` 0.5.0 -- `caller`: Konto-ID eines Principal mit verlangter Berechtigung, sonst Ablehnung; Tests für anonym, fehlend, unbekannt
- [x] `services/iam/` -- Migration `0004`: Rolle am Konto (Vorgabe Viewer, erster Admin wird Admin), neue Ereignisart und Spalte für die Berechtigung; Berechtigungen im Principal bei Einrichtung, Anmeldung und Session; `ListAccounts` mit Prüfung und vorgemerkter Ablehnung; SQL-Tests je Matrixzeile
- [x] `services/api/` -- Migration `0002` für Ereignisart und Berechtigung; Route `/api/v1/accounts`, `Meta` mit `count`, `limit`, `offset`; 403; Abholer nach einer Ablehnung wecken; Tests
- [x] `services/webauthn/` -- nur auf `service-core` 0.5.0 heben
- [x] `web/` -- Vertragskopie, erzeugte Typen und `FORBIDDEN`; keine Oberfläche
- [x] `deploy/ci/linux-check.sh` -- über den HTTP-Socket mit in SQL angelegten Sessions: Viewer 403 samt Eintrag, Admin 200; Gegenprobe mit vertauschter Rolle
- [x] `architecture-geogallery.md`, `deferred-work.md`, READMEs -- nachziehen

**Acceptance Criteria:**
- Given ein Viewer und ein Admin mit gültiger Session, when beide auf dem Linux-Runner `GET /api/v1/accounts` aufrufen, then bekommt der Viewer 403 im Envelope und das Audit-Log genau einen Eintrag mit der `X-Request-ID` der Antwort und `user.read`; der Admin bekommt 200.
- Given der vor dieser Story angelegte erste Admin, when die Migration gelaufen ist, then kann er sich ohne neue Einrichtung anmelden und die Aktion ausführen.
- Given die Zuordnung in `contracts/permissions/`, when jemand dort oder im Crate eine Berechtigung allein ändert, then scheitert der Test.

## Implementation Notes

- Eigene Repos, je Branch `feat/roles-permissions` (lokal angelegt). Ausgangsstände: `libs/service-core` 0b4ff82a6bbc0b5f8442021369f22fd10b7bee46, `services/api` 9dc541be4d2ef5c207c10ca40802fb3b05edf06f, `services/iam` 9ed0057f9dbd1e10e4959d2feb3bdbc29c53468b, `services/webauthn` 1ad3ff1a1b3f7ab16e23a154cfa7840de1a92fcb, `web` 00e9f5f094b4e078cee592c764f4d6a682cc35a4.
- Die Tags `contracts-v0.5.0` und `v0.5.0` gibt es noch nicht. Bis zum Push lokal gegen die Arbeitsstände bauen, ohne dass lokale Pfade in einem Manifest oder Lockfile bleiben. Nichts pushen, taggen oder committen; Lockfiles, die die neuen Tags brauchen, als offen melden.
- Dateien mit Passwörtern oder Schlüsseln unter `.dev/config` nicht lesen und nicht ändern; SQL-Tests nur gegen `flagme_test`, nie gegen `flagme`. `linux-check.sh` läuft nur in der CI und kann lokal nur gelesen und auf Syntax geprüft werden.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 2, low 1.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Legt ein älterer Stand von iam den ersten Admin erst nach Migration `0004` an, wird er Viewer | low | reject | Stimmt: Der ältere Bootstrap nennt keine Rolle, und `run()` prüft sie bei einem vorhandenen Konto nicht. Trifft nur eine leere Datenbank mit neuem Schema und altem Programm; der schon angelegte Admin ist über die Migration abgedeckt. Die Behebung bräuchte einen Trigger oder ein neues Schreibrecht auf Rollen für `iam_app` |
| `AccountsResponse.meta` wird in TypeScript zu `Record<string, never>` | medium | patch | `web/src/app/api/schema.ts:245`; `count`, `limit`, `offset` sind damit für Story 7 nicht typgerecht nutzbar, und `required` geht verloren |
| Eine nur im Crate ergänzte Berechtigung oder Rolle, die in `ALL` fehlt, fällt keinem Test auf | medium | patch | Beide Tests vergleichen mit `ALL`, nicht mit dem Enum; das dritte Abnahmekriterium verlangt, dass der Test scheitert |

## Design Notes

- Die Vorgabe Viewer hält einen älteren Stand von iam gegen das neue Schema lauffähig und gibt im Zweifel am wenigsten Rechte.
- Die Ablehnung hat keine Änderung, an die sie sich hängen könnte; iam schreibt sie in einer eigenen Transaktion, bevor es antwortet.
- Die api muss vor iam auf dem neuen Stand sein, sonst bleiben Einträge der neuen Art bis dahin in iam liegen.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `buf lint`, `buf breaking` gegen `contracts-v0.4.0` -- erwartet: ohne Fehler
- `npm test`, `npm run build` in `web` -- erwartet: grün
- `deploy/dev/flagme test-db` und `e2e` -- erwartet: grün
- Linux-Lauf der CI -- erwartet: grün, mit den neuen Prüfungen
