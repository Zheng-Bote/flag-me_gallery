# PostgreSQL mit Podman betreiben

Ergebnis: PostgreSQL 19 mit PostGIS und PGroonga läuft als Container `postgresql`, gestartet von systemd über `flagme-postgres.service`, erreichbar auf Port 5433. Ein vorhandenes PostgreSQL und seine anderen Datenbanken laufen unverändert weiter.

Alle Befehle laufen im Haupt-Repo auf dem Server, der systemd braucht, außer wo „auf dem Mac“ steht.

Aus dem Netz melden sich nur die vier Rollen von FlagMe an, nur mit TLS und nur an `flagme` und `flagme_test`. Der Superuser `postgres` kommt nur über `podman exec` hinein.

## 1. Podman installieren

```sh
sudo apt install podman    # Debian, Ubuntu
sudo dnf install podman    # Fedora, RHEL
podman --version
```

Nötig ist Podman ab 4.9.

## 2. Image bauen

```sh
sudo podman build -t localhost/flagme-postgres:19.0 -f deploy/postgres/podman/Containerfile deploy/postgres
```

## 3. Zertifikat und Geheimnisse anlegen

`server.crt`, `server.key` und `flagme-ca.crt` entstehen wie in [`../README.md`](../README.md), Abschnitt 1. Hast du sie dort schon für denselben Hostnamen angelegt, verwende sie weiter. Im Ordner mit diesen Dateien:

```sh
sudo podman secret create postgres-tls-cert server.crt
sudo podman secret create postgres-tls-key server.key
openssl rand -hex 32 | sudo podman secret create postgres-superuser -
```

Das Passwort des Superusers verlangt nur der erste Start. Du brauchst es nie.

## 4. Starten

```sh
sudo install -d /etc/containers/systemd
sudo install -m 0644 deploy/postgres/podman/flagme-postgres.container deploy/postgres/podman/postgres-data.volume /etc/containers/systemd/
```

Der Port ist sonst auf allen Adressen des Servers offen, und Podman öffnet ihn an einer Firewall wie `ufw` vorbei. Deshalb vor dem Start in `/etc/containers/systemd/flagme-postgres.container` die Adresse im lokalen Netz eintragen, zum Beispiel `PublishPort=192.0.2.5:5433:5432`. Hängt der Server nur im lokalen Netz, kann die Zeile bleiben.

```sh
sudo systemctl daemon-reload
sudo systemctl start flagme-postgres
sudo podman exec postgresql pg_isready -h 127.0.0.1
```

Die letzte Zeile muss `accepting connections` melden; beim ersten Start dauert das einige Sekunden. `systemctl enable` ist nicht nötig.

## 5. Datenbank und Rollen anlegen

```sh
sudo podman exec -it postgresql psql -X -f /usr/local/share/flagme/setup.sql
sudo podman exec -it postgresql psql -X -v db=flagme_test -v keep_passwords=1 -f /usr/local/share/flagme/setup.sql
```

Der erste Befehl fragt nach vier Passwörtern. Gibst du die bisherigen ein, musst du sie auf dem Mac nicht neu hinterlegen.

## 6. Daten umziehen

Nur, wenn es schon eine Datenbank `flagme` gibt.

1. Auf dem Mac die Services beenden. Bis Schritt 7 darf niemand in die alte Datenbank schreiben.
2. Sichern, mit einem der beiden `pg_dump`. Die Datei enthält Kontodaten und gehört nicht ins Repo:

   ```sh
   umask 077
   mkdir -p ~/flagme-backup
   sudo -u postgres pg_dump -Fc flagme > ~/flagme-backup/umzug.dump                 # PostgreSQL direkt auf dem Server
   docker exec <container> pg_dump -U <admin> -Fc flagme > ~/flagme-backup/umzug.dump    # PostgreSQL in Docker
   ```

3. Einspielen. Der Befehl ersetzt den Inhalt von `flagme` im Container ganz oder gar nicht:

   ```sh
   sudo podman exec -i postgresql pg_restore -d flagme --clean --if-exists --single-transaction --exit-on-error < ~/flagme-backup/umzug.dump
   ```

4. Zeilen vergleichen. `diff` darf nichts ausgeben:

   ```sh
   sudo -u postgres psql -X -A -t -d flagme -f - < deploy/postgres/podman/rowcounts.sql > ~/flagme-backup/vorher.txt
   sudo podman exec postgresql psql -X -A -t -d flagme -f /usr/local/share/flagme/rowcounts.sql > ~/flagme-backup/nachher.txt
   diff ~/flagme-backup/vorher.txt ~/flagme-backup/nachher.txt
   ```

   Bei PostgreSQL in Docker beginnt die erste Zeile mit `docker exec -i <container> psql -U <admin>`.

`flagme_test` zieht nicht um, ihr Inhalt entsteht bei jedem Testlauf neu.

## 7. Den Mac umstellen

`flagme-ca.crt` auf den Mac kopieren, falls sie neu ist. Dann auf dem Mac:

```sh
deploy/dev/flagme setup      # Hostname des Servers, Port 5433, Pfad zu flagme-ca.crt
deploy/dev/flagme migrate
deploy/dev/flagme start
```

`setup` schreibt alle Einstellungen neu, die Schlüssel in `.dev/` bleiben. Ohne `iam-totp.key` wären die umgezogenen TOTP-Geheimnisse wertlos.

**Zurück zur alten Datenbank:** Die Services beenden, `deploy/dev/flagme setup` mit dem alten Host, dem alten Port und der alten CA aufrufen und `deploy/dev/flagme start`. Hast du in Schritt 5 neue Passwörter vergeben, dabei die alten wieder eingeben. Das geht, solange die alte Datenbank unverändert besteht; was seit dem Umstellen dazukam, fehlt dort.

## 8. Abnehmen

1. Mit dem bisherigen Passkey anmelden. Konten, Rollen und Gruppen in der Verwaltung durchsehen.
2. Auf dem Mac `deploy/dev/flagme test-db` ausführen.
3. Den Server neu starten und Schritt 1 wiederholen.
4. `~/flagme-backup/umzug.dump` löschen. Die alte Datenbank erst entfernen, wenn du den Rückweg nicht mehr brauchst.

## Betrieb

Ein automatisches Backup gibt es noch nicht. Bis dahin von Hand sichern:

```sh
umask 077
mkdir -p ~/flagme-backup
sudo podman exec postgresql pg_dump -Fc flagme > ~/flagme-backup/flagme-$(date +%F-%H%M%S).dump
```

| Aufgabe | Befehl |
|---|---|
| Meldungen ansehen | `journalctl -u flagme-postgres -f` |
| SQL als Superuser | `sudo podman exec -it postgresql psql -X flagme` |
| Zustand | `sudo podman healthcheck run postgresql && echo gesund` |
| Ablageort der Daten | `sudo podman volume inspect postgres-data -f '{{.Mountpoint}}'` |

`podman volume rm` und `podman volume prune --all` können die Datenbank löschen.

**Zertifikat erneuern:** Secrets liest der Container nur beim Start. Das alte entfernen, neu anlegen, neu starten:

```sh
sudo podman secret rm postgres-tls-cert postgres-tls-key
sudo podman secret create postgres-tls-cert server.crt
sudo podman secret create postgres-tls-key server.key
sudo systemctl restart flagme-postgres
```

**Aktualisieren innerhalb von 19:** In der Zeile `FROM` von `Containerfile` Tag und Digest auf die neue Version setzen, vorher sichern, dann:

```sh
sudo podman build --no-cache -t localhost/flagme-postgres:<version> -f deploy/postgres/podman/Containerfile deploy/postgres
```

Danach `Image=` in `/etc/containers/systemd/flagme-postgres.container` ändern, `sudo systemctl daemon-reload` und `sudo systemctl restart flagme-postgres`. Die Daten bleiben im Volume. Für den Rückweg das alte Tag wieder eintragen.

Eine neue Hauptversion braucht einen eigenen Umzug. Ein Image mit anderer Hauptversion startet mit diesem Volume nicht und verändert die Daten nicht.

## Wenn etwas nicht geht

| Anzeichen | Ursache |
|---|---|
| `Unit flagme-postgres.service not found` | Fehler in der Unit; `sudo /usr/lib/systemd/system-generators/podman-system-generator --dryrun` nennt ihn |
| `no such secret` | Ein Secret aus Schritt 3 fehlt |
| `address already in use` | Port 5433 ist belegt; in der Unit die Zahl vor `:5432` ändern |
| `no encryption` | Der Client verbindet sich ohne TLS |
| `no pg_hba.conf entry` | Falsche Datenbank oder falsche Rolle |
| `there appears to be PostgreSQL data in` | Das Volume enthält eine andere Hauptversion |
