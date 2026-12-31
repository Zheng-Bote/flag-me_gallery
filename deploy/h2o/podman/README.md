# H2O mit Podman betreiben

Ergebnis: H2O läuft als Container `h2o`, gestartet von systemd über `h2o-edge.service`. Die Konfiguration bleibt in `/etc/h2o` auf dem Host. Diese Anleitung ersetzt die Schritte 1 bis 4 in [`../README.md`](../README.md).

Alle Befehle laufen im Haupt-Repo auf dem Server, der systemd braucht. Bis Schritt 6 bleibt ein vorhandenes H2O in Betrieb.

| Im Container | Kommt von | Zweck |
|---|---|---|
| `/etc/h2o` | Host, nur lesend | Konfiguration und Wartungsseite |
| `/run/flagme` | Host, nur lesend | Socket der api |
| `/etc/passwd`, `/etc/group` | Host, nur lesend | Benutzer von H2O und seine Gruppen |
| `/var/log/h2o` | Volume `h2o-log` | Logdateien, falls die Konfiguration welche schreibt |
| Zertifikate, statische Dateien | Host, nur lesend | selbst eintragen, Schritt 4 |

## 1. Podman installieren

```sh
sudo apt install podman    # Debian, Ubuntu
sudo dnf install podman    # Fedora, RHEL
podman --version
```

Nötig ist Podman ab 4.9. Der Container läuft als Dienst von root, denn er braucht die Ports 80 und 443. H2O selbst wechselt nach dem Start zu seinem eigenen Benutzer.

## 2. Image prüfen und bauen

```sh
sudo podman build --target check -f deploy/h2o/podman/Containerfile deploy/h2o
sudo podman build -t localhost/flagme-h2o:52a34761 -f deploy/h2o/podman/Containerfile deploy/h2o
```

Der erste Befehl baut H2O und führt `check.sh` damit aus. Jede Zeile der Prüfung muss mit `ok` beginnen; bei einem Fehler bricht der Bau ab. Der zweite Befehl nutzt das schon gebaute H2O.

## 3. Benutzer und Ordner anlegen

Nennt die vorhandene `h2o.conf` unter `user:` schon einen Benutzer, diesen behalten und unten statt `h2o` einsetzen. Sonst:

```sh
sudo useradd --system --user-group --no-create-home --shell /usr/sbin/nologin h2o
```

und `user: h2o` in die `h2o.conf` eintragen.

```sh
sudo install -d -m 0755 /etc/h2o/flagme
sudo install -m 0644 deploy/h2o/flagme.yaml deploy/h2o/maintenance.rb deploy/h2o/maintenance.html /etc/h2o/flagme/

# /run ist nach jedem Neustart leer; ohne den Ordner startet der Container nicht.
echo 'd /run/flagme 0755 root root -' | sudo tee /etc/tmpfiles.d/flagme-h2o.conf
sudo systemd-tmpfiles --create /etc/tmpfiles.d/flagme-h2o.conf
```

Ist die api auf dem Server eingerichtet, darf H2O ihren Socket erst mit dieser Gruppe öffnen:

```sh
sudo usermod -aG flagme-call-api h2o
```

Solange die api fehlt, gibt es die Gruppe nicht, und die Galerie zeigt die Wartungsseite. Den Befehl dann später nachholen und danach `sudo systemctl restart h2o-edge` ausführen; ein Neuladen genügt nach Änderungen an Benutzern und Gruppen nicht.

## 4. Konfiguration ergänzen

- **H2O läuft schon:** `/etc/h2o/h2o.conf` weiterverwenden und den Host der Galerie ergänzen, siehe [`../README.md`](../README.md), Abschnitt 3.
- **Neuer Server:** `h2o.conf.example` nach `/etc/h2o/h2o.conf` kopieren, Hostname und Zertifikat anpassen.

Der Container sieht nur die Pfade aus der Tabelle oben. Alle anderen Pfade der Konfiguration auflisten:

```sh
sudo grep -rnE '(file|dir|log|sock)[^#]*/' /etc/h2o
```

Für Zertifikate, statische Dateien und weitere Sockets je eine Zeile `Volume=<pfad>:<pfad>:ro` in `deploy/h2o/podman/h2o-edge.container` eintragen. Zwei Beispiele stehen dort auskommentiert. Der Pfad muss auf dem Host existieren. Private Schlüssel müssen root gehören, denn root darf im Container keine fremden Dateien öffnen.

## 5. Unit einspielen und testen

```sh
sudo install -d /etc/containers/systemd
sudo install -m 0644 deploy/h2o/podman/h2o-edge.container deploy/h2o/podman/h2o-log.volume /etc/containers/systemd/
sudo /usr/lib/systemd/system-generators/podman-system-generator --dryrun
```

Die Ausgabe muss `h2o-edge.service` enthalten und keinen Fehler melden. Danach die Konfiguration mit dem neuen H2O testen und die eigenen `Volume`-Zeilen als `-v` ergänzen:

```sh
sudo podman run --rm --network host --read-only --security-opt label=disable \
  --cap-drop all --cap-add NET_BIND_SERVICE,SETUID,SETGID,CHOWN,KILL \
  -v /etc/h2o:/etc/h2o:ro -v /run/flagme:/run/flagme:ro \
  -v /etc/passwd:/etc/passwd:ro -v /etc/group:/etc/group:ro \
  -v h2o-log:/var/log/h2o \
  -v /etc/letsencrypt:/etc/letsencrypt:ro \
  localhost/flagme-h2o:52a34761 -m test -c /etc/h2o/h2o.conf
```

Erst bei `configuration OK` weitermachen. `[OCSP Stapling] does not work` ist kein Fehler, wenn das Zertifikat keine OCSP-Adresse nennt.

## 6. Umstellen

Ab hier sind alle Dienste auf diesem H2O kurz weg. Den Namen des alten Dienstes nennt `systemctl list-units '*h2o*'`; ohne altes H2O entfällt die zweite Zeile.

```sh
sudo systemctl daemon-reload
sudo systemctl disable --now <alter-dienst>
sudo systemctl start h2o-edge
systemctl status h2o-edge
journalctl -u h2o-edge -n 30
```

Im Log muss `is ready to serve requests` stehen. `systemctl enable` ist nicht nötig: Der Dienst startet durch die Unit bei jedem Systemstart.

**Zurück zum alten H2O:**

```sh
sudo systemctl stop h2o-edge
sudo mv /etc/containers/systemd/h2o-edge.container /root/
sudo systemctl daemon-reload
sudo systemctl enable --now <alter-dienst>
```

## 7. Abnehmen

1. Galerie und andere Dienste prüfen wie in [`../README.md`](../README.md), Abschnitt 5.
2. Den Server einmal neu starten und die Prüfung wiederholen.

## Betrieb

| Aufgabe | Befehl |
|---|---|
| Konfiguration testen und ohne Unterbrechung neu laden | `sudo systemctl reload h2o-edge` |
| Meldungen ansehen | `journalctl -u h2o-edge -f` |
| Ablageort der Logdateien | `sudo podman volume inspect h2o-log -f '{{.Mountpoint}}'` |
| Neu starten, etwa nach Änderungen an Gruppen | `sudo systemctl restart h2o-edge` |

**Zertifikate:** Nach jeder Erneuerung muss H2O neu laden. Bei certbot erledigt das `--deploy-hook "systemctl reload h2o-edge"`.

**Logdateien:** Podman rotiert die Dateien im Volume nicht. Die Galerie soll keine Client-Adressen protokollieren, für ihren Host also kein `access-log` setzen.

**Aktualisieren:** H2O hat keine Releases, und auch Debian im Image bekommt Korrekturen nur durch einen neuen Bau. Ein neues Tag wählen und das alte Image für den Rückweg behalten:

```sh
sudo podman build --pull=always --no-cache --build-arg H2O_COMMIT=<voller-commit> --target check -f deploy/h2o/podman/Containerfile deploy/h2o
sudo podman build --build-arg H2O_COMMIT=<voller-commit> -t localhost/flagme-h2o:<neues-tag> -f deploy/h2o/podman/Containerfile deploy/h2o
```

Danach `Image=` in `/etc/containers/systemd/h2o-edge.container` ändern, `sudo systemctl daemon-reload` und `sudo systemctl restart h2o-edge`. Für den Rückweg das alte Tag wieder eintragen.

## Wenn etwas nicht geht

| Anzeichen | Ursache |
|---|---|
| `Unit h2o-edge.service not found` | Fehler in der Unit; der Befehl mit `--dryrun` aus Schritt 5 nennt ihn |
| `statfs …: no such file or directory` | Der Pfad einer `Volume`-Zeile fehlt auf dem Host |
| `Address already in use` | Das alte H2O oder ein anderer Dienst belegt den Port |
| Wartungsseite, obwohl die api läuft | Benutzer von H2O nicht in `flagme-call-api`, oder seitdem kein `restart` |
| Galerie antwortet mit 500 | `maintenance.html` fehlt oder ist nicht lesbar |
