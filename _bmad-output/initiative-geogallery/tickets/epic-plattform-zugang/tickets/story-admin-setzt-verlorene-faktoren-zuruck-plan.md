---
title: 'Admin setzt verlorene Faktoren zurück'
type: feature
ticket: '9'
created: '2026-12-30'
status: built
baseline_revision: '1cfaa3ca4fa2f1c9a36b907f2b0564b6e8a341b1'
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

**Problem:** Wer Passkey und TOTP verliert, kommt nicht mehr hinein. Ein neuer Einrichtungslink ist gesperrt, solange iam den alten Passkey kennt, und ein gestohlener Passkey bleibt gültig.

**Approach:** In der Kontenverwaltung setzt ein Admin die Faktoren eines Kontos zurück. iam löscht in einem Schritt alle Passkeys, TOTP und Sessions des Kontos und stellt einem aktiven Konto einen neuen Einrichtungslink aus, den der Admin sieht und selbst weitergibt.

## Boundaries & Constraints

**Always:** Verlangt `user.manage`, geprüft von iam und in derselben Transaktion erneut (AD-10). Löschen, neuer Link und die Ereignisse `factors_reset` und, mit Link, `setup_link_issued` gelten zusammen oder gar nicht (AD-35). Alles läuft unter der Sperre beider Konten: Keine gleichzeitige Anmeldung, Einrichtung oder TOTP-Bestätigung hinterlässt danach eine Session oder einen alten Faktor. Auch offene TOTP-Versuche und der alte Link enden. Der Link erscheint genau einmal in der Antwort und in keinem Log. Rolle, Status und Gruppen bleiben. Die Oberfläche fragt vor dem Zurücksetzen nach. Vertrag und Schema nur additiv (AD-28).

**Never:** Einzelne Faktoren entfernen; Selbstbedienung für Mitglieder; Wiederherstellungscodes; E-Mail-Versand; CSRF-Token und Rate Limit (Story 10); Änderungen am Bootstrap; neue Berechtigungen, Aufrufkanten oder Lizenzen.

**Decisions (Nutzer, 2026-12-30):**
- Kein Admin setzt eigene Faktoren zurück, das kann nur ein anderer Admin.
- Bei einem gesperrten oder deaktivierten Konto werden die Faktoren gelöscht, aber kein Link ausgestellt; der Status bleibt. Nach dem Aktivieren erzeugt der Admin den Link mit dem vorhandenen Knopf „Neuer Link“.
- Der Plan bleibt ungeteilt.
- OpenCode darf für diese Story den Branch `feat/reset-factors` (alle sechs Repos) und die Tags `contracts-v0.8.0` (Haupt-Repo) und `v0.8.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Zurücksetzen | aktives Konto mit Passkey, mit oder ohne TOTP | 200 mit Konto (`hasPasskey` false), Link und Ablaufzeit; zwei Ereignisse | – |
| Nicht aktives Konto | gesperrt oder deaktiviert, mit Passkey | 200 mit Konto, ohne Link; nur `factors_reset`; Status bleibt | – |
| Eigenes Konto | Admin setzt sich selbst zurück | nichts geändert | 409 `CHANGE_NOT_ALLOWED` |
| Danach alte Faktoren | alter Passkey oder alter TOTP-Code | keine Session | 401 `LOGIN_FAILED` |
| Laufende Session | Mitglied ist angemeldet | nächste Anfrage abgewiesen | 401 |
| Gleichzeitig | Anmeldung oder TOTP-Bestätigung des Kontos | keine Session und kein Faktor bleibt übrig | der Vorgang wird abgewiesen |
| Nichts zurückzusetzen | Konto ohne Passkey, auch beim zweiten Klick | nichts geändert, der erste Link gilt weiter | 409 `CHANGE_NOT_ALLOWED` |
| Konto unbekannt | fremde ID | – | 404 `NOT_FOUND` |
| Ohne Berechtigung | Viewer oder Editor | nichts geändert | 403, ein Eintrag mit `user.manage` |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/iam/v1/account.proto` -- `AccountService`; neue Methode `ResetFactors`. `audit.proto` -- `AuditEventKind` (nächster Wert 14), Kommentar zu `target_account_id`; `access.yaml` in Reihenfolge der Protos; `openapi/api.yaml` -- Muster `/api/v1/accounts/{accountId}/setup-link`; `rust/src/gen` erzeugt `rust/codegen`. Keine neuen Gründe oder Codes
- `services/iam/src/accounts.rs` -- `begin_change` (sperrt beide Konten, prüft den Handelnden erneut), `renew_link` als Muster, `load`, `setup_link`; das Löschen der Sessions aus `change_status` gemeinsam nutzen; Test `a_principal_from_elsewhere_counts_for_nothing` erweitern
- `services/iam/src/auth.rs` -- `purge` löscht erst `iam.totp`, dann `iam.sessions` nach ID: dieselbe Reihenfolge einhalten, sonst Verklemmung. `finish_login` und `finish_setup` prüfen unter `lock_account` schon, ob Passkey und Link noch gelten; Kommentar an `run_purge` nachziehen
- `services/iam/src/link.rs` -- `issue` ersetzt den offenen Link, `has_passkey`
- `services/iam/migrations/0007`, `services/api/migrations/0005` -- `kind`- und `target`-`CHECK` erweitern; `iam_app` fehlt `DELETE` auf `iam.passkeys`. `MIN_SCHEMA_VERSION` in beiden `lib.rs`
- `services/{iam,api}/src/audit.rs` -- `Event`, `kind`, `stored`, `Details::of`
- `services/api/src/accounts.rs` -- `create_setup_link` als Muster (`Nothing`, `changed`, `SetupLinkView`); Route in `lib.rs`
- `web/src/app/` -- `accounts/accounts.service.ts` (`parseCreated`), `pages/accounts/accounts.{ts,html}` (`show`, `run`, `renewLink`); `web/contracts/api.yaml` ist eine Kopie, daraus `npm run gen:api`
- Tests: `services/iam/tests/database.rs` (`member`, `state`, `details`, `a_login_never_outruns_the_lock`, `begin_totp`), `services/api/tests/{auth,database}.rs` mit `FakeIam`, `web/e2e/passkey.mjs`
- Nicht anfassen: webauthn außer der Version, `contracts/permissions/`, `deploy/`, `.dev/config`, `services/iam/src/bootstrap.rs`

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` 0.8.0 -- `ResetFactors`, Ereignis `FACTORS_RESET` mit betroffenem Konto, Endpunkt `POST /api/v1/accounts/{accountId}/reset-factors`; der Link fehlt in der Antwort, wenn das Konto nicht aktiv ist
- [x] `libs/service-core` 0.8.0 -- nur auf den neuen Vertrag heben
- [x] `services/iam/` -- Migration `0007`, Methode, Ereignis; SQL-Tests je Matrixzeile, für gleichzeitige Anmeldung und TOTP-Bestätigung und für „ohne Ereignis keine Änderung“
- [x] `services/api/` -- Migration `0005`, Endpunkt, Ereignis, Abholer wecken; Tests
- [x] `services/webauthn/` -- nur `service-core` 0.8.0
- [x] `web/` -- Vertragskopie, Typen; Knopf „Faktoren zurücksetzen“ mit Rückfrage in der Zeile fremder Konten mit Passkey; danach die vorhandene Anzeige des Links oder der Hinweis, dass es ihn nach dem Aktivieren gibt; bedienbar per Tastatur und Screenreader; Tests
- [x] `web/e2e/passkey.mjs` -- Ablauf des ersten Abnahmekriteriums; neuer Link in keinem Log
- [x] Architektur (AD-47), `deferred-work.md`, READMEs -- nachziehen; zurückstellen: Verliert der einzige Admin alle Faktoren, hilft heute nur ein Eingriff in der Datenbank

**Acceptance Criteria:**
- Given ein Mitglied mit Passkey und TOTP, when der Admin dessen Faktoren zurücksetzt, then scheitert die Anmeldung mit beiden, und der neue Link richtet einen neuen Passkey ein.
- Given dieses Zurücksetzen, when das Audit-Log gelesen wird, then stehen dort `factors_reset` und `setup_link_issued` mit handelndem und betroffenem Konto und derselben `X-Request-ID`.
- Given ein gesperrtes Konto wurde zurückgesetzt, when der Admin es aktiviert, then gilt der alte Passkey nicht, und „Neuer Link“ steht bereit.
- Given die Rückfrage in der Oberfläche, when der Admin abbricht, then geht keine Anfrage hinaus.

## Implementation Notes

- Eigene Repos, je Branch `feat/reset-factors`, schon angelegt. Ausgangsstände: Haupt-Repo 1cfaa3ca4fa2f1c9a36b907f2b0564b6e8a341b1, `libs/service-core` 36c917508e4d34a6456f65524241aa947e74cde3, `services/api` 52111eaa8d519bbeae84af4979b20ecfe0777298, `services/iam` ffcd9cdfdd7d94e6910055c8c4b5cfbac500b28c, `services/webauthn` 09dfa72aa814610871e3f044f844800db2ced762, `web` c77efa2aa5a0960d90b1dca7e854c36a82544d18.
- Nichts pushen, nichts taggen, nicht committen. Bis die Tags existieren, lokal gegen die Arbeitsstände bauen; keine lokalen Pfade in Manifesten oder Lockfiles.
- `.dev/config` nicht lesen oder ändern; SQL-Tests und e2e nur gegen `flagme_test`. `linux-check.sh` läuft nur in der CI.

## Plan Change Log

## Review Triage Log

Durchgang 1: high 1, medium 1, low 3. Prüfer: `quick`, dazu `agy-review` für den sicherheitskritischen Teil.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Ein eben zurückgesetzter Admin kann mit einer schon laufenden Anfrage noch handeln, etwa den anderen zurücksetzen und dessen Link bekommen (beide Prüfer) | high | patch | `begin_change` prüft unter der Sperre nur Rolle und Status, `reset_factors` ändert beide nicht. Geprüft wird jetzt, ob der Handelnde noch eine Session hat; ein Passkey als Bedingung bräche `linux-check.sh`, dessen Sessions ohne Passkey entstehen |
| Nach 409 verdeckt „nicht erlaubt“ den Ausfall beim Neuladen (beide Prüfer) | medium | patch | `load` lässt `state` auf `ready` und setzt den Ausfall, `resetFactors` überschreibt ihn; die Zeile bleibt veraltet |
| api meldet 200, wenn einem aktiven Konto der Link fehlt | low | reject | iam stellt ihn in derselben Transaktion immer aus; nicht erreichbar, die Oberfläche weist eine solche Antwort ab. Die Prüfung wäre zusätzlicher Code |
| README der api: Komma fehlt, Satz unverständlich | low | patch | erster Absatz |
| README von iam: „Nur eine Anmeldung mit TOTP setzt zurück“ stimmt nicht mehr | low | patch | Das Zurücksetzen löscht die Zeile samt Bremse |

## Design Notes

- Die api wird vor iam aktualisiert, sonst bleibt `factors_reset` in der Outbox liegen.
- Ein eigener Aufruf statt eines Schalters an `CreateSetupLink`: Ein neuer Link allein darf nie Faktoren löschen.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `buf lint` und `buf breaking` gegen `contracts-v0.7.0` -- erwartet: ohne Fehler
- `npm test -- --watch=false`, `npm run build` in `web` -- erwartet: grün
- `deploy/dev/flagme test-db` und `deploy/dev/flagme e2e` -- erwartet: grün
- Linux-Lauf der CI -- erwartet: grün
