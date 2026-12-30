# Berechtigungen und Rollen (AD-10)

`permissions.yaml` ist die geschlossene Liste aller Berechtigungen, `roles.yaml` ordnet sie den drei Standardrollen zu. Besitzer ist iam. In Rust stehen beide als `Permission` und `Role` in der Crate `flagme-contracts`; ein Test vergleicht sie mit diesen Dateien, Änderungen gehören also immer an beide Stellen.

| Berechtigung | Erlaubt | Viewer | Editor | Admin |
| --- | --- | --- | --- | --- |
| `image.upload` | Bilder hochladen | – | ja | ja |
| `image.edit` | Bilddaten bearbeiten | – | ja | ja |
| `image.delete` | Bilder in den Papierkorb legen | – | ja | ja |
| `image.purge` | Bilder endgültig löschen | – | – | ja |
| `image.manage` | Sichtbarkeit fremder Inhalte ändern, nie bei privaten | – | – | ja |
| `album.edit` | Alben anlegen und bearbeiten | – | ja | ja |
| `album.publish` | Alben veröffentlichen | – | – | ja |
| `user.read` | Konten und Gruppen ansehen | – | – | ja |
| `user.manage` | Konten, Rollen und Gruppen verwalten | – | – | ja |
| `system.admin` | Betrieb und Einstellungen verwalten | – | – | ja |

## Regeln

- Ein Konto hat genau eine Rolle. iam löst sie bei jeder Anfrage in Berechtigungen auf und liefert nur diese im `Principal`.
- Der Service, dem die Daten gehören, verlangt eine Berechtigung, nie eine Rolle. Die api prüft keine.
- Für Änderungen an Konten prüft iam Rolle und Status des handelnden Kontos in derselben Transaktion erneut.
- Kein Admin ändert eigene Rolle oder eigenen Status, und der erste Admin behält die Rolle Admin. So bleibt immer ein aktiver Admin.
- Eine unbekannte Rolle oder Berechtigung erlaubt nichts.
- Rollen ändern nie, welche Bilder ein Konto sieht. Besitzregeln (R29) prüft der Datenbesitzer zusätzlich.
- Eine fehlende Berechtigung ist `PERMISSION_DENIED` mit dem Grund `ERROR_REASON_PERMISSION_MISSING`, nach außen 403 `FORBIDDEN`. Ohne Grund heißt `PERMISSION_DENIED`, dass der aufrufende Service die Methode nicht nutzen darf (AD-38).
