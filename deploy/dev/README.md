# FlagMe auf macOS entwickeln

Voraussetzungen: Rust über `rustup`, Node.js, eine nach [`deploy/postgres`](../postgres/README.md) eingerichtete Datenbank und die Repos `libs/service-core`, `services/api`, `services/iam`, `services/webauthn` und `web` in diesem Ordner.

```sh
(cd web && npm ci --ignore-scripts)
deploy/dev/flagme setup      # einmalig, nach jeder neuen Datenbankrolle und jedem neuen Schlüssel
deploy/dev/flagme migrate    # nach jeder neuen Migration
deploy/dev/flagme start
deploy/dev/flagme bootstrap <name>   # einmalig, im zweiten Terminal
```

`bootstrap` legt den ersten Admin an und gibt einen Link aus, der 24 Stunden gilt. In Chrome öffnen und den Passkey bestätigen; danach geht es über <http://localhost:4200/> ohne Link. Ein erneuter Aufruf ersetzt den Link, solange noch kein Passkey eingerichtet ist. <http://localhost:4200/status> zeigt den Zustand aller Teile. Schlüssel, verschlüsselte Passwörter und Sockets liegen in `.dev/`, das Git ignoriert.

`setup` fragt Passwörter verdeckt ab. Ein erneuter Aufruf schreibt alle Einstellungen neu, schon gespeicherte Passwörter und das CA-Zertifikat dürfen bleiben, vorhandene Schlüssel bleiben immer. `iam-totp.key` verschlüsselt die TOTP-Geheimnisse in der Datenbank: Geht er verloren, kann sich niemand mehr mit einem Code anmelden, der Passkey gilt weiter.

SQL-Tests von iam und api: `deploy/dev/flagme test-db`, braucht die Datenbank `flagme_test` (siehe `deploy/postgres`). Der ganze Ablauf in Chrome mit zwei virtuellen Passkeys, vom ersten Admin über TOTP bis zur Sperre eines von ihm angelegten Mitglieds, danach der Vergleich mit dem Audit-Log: `deploy/dev/flagme e2e`. Beide löschen den Inhalt von `flagme_test` und rühren `flagme` nicht an.

Alle Services schreiben je Zeile ein JSON-Objekt. Eine Anfrage lässt sich über alle drei verfolgen: `requestId` ist die `X-Request-ID` der Antwort. Mehr zeigt `RUST_LOG`, zum Beispiel `RUST_LOG=off,flagme=debug,service_core=debug` auch jede Health-Abfrage.

Unter macOS nennt ein Service beim Aufruf nur seinen Namen; ob der Aufrufer wirklich der richtige Unix-User ist, prüft erst der Linux-Lauf in CI. `access.yaml` gilt aber auch hier.

Ausfall von iam prüfen: den beim Start genannten Prozess mit `kill <nummer>` beenden, dann in einem zweiten Terminal `deploy/dev/flagme iam`.
