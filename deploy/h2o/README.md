# H2O: Galerie und Wartungsseite

Die Dateien hier gehören zum Host der Galerie auf dem H2O des Servers. Es leitet alles an die api weiter. Ist sie nicht erreichbar, kommt für jede Adresse `maintenance.html` mit Status 503. Fehlerantworten der api gehen unverändert durch, andere Hosts bleiben unberührt.

Soll H2O in einem Container laufen, ersetzt [`podman/README.md`](podman/README.md) die Schritte 1 bis 4.

## 1. H2O bauen

H2O hat keine Releases. Nötig ist `master` ab Commit `52a34761` (Korrekturen vom 2026-12-08) mit mruby. Zum Bauen braucht es CMake, `pkg-config`, einen C-Compiler, `bison`, `ruby`, zlib und OpenSSL 3; mit OpenSSL 4 scheitert der Bau.

```sh
git clone https://github.com/h2o/h2o.git
cd h2o
cmake -S . -B build -DWITH_MRUBY=ON -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/h2o-<commit>
cmake --build build -j
sudo cmake --install build
/opt/h2o-<commit>/bin/h2o --version    # nennt den Commit und "mruby: YES"
```

Der eigene Ordner lässt das laufende H2O unberührt. Nicht nur das Programm kopieren: Ohne die passenden Dateien in `share/h2o` startet H2O mit mruby nicht, und alle Dienste darauf fallen aus.

## 2. Vor dem Einspielen prüfen

Im Haupt-Repo auf dem Server, als normaler Benutzer, mit `curl` und `python3`:

```sh
deploy/h2o/check.sh /opt/h2o-<commit>/bin/h2o
```

Das Skript startet H2O mit einer Ersatz-api auf einem freien Port und rührt das laufende H2O nicht an. Jede Zeile muss mit `ok` beginnen.

## 3. Einbinden

```sh
sudo install -d -m 0755 /etc/h2o/flagme
sudo install -m 0644 deploy/h2o/flagme.yaml deploy/h2o/maintenance.rb deploy/h2o/maintenance.html /etc/h2o/flagme/
```

In der Konfiguration des Servers einen Host ergänzen. Hostname, Port und Zertifikat stehen nur dort:

```yaml
hosts:
  "galerie.example.org:443":
    listen: # wie bei den anderen Hosts
    <<: !file /etc/h2o/flagme/flagme.yaml
```

Läuft die api auf dem Server, muss der Benutzer von H2O in der Gruppe `flagme-call-api` sein, sonst darf er `/run/flagme/api.sock` nicht öffnen, und es bleibt bei der Wartungsseite. Läuft H2O in einem Container, müssen dort `/etc/h2o/flagme` und `/run/flagme` sichtbar sein.

## 4. Testen und neu laden

```sh
sudo /opt/h2o-<commit>/bin/h2o -m test -c /etc/h2o/h2o.conf
```

Erst bei `configuration OK` neu laden, wie bei diesem H2O üblich (`SIGHUP` an den Master-Prozess). Beim Wechsel des Programms stattdessen den Dienst auf den neuen Pfad umstellen und neu starten; dabei sind alle Dienste auf diesem H2O kurz weg.

Der Test bemerkt nicht, wenn `maintenance.html` fehlt oder für den Benutzer von H2O nicht lesbar ist. Die Galerie antwortet dann mit 500, und im Log steht `mruby raised`; andere Hosts laufen weiter.

## 5. Abnehmen

Ohne laufende api müssen alle Aufrufe 503 melden und die Seite zeigen:

```sh
for path in / /api/v1/me /beliebig; do
  curl -s -o /dev/null -w "%{http_code} $path\n" "https://galerie.example.org$path"
done
curl -s -X PATCH https://galerie.example.org/api/v1/me | grep '<h1>'
```

Danach die anderen Dienste dieses H2O aufrufen; sie müssen antworten wie vorher.

Läuft die api schon, hält `sudo systemctl stop api.socket api.service` sie an. Der Socket gehört dazu, sonst startet die nächste Anfrage sie wieder. `sudo systemctl start api.socket` nimmt sie zurück in Betrieb, H2O braucht keinen Neustart.

Nimmt der Socket Verbindungen an, ohne dass die api antwortet, erscheint die Wartungsseite erst nach dem Zeitlimit von H2O.

## Zurücknehmen

Den Host-Eintrag entfernen, testen, neu laden. Macht das neue Programm Probleme, den Dienst wieder auf den alten Pfad stellen und neu starten.

## Grenze für Anfragen

Der Handler hält den Inhalt jeder Anfrage im Speicher und weist deshalb mehr als 1 MiB mit 413 ab. Für Uploads braucht es später einen eigenen Weg an ihm vorbei.

## Seite ändern

Die Seite lädt nichts nach. Nach jeder Änderung am Stil nennt `check.sh` den neuen Hash für `maintenance.rb`; stimmt er nicht, zeigt der Browser die Seite ohne Stil. H2O liest beide Dateien nur beim Start, danach also neu laden.
