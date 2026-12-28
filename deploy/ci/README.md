# CI

Jedes Repo prüft Pull Requests und `main`. Die Abläufe liegen einmal hier in `.github/workflows/`; die übrigen Repos rufen sie über den Tag `ci-v1` auf.

| Ablauf | Prüft |
| --- | --- |
| `rust.yml` | Format, Clippy, Tests |
| `security.yml` | Trivy, OSV-Scanner, `cargo audit`, `cargo deny` |
| `linux.yml` | gleiche Stände in allen `Cargo.lock`, api, iam und webauthn als systemd-Units, SQL-Tests von iam mit PostgreSQL 18, Schutz nach AD-54 |
| `ci.yml` | ruft die Abläufe auf; hier zusätzlich `contracts.sh` |

## Änderungen über mehrere Repos

`linux.yml` nimmt für die übrigen Repos den Branch gleichen Namens, sonst `main`. Deshalb in allen betroffenen Repos denselben Branchnamen verwenden. Beim Mergen kann `main` kurz rot sein, bis der letzte Teil gemergt ist; danach den Lauf neu starten.

## Skripte

- `linux-setup.sh` richtet den Runner ein: PostgreSQL mit TLS, Benutzer, Units aus `deploy/systemd/`. Passwörter, Schlüssel und Zertifikate entstehen bei jedem Lauf neu.
- `linux-check.sh` prüft den Schutz. Zu den wichtigsten Prüfungen gibt es eine Gegenprobe mit aufgehobenem Schutz; bleibt sie unbemerkt, scheitert der Lauf.
- `contracts.sh` läuft auch lokal, braucht `buf` und `protoc`.

`linux-setup.sh` und `linux-check.sh` ändern den Rechner und laufen nur auf einem GitHub-Runner.
