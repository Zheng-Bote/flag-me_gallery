---
title: 'CI baut jedes Repo und prüft den Linux-Schutz'
type: feature
ticket: '3'
created: '2026-12-28'
status: built
baseline_revision: 'cb01b04869d116a44acda80613b04b4be8c801ed'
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

**Problem:** Alle Prüfungen laufen nur auf dem Mac. iam wurde nie für Linux gebaut, Socket Activation und getrennte Unix-User sind unbelegt, und ein vergessener Test fiele niemandem auf.

**Approach:** GitHub Actions bauen und prüfen jedes Repo bei Pull Request und Push auf `main`. Die gemeinsamen Abläufe liegen einmal im Haupt-Repo, die anderen Repos rufen sie auf. Ein Linux-Lauf startet api, iam und webauthn als systemd-Units mit PostgreSQL 18 und belegt den Schutz.

## Boundaries & Constraints

**Always:** Actions per Commit-SHA, Rechte `contents: read`, keine Secrets, keine selbst betriebenen Runner. Passwörter, Schlüssel und Zertifikate entstehen im Lauf zufällig. `sslmode=verify-full` gilt auch in CI. Units und Benutzer liegen in `deploy/systemd/`, damit Story 13 sie übernimmt. Linux-Tests nutzen Release-Binaries ohne Sonderwege im Code.

**Never:** Container-Images, Quadlets, Release-Manifest, H2O, TLS am Browser, `SO_PEERCRED`, JSON-Logs. Kein Lauf gegen den Server des Nutzers. Keine Gate-Ausnahmen. Kein direkter Push auf `main`.

**Decisions (Nutzer, 2026-12-28):**
- OpenCode darf die Feature-Branches dieser Story ohne einzelne Rückfrage pushen. `main`, Merges, Tags und Pull Requests brauchen weiter eine Freigabe.
- Rote Prüfungen sperren den Merge; der Nutzer stellt das je Repo ein.
- `flatc --conform` kommt mit dem ersten FlatBuffers-Schema. Bis dahin scheitert CI, sobald `contracts/fbs` existiert.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Rust-Repo | PR oder `main` | fmt, clippy, Tests, audit, deny grün | rot bei jedem Fehler |
| Web | PR oder `main` | Build und Tests grün | rot |
| Brechende Proto-Änderung | Feld entfernt | – | `buf breaking` scheitert |
| Verschiedene Stände | ein `Cargo.lock` mit anderem `service-core` oder `flagme-contracts` | – | rot, nennt Repo und Stand |
| Vertragskopie im Web weicht ab | `contracts/api.yaml` geändert | – | rot |
| iam gestoppt | Anfrage an `/health` | systemd startet iam, danach alles gesund | – |
| Fremder Unix-User | `flagme-api` liest Konfiguration oder Schlüssel von iam | – | Zugriff verweigert |
| FlatBuffers ohne Prüfung | Ordner `contracts/fbs` taucht auf | – | rot mit Hinweis auf `flatc --conform` |
| macOS-Ersatz | api mit `dev_http_port`; Service ohne übergebenen Socket; offene TCP-Ports | – | Start verweigert, kein TCP-Port |
| SQL-Tests | PostgreSQL 18 im Runner, `flagme_test` | alle grün | rot |

</frozen-after-approval>

## Code Map

- `.github/workflows/security.yml` -- vom Nutzer; Trivy, OSV, audit, deny. Wird aufrufbar (`workflow_call`) und prüft auch `contracts/rust`; Go-Job entfällt, bis es Go gibt
- `.github/workflows/release-sbom.yml`, `.github/ISSUE_TEMPLATE/` -- vom Nutzer, unverändert übernehmen
- `contracts/proto/buf.yaml`, `contracts/rust/` -- letzter Tag `contracts-v*` als Vergleich; Codegen darf keinen Diff erzeugen
- `libs/service-core/src/listen.rs` -- `systemd::take`, verlangt genau den Pfad aus den Einstellungen
- `libs/service-core/src/bin/` -- `flagme-config seal` liest nur vom Terminal; CI bedient es über ein Pseudo-Terminal, das Programm bleibt so
- `services/iam/tests/database.rs` -- braucht `FLAGME_DEV_DIR` mit `config/iam-test.json`
- `deploy/postgres/setup.sql` -- `keep_passwords`; Passwörter setzt CI danach
- Nicht anfassen: Code der Services, außer Linux deckt einen Fehler auf

## Tasks & Acceptance

**Execution:**
- [x] `.github/workflows/{security,rust,contracts}.yml` -- aufrufbare Abläufe; zum Erproben per Commit-SHA des Branches eingebunden, am Ende Tag `ci-v1` nach Freigabe
- [x] `deploy/systemd/` -- `sysusers.d`, je Service `.socket` und `.service`, Aufrufergruppen nach AD-9
- [x] `deploy/ci/` -- Skripte: PostgreSQL mit TLS, Einrichtung, Schutztests, Vergleich der `Cargo.lock`
- [x] `.github/workflows/linux.yml` -- aufrufbar; nimmt das auslösende Repo im PR-Stand, die übrigen von `main`
- [x] `flagme-{service-core,webauthn,iam,api,web}/.github/workflows/ci.yml` -- rufen die Abläufe auf
- [x] `deploy/ci/README.md` -- Aufbau und Einstellungen je Repo

**Acceptance Criteria:**
- Given alle sechs Pull Requests, when CI läuft, then sind alle Prüfungen grün, auch nach dem Merge auf `main`.
- Given ein absichtlich eingebauter Fehler je Schutz, when die Prüfung läuft, then schlägt sie an; der Nachweis steht in den Implementation Notes.

## Implementation Notes

- Erster Lauf auf GitHub (2026-12-28): Linux-Lauf in allen fünf Repos grün, 14 von 14 SQL-Tests, alle Schutzprüfungen aus der Matrix. Am Code der Services war nichts zu ändern.
- Gegenproben laufen bei jedem CI-Lauf mit: iam ohne Socket, Schlüssel für alle lesbar, Socket für alle offen, offener TCP-Port, entferntes Proto-Feld. Lokal geprüft: abweichender Stand in einem `Cargo.lock`.
- Einmalige Gegenproben in Kopien, alle rot wie erwartet: `contracts/fbs` vorhanden, veralteter erzeugter Rust-Code, geänderte `api.yaml` und veraltete Typen im Web, geänderte Testvektoren in service-core, zweiter abweichender Eintrag in einem `Cargo.lock`.
- `cargo deny` scheiterte am falsch gesetzten `--config`; es ist eine globale Option.
- OSV-Scanner meldet in webauthn RUSTSEC-2026-0543 (`chrono` ohne Betreuung, keine Schwachstelle). `chrono` steht nur als abgeschaltete Option von `serde_with` in `Cargo.lock` und wird nicht gebaut. Der Nutzer hat am 2026-12-28 eine Ausnahme bis 2027-06-30 freigegeben (`services/webauthn/osv-scanner.toml`); lokal geprüft: gültig grün, abgelaufen rot.
- Letzter Lauf im Haupt-Repo (`da77ccd`) ganz grün, mit allen Gegenproben. Davor zwei Fehler in den Prüfungen behoben: SQL-Tests ohne den ausgetauschten Crate, und eine Prüfung direkt nach dem Neustart; die Units nutzen seitdem `Type=exec`.
- Alle Repos rufen die Abläufe über den Tag `ci-v1` auf. Dieser Stand läuft erst mit den Pull Requests, ebenso `linux.yml` in service-core mit den Services im Stand des PR.

## Plan Change Log

- 2026-12-28: `linux.yml` nimmt für die übrigen Repos zuerst den Branch gleichen Namens, sonst `main`. Sonst ließen sich zusammengehörige Änderungen nie vor dem ersten Merge prüfen. Der Lauf nennt je Repo den verwendeten Stand.
- 2026-12-28: Die Prüfung der Verträge ist ein Job in `ci.yml` statt einer aufrufbaren `contracts.yml`; nur dieses Repo braucht sie.
- 2026-12-28: Zum Erproben sind die Abläufe über den Branch statt über einen Commit-SHA eingebunden; am Ende `ci-v1`.

## Review Triage Log

| Fund | Urteil | Weg | Beleg |
|---|---|---|---|
| TCP-Prüfung sieht api und webauthn nicht | high | patch | `PrivateNetwork=yes` gibt ihnen ein eigenes Netz; `ss` läuft jetzt dort, die Gegenprobe auch |
| PR in service-core oder contracts testet die Services mit dem alten Stand | high | patch | `Cargo.lock` der Services zeigt auf Tags; der Lauf baut jetzt per `patch` mit dem Stand des PR |
| `same-versions.sh` sieht nur den ersten Eintrag | medium | patch | awk brach nach dem ersten Treffer ab; Gegenprobe mit zweitem Eintrag ist rot |
| service-core wird nicht verglichen | medium | patch | eigener Eintrag für `flagme-contracts`; jetzt dabei |
| Abläufe über einen Branch eingebunden | medium | patch | Umstellung auf `ci-v1` steht vor dem Merge an |
| `ci-v1` legt die Skripte nicht fest | low | reject | Absicht: Skripte und Units gehören zum geprüften System; steht in der README |
| Übrige Repos nicht immer von `main` | low | reject | Absicht, siehe Plan Change Log |
| webauthn rot wegen `chrono` | medium | patch | Ausnahme vom Nutzer freigegeben |
| Gegenproben fehlen | medium | patch | ergänzt für Sonderrechte und Datenbank, übrige einmalig belegt |
| Einstellungen je Repo fehlen | medium | patch | README ergänzt |
| `contracts.yml` fehlt | low | reject | siehe Plan Change Log |

## Design Notes

- GitHub-Runner mit `ubuntu-26.04` sind eigene VMs mit systemd und `sudo`; für öffentliche Repos kostenlos. Ein Zugriff zwischen den Repos braucht keine Tokens, weil alle öffentlich sind.
- PostgreSQL 18 kommt als Paket in den Runner, nicht als Container, damit TLS und `pg_hba.conf` wie auf dem Server stehen.
- Der Ablauf in Chrome bleibt lokal: Unter Linux öffnet die api keinen TCP-Port, und H2O kommt erst mit Story 13. CI prüft `/health` und den Start einer Anmeldung über den Unix-Socket.

## Verification

**Commands:**
- `shellcheck deploy/ci/*.sh` -- erwartet: ohne Befund
- `buf breaking` mit entferntem Feld in einer Kopie -- erwartet: Fehler
- `gh run list` je Repo -- erwartet: letzter Lauf auf Branch und `main` grün
