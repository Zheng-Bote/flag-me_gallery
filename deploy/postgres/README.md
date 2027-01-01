# PostgreSQL für FlagMe einrichten

Für FlagMe läuft PostgreSQL 19 als Container: [`podman/README.md`](podman/README.md). Die Schritte hier gelten für ein PostgreSQL, das schon auf dem Server läuft; Abschnitt 1 zeigt auch, wie das Zertifikat für den Container entsteht.

Alle Schritte laufen auf dem Datenbankserver. Das Admin-Passwort wird nie auf einem Entwicklungsrechner gebraucht.

## 1. TLS prüfen

```sql
SHOW ssl;
SHOW ssl_cert_file;
```

Die Services verbinden sich nur, wenn das Zertifikat gültig ist und den Hostnamen nennt, den sie ansprechen. Steht `ssl` auf `off` oder passt das Zertifikat nicht, lege eines an. Ersetze `db.example.lan` durch den Hostnamen, unter dem der Mac den Server erreicht:

```sh
umask 077
openssl req -x509 -newkey rsa:3072 -nodes -days 3650 -subj "/CN=FlagMe Dev CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" \
  -keyout flagme-ca.key -out flagme-ca.crt
openssl req -newkey rsa:3072 -nodes -subj "/CN=db.example.lan" -keyout server.key -out server.csr
printf 'subjectAltName=DNS:db.example.lan\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > server.ext
openssl x509 -req -in server.csr -CA flagme-ca.crt -CAkey flagme-ca.key -CAcreateserial \
  -days 800 -extfile server.ext -out server.crt
```

Verbindest du dich über eine IP-Adresse, steht im Zertifikat `IP:` statt `DNS:`, zum Beispiel `subjectAltName=IP:192.0.2.5`.

macOS lehnt Serverzertifikate mit mehr als 825 Tagen Laufzeit oder ohne `serverAuth` ab.

`server.crt` und `server.key` gehören dem Benutzer `postgres` (Schlüssel mit Modus `0600`). Trage beide als `ssl_cert_file` und `ssl_key_file` ein, setze `ssl = on` und lade die Konfiguration neu (`SELECT pg_reload_conf();`). Prüfe vorher, ob andere Anwendungen dieses Servers das bisherige Zertifikat prüfen. `flagme-ca.crt` kopierst du auf den Mac, `flagme-ca.key` bleibt auf dem Server.

## 2. Datenbank und Rollen anlegen

```sh
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -f setup.sql
```

`iam` und `api` haben je zwei Rollen: `<service>_owner` nur für Migrationen, `<service>_app` für den laufenden Service. Verwende für jede ein eigenes, langes Passwort.

`setup.sql` ist mehrfach ausführbar, zum Beispiel wenn ein neuer Service dazukommt. Es fragt nur nach Passwörtern, die noch fehlen; vorhandene bleiben. Ändern lässt sich eines in `psql` mit `\password <rolle>`.

Für die SQL-Tests von iam und api gibt es daneben die Datenbank `flagme_test`. Sie nutzt dieselben Rollen; ihr Inhalt wird bei jedem Testlauf gelöscht:

```sh
sudo -u postgres psql -X -v ON_ERROR_STOP=1 -v db=flagme_test -v keep_passwords=1 -f setup.sql
```

## 3. Unverschlüsselte Verbindungen ablehnen

In `pg_hba.conf` vor der ersten Zeile, die Anmeldungen aus dem Netz erlaubt:

```
hostnossl  flagme,flagme_test  all  all  reject
```

Es gilt die erste passende Zeile: Weiter unten bliebe sie ohne Wirkung und ohne Fehlermeldung. Andere Datenbanken betrifft sie nicht. Vor dem Aktivieren prüfen, `error` muss überall leer sein:

```sql
SELECT line_number, type, database, address, auth_method, error FROM pg_hba_file_rules;
SELECT pg_reload_conf();
```

Danach muss `psql "host=<server> dbname=flagme user=iam_app sslmode=disable"` mit `no encryption` abgelehnt werden.

## PostgreSQL in Docker

`psql` läuft dann über `docker exec -it <container> psql -U <admin>`. `setup.sql` und die Zertifikate kommen mit `docker cp` in den Container; im Datenordner müssen die Zertifikate dort dem Benutzer `postgres` gehören. Den Pfad im Container nennt `SHOW data_directory;`, er weicht vom Ordner auf dem Host ab.
