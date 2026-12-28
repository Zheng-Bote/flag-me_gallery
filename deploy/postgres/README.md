# PostgreSQL für FlagMe einrichten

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

Verwende für beide Rollen verschiedene, lange Passwörter.

## 3. Unverschlüsselte Verbindungen ablehnen

In `pg_hba.conf` vor allen allgemeineren Zeilen, mit der Adresse des Mac:

```
hostssl   flagme  iam_owner,iam_app  192.0.2.10/32  scram-sha-256
host      flagme  all                all            reject
```

Danach `SELECT pg_reload_conf();` und `SELECT * FROM pg_hba_file_rules WHERE error IS NOT NULL;` (muss leer sein). Die zweite Zeile sperrt nur die Datenbank `flagme`, andere Datenbanken des Servers sind nicht betroffen.
