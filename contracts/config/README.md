# Format der verschlüsselten Konfiguration (AD-26)

Je Service und Rolle gibt es eine Datei mit Geheimnissen und eine Schlüsseldatei. Beide sind nur für den Benutzer lesbar, der sie braucht.

## Geheimnisdatei, Version 1

```json
{
  "format": 1,
  "service": "iam",
  "key_id": "k1",
  "entries": {
    "db_password": { "nonce": "<Base64, 24 Byte>", "ciphertext": "<Base64, Chiffretext mit 16 Byte Tag>" }
  }
}
```

- Verfahren: XChaCha20-Poly1305 (IETF), für jeden Eintrag eine neue zufällige Nonce.
- AAD: `<service>/<eintrag>` in UTF-8, zum Beispiel `iam/db_password`.
- Klartext: UTF-8.
- Base64: Standardalphabet mit Auffüllung (RFC 4648 §4).
- Namen von `service` und Einträgen: `[a-z0-9_-]`, 1 bis 64 Zeichen. `/` ist ausgeschlossen, damit die AAD eindeutig bleibt.
- Unbekannte Felder und unbekannte Formatversionen werden abgelehnt.

## Schlüsseldatei

Eine Zeile `<key_id>:<Base64 von 32 zufälligen Byte>`, Dateimodus `0600` oder `0400`.

## Lesen

Der Leser bricht ohne Angabe des Inhalts ab, wenn `service` nicht zum eigenen Namen passt, `key_id` von der Schlüsseldatei abweicht, ein Eintrag fehlt oder die Prüfung des Tags scheitert. Leser unterstützen die aktuelle und die vorige Formatversion.

`vectors/v1.json` enthält Testvektoren. Der Schlüssel darin ist öffentlich und nur für Tests bestimmt.
