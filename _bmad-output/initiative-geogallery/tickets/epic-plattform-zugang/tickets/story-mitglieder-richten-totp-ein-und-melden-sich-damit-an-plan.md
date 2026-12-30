---
title: 'Mitglieder richten TOTP ein und melden sich damit an'
type: feature
ticket: '8'
created: '2026-12-30'
status: built
baseline_revision: '97ad193d95160ad5985e54d7e30920b4e900a129'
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

**Problem:** Mitglieder kommen nur mit ihrem Passkey hinein. Wer ihn gerade nicht zur Hand hat, ist ausgesperrt.

**Approach:** Nach dem Passkey bietet die Einrichtungsseite TOTP an: QR-Code scannen, mit einem Code bestätigen oder überspringen. Danach genügen Benutzername und Code zur Anmeldung. iam prüft, speichert das Geheimnis verschlüsselt und bremst Fehlversuche je Konto.

## Boundaries & Constraints

**Always:** Codes nach RFC 6238 mit SHA-1, 6 Stellen, 30 s, höchstens ein Schritt Abweichung. Jeder Zeitschritt gilt je Konto einmal, auch der Code der Bestätigung. Das Geheimnis hat 20 zufällige Byte, erscheint nur in der Antwort beim Beginn der Einrichtung und in keinem Log; in der Datenbank steht es nur mit `iam-key` verschlüsselt, samt `key_id`, per AAD an Tabelle und Zeilen-ID gebunden (AD-26). TOTP gilt erst nach der Bestätigung. Jede abgewiesene Anmeldung bekommt dieselbe Antwort, ob Name, Code, Status, fehlendes TOTP oder Bremse der Grund ist. Zählen, Prüfen und Verbrauchen eines Codes laufen unter der Sperre des Kontos; ein Fehlversuch bleibt gespeichert. Die Bremse trifft nie den Passkey. Bestätigung und Anmeldung stehen mit ihrer Änderung in einer Transaktion im Audit-Log (AD-35). Vertrag und Schema nur additiv (AD-28).

**Never:** TOTP ohne Passkey einrichten; ein aktives TOTP ersetzen oder löschen (Story 9 setzt Faktoren zurück); Rate Limit je Session und IP, CSRF-Token (Story 10); Wiederherstellungscodes; Schlüsselwechsel für `iam-key`; neue Aufrufkanten, Berechtigungen oder Lizenzen.

**Decisions (Nutzer, 2026-12-30):**
- TOTP lässt sich direkt nach dem Passkey und später von der Startseite einrichten, beides nur, wenn die Anmeldung höchstens 10 Minuten alt ist.
- Bremse: nach 5 Fehlversuchen in Folge 1 Minute, danach je Fehlversuch doppelt so lang, höchstens 1 Stunde. Nur eine Anmeldung mit TOTP setzt sie zurück.
- Den QR-Code erzeugt iam mit der Crate `qrcodegen` 1.8.0 (MIT); die Oberfläche zeichnet nur das Ergebnis.
- Der Plan bleibt ungeteilt.
- OpenCode darf für diese Story den Branch `feat/totp` (alle sechs Repos) und die Tags `contracts-v0.7.0` (Haupt-Repo) und `v0.7.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Einrichtung beginnen | angemeldet, kein aktives TOTP | 200 mit Geheimnis und QR-Code; ein offener Versuch wird ersetzt | – |
| Bestätigen | richtiger Code, Versuch höchstens 15 min alt | TOTP aktiv, ein Ereignis `totp_registered` | – |
| Anmeldung zu alt | Session älter als 10 min | nichts geändert, Oberfläche bittet um neue Anmeldung | 403 `LOGIN_TOO_OLD` |
| Falsch bestätigt | falscher Code | nicht aktiv, neuer Versuch möglich | 400 `TOTP_CODE_INVALID` |
| Nicht möglich | TOTP schon aktiv; Bestätigung ohne offenen Versuch | nichts geändert | 409 `CHANGE_NOT_ALLOWED` |
| Anmelden | Name und richtiger Code | 200, Session-Cookie, `signed_in` | – |
| Abgewiesen | falscher oder benutzter Code, unbekannter Name, kein aktives TOTP, Konto nicht aktiv | keine Session | 401 `LOGIN_FAILED` |
| Gebremst | richtiger Code während der Bremse | keine Session, zählt nicht als Fehlversuch | 401 `LOGIN_FAILED` |
| Derselbe Code zweimal gleichzeitig | – | genau eine Session | die andere 401 |
| Schlüssel falsch oder Zeile vertauscht | Entschlüsseln scheitert | keine Session, Fehler im Log ohne Inhalt | 500 `INTERNAL_ERROR` |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/iam/v1/{auth,audit}.proto`, `access.yaml` (Reihenfolge der Protos), `common/v1/error.proto`, `openapi/api.yaml`, `rust/src/lib.rs` -- `ApiCode::ALL` gleich `Code`-Enum, Grund → Code; Tests zählen beide. `rust/src/gen` erzeugt `rust/codegen`
- `libs/service-core/src/secrets.rs` -- `Key` (XChaCha20-Poly1305, `Debug` ohne Inhalt); hier Ver- und Entschlüsseln von Datenbankwerten ergänzen, nicht in iam
- `services/iam/src/auth.rs` -- `open_session` verlangt `lock_account` und Statusprüfung; `session_is_valid!`, `purge`, `AuthError`; `finish_login` als Muster. `service.rs` -- `finishing`, `principal`. `bootstrap.rs` -- `valid_user_name`, `lock_account`
- `services/iam/src/{settings,main}.rs` -- `deny_unknown_fields`; neues Pflichtfeld `totp_key_file`. `lib.rs` -- `MIN_SCHEMA_VERSION`
- `services/{iam,api}/src/audit.rs` -- `Event`, `kind`, `stored`; `CHECK` auf `kind` in beiden Schemata; neue Migrationen iam `0006`, api `0004`
- `services/api/src/{auth,lib}.rs` -- `Failure`, `resolve`, `signed_in`, `Me`; alle Antworten tragen schon `no-store`
- `web/src/app/` -- `auth/auth.service.ts`, `pages/{setup,home}`, `api/envelope.ts`; Feld- und Knopfstile in `pages/accounts/labels.ts`; `web/contracts/api.yaml` ist eine Kopie, daraus `npm run gen:api`
- Tests: `services/iam/tests/database.rs::world` löscht Tabellen namentlich; `services/api/tests/auth.rs` mit `FakeIam`; `web/e2e/passkey.mjs`
- `deploy/dev/flagme` (`setup`, `prepare`), `deploy/ci/linux-setup.sh`, `linux-check.sh` (`files_private`) -- Schlüsseldatei `iam-totp.key`
- `totp-rs` 6.0.0: `default-features = false` mit `alloc`, `otpauth`, `zeroize`; `check(code, zeit)` liefert den getroffenen Zeitschritt
- Nicht anfassen: webauthn außer der Version, `deploy/postgres/setup.sql`, `contracts/permissions/`, `.dev/config`

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` 0.7.0 -- `AuthService`: Einrichtung beginnen und bestätigen (mit Session-Token), Anmeldung mit Name und Code; `has_totp` neben dem Principal; Gründe und Codes für falsche Bestätigung und zu alte Anmeldung; Ereignis `TOTP_REGISTERED`; Endpunkte `/api/v1/totp/start`, `/totp/finish`, `/login/totp`; `Me.hasTotp`
- [x] `libs/service-core` 0.7.0 -- neuer Vertrag; Datenbankwerte ver- und entschlüsseln, Tests für fremde AAD, falschen Schlüssel und falsche `key_id`
- [x] `services/iam/` -- Migration `0006` mit Rechten je Spalte; Modul `totp`; Bremse; offene Versuche aufräumen; SQL-Tests je Matrixzeile, für gleichzeitige Codes und für „kein Klartext in der Tabelle“; RFC-6238-Testvektoren
- [x] `services/api/` -- Migration `0004`; Endpunkte, `Me.hasTotp`, neue Codes, Abholer wecken; Tests
- [x] `services/webauthn/` -- nur `service-core` 0.7.0
- [x] `web/` -- Vertragskopie, Typen; TOTP-Schritt mit QR-Code, Geheimnis als Text und „Überspringen“; Knopf auf der Startseite, solange TOTP fehlt; Anmeldung mit Name und Code; Hinweis, dass nach mehreren Fehlversuchen nur Warten hilft; bedienbar per Tastatur und Screenreader; Tests
- [x] `deploy/dev/flagme`, `deploy/ci/` -- eigener Schlüssel für TOTP, privat wie die anderen, mit Gegenprobe
- [ ] `web/e2e/` -- Mitglied richtet TOTP ein, meldet sich damit an, benutzter Code wird abgewiesen; Geheimnis und Codes in keinem Log
- [x] Architektur (Stack, AD-47), `deferred-work.md`, READMEs -- nachziehen

**Acceptance Criteria:**
- Given ein Mitglied hat gerade seinen Passkey eingerichtet, when es den QR-Code scannt und den Code bestätigt, then meldet es sich danach nur mit Benutzername und einem neuen Code an.
- Given ein bestehendes Konto ohne TOTP, when es sich frisch anmeldet, then kann es TOTP von der Startseite aus einrichten.
- Given ein gebremstes Konto, when das Mitglied seinen Passkey nutzt, then ist es angemeldet.
- Given ein aktives TOTP, when die Tabellen von iam gelesen werden, then steht das Geheimnis dort in keiner Schreibweise.
- Given ein gesperrtes Konto, when ein richtiger Code kommt, then entsteht keine Session.

## Implementation Notes

- Eigene Repos, je Branch `feat/totp`, schon angelegt. Ausgangsstände: Haupt-Repo 97ad193d95160ad5985e54d7e30920b4e900a129, `libs/service-core` 52948224117f0ae1b4f115c1c43d8f69a4a81efc, `services/api` c45fc8b5a3e07428c4a4d09edc1a4eefa7285ecc, `services/iam` 8bf86984753b1d95e1bf6c6c1ad80a6afbff8675, `services/webauthn` a5245c1ab782835e27ad403d60e86a37421ea15d, `web` e9951a738023b599344a2021e68907f6dfd2c436.
- Nichts pushen, nichts taggen, nicht committen. `.dev/config` nicht lesen oder ändern; `test-db` läuft ohne neues `setup`, `e2e` erst danach. SQL-Tests nur gegen `flagme_test`. `linux-check.sh` läuft nur in der CI.
- Bis die Tags existieren, lokal gegen die Arbeitsstände bauen; keine lokalen Pfade in Manifesten oder Lockfiles.
- Vor `start` und `e2e` muss der Nutzer `deploy/dev/flagme setup` erneut ausführen; Passwörter und Zertifikat dürfen bleiben.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 3, low 1, false 1. Prüfer: `quick`, dazu `agy-review` für den sicherheitskritischen Teil.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Bestätigen kann Erfolg melden, ohne TOTP zu aktivieren (beide Prüfer) | medium | patch | `finish_totp` liest ohne Zeilensperre und prüft die Zahl der geänderten Zeilen nicht; `purge` löscht ohne `lock_account`. Trifft es dazwischen, steht `totp_registered` im Audit-Log, die Zeile fehlt |
| Parallele Versuche verraten, ob es ein Konto gibt (`agy-review`) | medium | patch | Bekannte Namen warten an derselben Kontosperre, unbekannte bekommen je Aufruf eine neue `uuidv7()` und warten nie |
| Antwortzeit verrät aktives, ungebremstes TOTP (beide Prüfer) | medium | defer | Nur dort ändert der Fehlversuch eine Zeile und das Festschreiben wartet auf die Platte. Aus dem Code geschlossen, nicht gemessen; nur sinnvoll zusammen mit dem Rate Limit aus Story 10 zu lösen |
| Lockfiles passen nicht zu den Manifesten | low | reject | Stimmt, ist aber der geplante Schritt nach den Tags (Implementation Notes), kein Fehler im Code |
| Ablauf im Browser nicht belegt | false | reject | Kein Fehler im Code; der Lauf steht noch aus und braucht vorher `setup` durch den Nutzer |

## Design Notes

- Der Session-Token statt des Principal geht an die Einrichtung, weil iam das Alter der Anmeldung prüfen können muss; iam besitzt die Sessions.
- Unbekannte Namen durchlaufen dieselbe Rechnung mit einem Ersatzgeheimnis, damit die Antwortzeit wenig verrät.
- Die api wird vor iam aktualisiert, sonst bleibt `totp_registered` in der Outbox liegen.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `buf lint` und `buf breaking` gegen `contracts-v0.6.0` -- erwartet: ohne Fehler
- `npm test -- --watch=false`, `npm run build` in `web` -- erwartet: grün
- `deploy/dev/flagme test-db` und `deploy/dev/flagme e2e` -- erwartet: grün
- Linux-Lauf der CI -- erwartet: grün, mit den neuen Prüfungen
