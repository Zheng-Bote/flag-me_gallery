# FlagMe auf macOS entwickeln

Voraussetzungen: Rust über `rustup`, Node.js, eine nach [`deploy/postgres`](../postgres/README.md) eingerichtete Datenbank und die Repos `libs/service-core`, `services/api`, `services/iam` und `web` in diesem Ordner.

```sh
(cd web && npm ci --ignore-scripts)
deploy/dev/flagme setup      # einmalig, fragt die Passwörter verdeckt ab
deploy/dev/flagme migrate    # nach jeder neuen Migration
deploy/dev/flagme start
```

Danach zeigt <http://localhost:4200/> den Zustand aller Teile. Schlüssel, verschlüsselte Passwörter und Sockets liegen in `.dev/`, das Git ignoriert.

Ausfall von iam prüfen: den beim Start genannten Prozess mit `kill <nummer>` beenden, dann in einem zweiten Terminal `deploy/dev/flagme iam`.
