# CI

Jedes Repo prüft Pull Requests und `main`. Die Abläufe liegen einmal hier in `.github/workflows/`; die übrigen Repos rufen sie über den Tag `ci-v1` auf.

| Ablauf | Prüft |
| --- | --- |
| `rust.yml` | Format, Clippy, Tests |
| `security.yml` | Trivy, OSV-Scanner, `cargo audit`, `cargo deny` |
| `linux.yml` | gleiche Stände in allen `Cargo.lock`, api, iam und webauthn als systemd-Units, SQL-Tests von iam und api mit PostgreSQL 19, Schutz nach AD-54, Aufrufgraph, Zeitlimits, Logs, Audit-Log, Rollen, Kontoänderungen, CSRF-Token, Cookies und Rate Limit |
| `ci.yml` | ruft die Abläufe auf; hier zusätzlich `contracts.sh` und das Datenbank-Image mit `deploy/postgres/podman/check.sh` |

## Änderungen über mehrere Repos

`linux.yml` nimmt für die übrigen Repos den Branch gleichen Namens, sonst `main`. Deshalb in allen betroffenen Repos denselben Branchnamen verwenden. Beim Mergen kann `main` kurz rot sein, bis der letzte Teil gemergt ist; danach den Lauf neu starten.

Läuft `linux.yml` in `flagme-service-core` oder hier, bauen die Services mit dem Stand dieses Laufs statt mit dem Tag aus ihrer `Cargo.toml`. Passt die neue Version nicht mehr zu ihnen, meldet der Lauf eine Warnung und prüft mit der alten.

`ci-v1` legt nur die Workflow-Dateien fest. Skripte und Units nimmt der Linux-Lauf absichtlich im aktuellen Stand, denn sie gehören zum geprüften System.

## Einstellungen je Repo

Einmalig unter Settings → Rules → Rulesets, für den Branch `main`: „Require a pull request before merging“ und „Require status checks to pass“. Als Pflicht eintragen:

| Repo | Prüfungen |
| --- | --- |
| `flag-me_gallery` | `contracts`, `PostgreSQL image`, `rust / Format, Clippy, Tests`, `linux / systemd, Benutzer, Datenbank`, `Trivy (vuln, secret, misconfig)`, `OSV-Scanner`, `Rust cargo-audit`, `Rust cargo-deny` |
| `flagme-service-core` | `Test vectors match the contract` und die Prüfungen der Services |
| `flagme-webauthn`, `flagme-iam`, `flagme-api` | `rust / Format, Clippy, Tests`, `linux / systemd, Benutzer, Datenbank`, `security / Trivy (vuln, secret, misconfig)`, `security / OSV-Scanner`, `security / Rust cargo-audit`, `security / Rust cargo-deny` |
| `flagme-web` | `Build and tests`, `security / Trivy (vuln, secret, misconfig)`, `security / OSV-Scanner` |

## Skripte

- `linux-setup.sh` richtet den Runner ein: PostgreSQL mit TLS, Benutzer, Units aus `deploy/systemd/`. Passwörter, Schlüssel und Zertifikate entstehen bei jedem Lauf neu.
- `linux-check.sh` prüft den Schutz, den Aufrufgraphen mit echten gRPC-Aufrufen fremder Unix-User, abgelaufene Zeit, die gemeinsame `requestId` im Journal und das Audit-Log samt Rechten, die Kontenliste je Rolle und das Ändern von Konten mit in SQL angelegten Sessions: Ein Viewer darf nicht sperren, die Sperre durch den Admin beendet eine laufende Session. Dazu kommen Änderungen ohne CSRF-Token, die Merkmale aller Cookies und das Rate Limit je Adresse, je Session und beim Anmelden. Zu jedem Schutz gibt es eine Gegenprobe mit aufgehobenem Schutz; bleibt sie unbemerkt, scheitert der Lauf.
- `contracts.sh` läuft auch lokal, braucht `buf` und `protoc`.

`linux-setup.sh` und `linux-check.sh` ändern den Rechner und laufen nur auf einem GitHub-Runner.
