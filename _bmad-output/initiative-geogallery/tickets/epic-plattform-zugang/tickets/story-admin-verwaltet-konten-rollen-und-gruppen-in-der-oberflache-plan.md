---
title: 'Admin verwaltet Konten, Rollen und Gruppen in der Oberfläche'
type: feature
ticket: '7'
created: '2026-12-30'
status: built
baseline_revision: 'ffc73eaf57eefc6fe396b5f31d4d886c41d37a5d'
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

**Problem:** Außer dem ersten Admin kann niemand ein Konto bekommen. Rollen stehen nur in der Datenbank, Gruppen gibt es nicht, und ein Konto lässt sich nicht sperren.

**Approach:** iam bekommt Methoden zum Anlegen und Ändern von Konten und zum Anlegen von Gruppen, die api die passenden Endpunkte und die Web-Oberfläche den Bereich „Konten“ für Admins. Ein neues Konto liefert einen Einrichtungslink, den der Admin sieht und selbst weitergibt.

## Boundaries & Constraints

**Always:** iam prüft jede Aktion: Ansehen verlangt `user.read`, Ändern `user.manage`, auch bei Gruppen; die Oberfläche blendet nur aus (AD-10). Jede Änderung und ihr Audit-Ereignis stehen in derselben Transaktion (AD-35); Ereignisse enthalten nur IDs und Codes, nie Namen (AD-44). Eine Änderung mit mehreren Feldern gilt ganz oder gar nicht. Deaktiviert und gesperrt wirken gleich: Anmeldung und Einrichtung werden abgewiesen, alle Sessions des Kontos gelöscht, auch die einer gerade laufenden Anmeldung; nach dem Aktivieren lebt keine alte Session wieder auf. Der Link gilt 24 h und einmal, erscheint genau einmal in der Antwort und in keinem Log; gespeichert ist nur sein Hash. Der erste Admin behält immer die Rolle Admin. Vertrag und Schema nur additiv (AD-28).

**Never:** TOTP (Story 8); Faktoren zurücksetzen (Story 9); CSRF-Token und Rate Limit (Story 10); Konten löschen; Benutzer- oder Anzeigenamen ändern; Gruppen umbenennen oder löschen; Wirkung von Gruppen auf Bilder; E-Mail-Versand; Ansicht des Audit-Logs; neue Berechtigungen, Aufrufkanten oder Lizenzen.

**Decisions (Nutzer, 2026-12-30):**
- Kein Admin ändert eigene Rolle oder eigenen Status, damit immer ein aktiver Admin bleibt. Den ersten Admin kann ein anderer Admin sperren, aber nicht herabstufen.
- Solange ein aktives Konto keinen Passkey hat, kann der Admin einen neuen Link erzeugen; der alte wird ungültig. Auch Deaktivieren und Sperren machen einen offenen Link ungültig.
- Ein Audit-Eintrag nennt handelndes Konto, betroffenes Konto, Gruppe und den neuen Wert von Rolle oder Status.
- Der Plan bleibt ungeteilt.
- OpenCode darf für diese Story die Branches `feat/admin-accounts` (alle sechs Repos) und die Tags `contracts-v0.6.0` (Haupt-Repo) und `v0.6.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Konto anlegen | Name, Anzeigename, Rolle, Gruppen | 201 mit Konto, Link und Ablaufzeit | – |
| Name vergeben | Benutzername oder Gruppenname (ohne Groß/Klein) existiert | nichts geändert | 409 `USER_NAME_TAKEN` bzw. `GROUP_NAME_TAKEN` |
| Eingabe ungültig | Zeichen, Länge, Rolle oder Status unbekannt, unbekannte Gruppe | nichts geändert | 400 `INVALID_REQUEST` |
| Konto unbekannt | Ändern mit fremder ID | – | 404 `NOT_FOUND` |
| Sperren | aktives Konto mit Session | nächste Anfrage 401, neue Anmeldung abgewiesen | – |
| Sperren während der Anmeldung | beides gleichzeitig | keine gültige Session bleibt, auch nicht nach dem Aktivieren | Anmeldung abgewiesen |
| Verbotene Änderung | eigene Rolle oder eigener Status; erster Admin herabgestuft; neuer Link trotz Passkey oder bei nicht aktivem Konto | nichts geändert | 409 `CHANGE_NOT_ALLOWED` |
| Zwei Admins sperren sich gegenseitig | gleichzeitig | genau einer gelingt | der andere 401 oder 403 |
| Neuer Link | aktives Konto ohne Passkey | 201 mit Link; der alte wird abgewiesen | – |
| Unveränderter Wert | Rolle, Status oder Gruppe wie bisher | 200, kein Ereignis | – |
| Ohne Berechtigung | Viewer oder Editor ändert etwas | nichts geändert | 403, ein Eintrag mit `user.manage` |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/iam/v1/account.proto` -- `AccountService`, `Account`; hier erweitern. `audit.proto` -- `AuditEventKind`, `AuditEvent` (`account_id` = wer handelt). `common/v1/error.proto` + `rust/src/lib.rs` -- Grund → `ApiCode`; Tests zählen Gründe (6) und Codes (12). `access.yaml` in Reihenfolge der Protos
- `contracts/openapi/api.yaml` -- `Code`-Enum gleich `ApiCode::ALL`; `Me` hat nur `userId`. Kopie in `web/contracts/`, daraus `npm run gen:api`; `web/src/app/api/envelope.ts` zählt Codes auf
- `services/iam/src/accounts.rs` -- `Accounts::require` (Prüfung samt Ablehnung), `list`; `bootstrap.rs` -- `valid_user_name`, `lock_account`, Erzeugen des Links: gemeinsam nutzen; `bin/bootstrap.rs` -- baut die Adresse aus `public_url`, Token im Fragment
- `services/iam/src/auth.rs` -- `session_is_valid!` prüft den Status schon bei jeder Anfrage; `finish_login` nimmt `lock_account` nicht; `Account`, `open_session`, `resolve_session` → `service.rs::principal` setzt `group_ids` leer
- `services/iam/src/audit.rs`, `services/api/src/audit.rs` -- `Event`, `stored`, `Rows`; `CHECK` auf `kind` in beiden Schemata. `iam_app` hat auf `accounts` nur `SELECT, INSERT`
- `services/api/src/{accounts,auth,envelope}.rs` -- `Failure`, `resolve`, `respond`, `audit.now()` nach jeder Änderung
- `web/src/app/` -- Muster: `auth/auth.service.ts` (Ergebnis-Typen, `isEnvelope`), `pages/home`; `libs/ui` hat nur Card und Badge
- Tests: `services/iam/tests/database.rs::world` löscht Tabellen namentlich; `services/api/tests/auth.rs` hat `FakeIam`; `web/e2e/passkey.mjs` mit erwarteten Ereignissen, `deploy/dev/flagme e2e`; `deploy/ci/linux-check.sh`: `new_session`, `accounts_*`, `swap_roles`
- Nicht anfassen: webauthn außer der Version, `deploy/postgres/setup.sql`, `roles.yaml`, `permissions.yaml`

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` 0.6.0 -- Methoden für Konto anlegen und ändern, neuen Link, Gruppen auflisten und anlegen; `Account` mit Gruppen und „hat Passkey“; Ereignisarten für Konto angelegt, Link ausgestellt, Rolle, Status, Gruppe angelegt, Mitglied hinzugefügt und entfernt, mit Feldern für Betroffenes; Gründe und Codes; Endpunkte unter `/api/v1/accounts` und `/api/v1/groups`; `Me.permissions`; README
- [x] `libs/service-core` 0.6.0 -- nur auf den neuen Vertrag heben
- [x] `services/iam/` -- Migration `0005`: Gruppen, Mitgliedschaften, Ereignisfelder, Rechte je Spalte; Methoden; Gruppen im Principal; Anmeldung und Sperre über `lock_account` ordnen; Rolle und Status des Handelnden in derselben Transaktion erneut prüfen; SQL-Tests je Matrixzeile und für gleichzeitiges Sperren
- [x] `services/api/` -- Migration `0003` für die Ereignisse; Endpunkte, `Me.permissions`, neue Codes, Abholer wecken; Tests
- [x] `services/webauthn/` -- nur auf `service-core` 0.6.0 heben
- [x] `web/` -- Vertragskopie, Typen, Codes; `/admin/accounts` mit Liste, Anlegen, Ändern, Gruppen und einmaliger Anzeige des Links mit Kopierknopf; Eintrag im Menü nur mit `user.read`; bedienbar per Tastatur und Screenreader; Tests
- [x] `web/e2e/`, `deploy/dev/flagme` -- ganzer Ablauf des ersten Abnahmekriteriums in Chrome mit zweitem virtuellem Passkey
- [x] `deploy/ci/linux-check.sh` -- Viewer darf nicht ändern, Admin sperrt eine laufende Session; je mit Gegenprobe
- [x] `architecture-geogallery.md`, `deferred-work.md`, READMEs -- nachziehen

**Acceptance Criteria:**
- Given ein angemeldeter Admin, when er in der Oberfläche ein Konto mit Rolle und Gruppe anlegt und das Mitglied den Link öffnet, then richtet es einen Passkey ein und meldet sich an.
- Given dieses Mitglied ist angemeldet, when der Admin das Konto sperrt, then ist seine Session nach höchstens 60 s ungültig und eine neue Anmeldung wird abgewiesen.
- Given diese Schritte, when das Audit-Log gelesen wird, then steht dort je Änderung genau ein Eintrag mit handelndem und betroffenem Konto und der `X-Request-ID` der Antwort.
- Given ein Viewer, when er die Adresse der Kontenverwaltung direkt öffnet, then sieht er keine Kontodaten.

## Implementation Notes

- Eigene Repos, je Branch `feat/admin-accounts`. Ausgangsstände: Haupt-Repo ffc73eaf57eefc6fe396b5f31d4d886c41d37a5d, `libs/service-core` 0b62386965e1c1e9541db316d96401315c0c3738, `services/api` 0aab9e6ea88a789274af53aebd17c87b84fb9167, `services/iam` ff0fdccf3e27289780b818f0e16f968c3e3718a0, `services/webauthn` d191cf3672d502d2b9db38785a5e6b8c1895f4fe, `web` 9015abcbe6d2dc00baced54e090abc7769688a51.
- Bis die Tags `contracts-v0.6.0` und `v0.6.0` existieren, lokal gegen die Arbeitsstände bauen; keine lokalen Pfade in Manifesten oder Lockfiles. Nichts pushen.
- `.dev/config` nicht lesen oder ändern; SQL-Tests und e2e nur gegen `flagme_test`. `linux-check.sh` läuft nur in der CI.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 5, low 1. Prüfer: `quick`, dazu `agy-review` für den sicherheitskritischen Teil.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Ausfall beim Blättern löscht den angezeigten Einrichtungslink | medium | patch | `accounts.ts`: `turnPage` ruft `load` ohne `place`, `unavailable` geht so an `leave`, das `link` leert; `create` vermeidet genau das |
| „Abbrechen“ während des Speicherns verdeckt einen Fehler | medium | patch | Der Knopf trägt nur `aria-disabled`, `stopEditing` prüft `busy` nicht; die Meldung erscheint nur im geschlossenen Editor |
| `me()` liefert nach Anmeldung, Einrichtung oder Abmeldung eine ältere Antwort | medium | patch | `auth.service.ts`: `pendingMe` überlebt den Kontowechsel, `know` schützt nur das Signal, nicht das Ergebnis; `App` fragt jetzt auf jeder Seite |
| Nach dem Sperren bleibt der widerrufene Link kopierbar | medium | patch | `save` kennt das Konto des Links nicht; iam widerruft ihn in `change_status` |
| Lockfiles stehen auf 0.5.0 | low | reject | Stimmt, ist aber der geplante Schritt nach dem Push der Tags (Implementation Notes), kein Fehler im Code |
| Ab 100 unbekannten Ereignissen am Anfang der Outbox kommen auch bekannte nicht mehr an (`agy-review`) | medium | defer | Stimmt: `list` hat keinen Cursor, `collect` quittiert Unbekanntes nicht. Besteht seit Story 5, tritt nur auf, wenn iam neuer ist als die api; nichts geht verloren |

## Design Notes

- Eine Sperre wirkt sofort, weil die api jede Session bei jeder Anfrage über iam auflöst. Das Löschen der Sessions verhindert nur das Wiederaufleben.
- iam baut den fertigen Link, weil es `public_url` kennt und der Bootstrap es genauso macht.
- Bis Story 10 schützen `SameSite=Strict` und die Pflicht zu JSON-Anfragen vor fremden Seiten.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `buf lint` und `buf breaking` gegen `contracts-v0.5.0` -- erwartet: ohne Fehler
- `npm test -- --watch=false`, `npm run build` in `web` -- erwartet: grün
- `deploy/dev/flagme test-db` und `deploy/dev/flagme e2e` -- erwartet: grün
- Linux-Lauf der CI -- erwartet: grün, mit den neuen Prüfungen
