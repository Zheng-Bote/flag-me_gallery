# Rubric-Review: Rust-Update der Spine

- **Datum:** 2026-12-28
- **Gegenstand:** `architecture-geogallery.md` (Arbeitsstand, uncommittet), Schwerpunkt AD-2, 16, 23, 26, 35, 36, 48, 52, Stack, Deferred
- **Grundlage:** Spine und Initiative vollständig, `git diff`, Stichproben in `.memlog.md` und epic-plattform-zugang
- **Nicht geprüft:** Versionsnummern (eigener Reviewer), Verhalten von Bibliotheken durch Ausführen. Aussagen zu libvips, Exiv2 und Quadlet stammen aus Fachwissen und sind unten als „zu bestätigen“ markiert, wo die Lösung davon abhängt.

## Urteil

Die Sprachentscheidung ist klar und durchgängig, aber noch nicht baufertig: Die Isolation in AD-52 nennt Ziele ohne Mittel, der C/C++-Dekoder in media hat keine vergleichbare Abschottung, und `service-core` lässt die Job-Queue offen.

Zählung: 0 critical, 5 high, 8 medium, 4 low.

## High

### H1: AD-52: Isolation ist nicht durchsetzbar formuliert, und der Hilfsprozess erbt die Identität von ingest (AD-38, AD-9)

ingest startet das Programm als Kindprozess. Ohne weitere Maßnahme läuft es unter derselben uid und kann offene Deskriptoren und die Umgebung erben. `SO_PEERCRED` (AD-38) unterscheidet es dann nicht von ingest: Ein übernommener Helfer dürfte `Reserve`, `Confirm` und `ReportRawMetadata` aufrufen. „Ohne Netz“ genügt nicht, weil ein Netz-Namespace Unix-Sockets mit Dateipfad nicht sperrt. Die Regel nennt weder Mechanismus noch Test. Ob der gewählte Mechanismus im Container mit systemd verfügbar ist, ist ebenfalls offen.

**Fix:** In AD-52 ergänzen:

> Ein Prozess je Datei, kein Pool. ingest startet ihn mit leerer Umgebung und nur drei Deskriptoren (Datei lesend, Ausgabe, Fehler); alle anderen sind geschlossen. Vor dem Lesen der Datei setzt der Prozess `no_new_privs` und einen seccomp-Filter, der u. a. `socket`, `connect`, `open*` und `execve` sperrt; Speicher- und CPU-Grenze per `rlimit`, die Laufzeit überwacht ingest. Lässt sich die Sperre nicht setzen, bricht er ab. CI-Test: Socket öffnen, Datei öffnen und Programm starten scheitern aus dem Helfer.

Dazu ein Prüfpunkt in epic-import-pipeline: „Sperren des Hilfsprozesses im `flagme`-Container wirksam; Exiv2 liest vom Deskriptor bzw. aus dem Speicher ohne Pfadzugriff“.

### H2: AD-36 / AD-52 / AD-13: media dekodiert dieselben nicht vertrauenswürdigen Dateien im Serviceprozess

AD-52 begründet die Trennung damit, dass eine präparierte Bilddatei über eine C++-Bibliothek Zugriff auf DB, Netz oder fremde Dateien bekommt. libvips, libheif und deren Codecs sind ebenfalls C/C++, laufen per Binding aber im media-Prozess, der DB-Zugang und `/storage` hat. Die Bedrohung ist nur auf einem von zwei Wegen behandelt. Die Spine sagt auch nicht, ob das bewusst akzeptiert ist.

**Fix:** In AD-36 oder als eigenes AD entscheiden. Vorschlag:

> Das Dekodieren und Kodieren in media läuft in einem eigenen Rust-Kindprozess mit denselben Regeln wie in AD-52 (Eingabe als Deskriptor, Ausgabe als Deskriptor, kein DB-Zugang, kein Netz, Zeit- und Speichergrenze). Nur die Loader der sechs Eingabeformate sind aktiv.

Mindestlösung, falls der Aufwand zu hoch ist: media-Unit ohne Egress, `originals/` nur lesend, Schreibrecht nur auf `derivatives/`, nur die sechs Loader, und das Restrisiko ausdrücklich als akzeptiert notieren.

### H3: AD-36: Für das Copyright-Feld fehlt ein Werkzeug

Die Regel verlangt zwei Schritte: ohne Metadaten speichern, „danach nur das Copyright-Feld“ schreiben. Der zweite Schritt braucht einen Metadaten-Schreiber für AVIF. Exiv2 darf nach AD-52 nur im Helfer laufen, den nur ingest startet, und der nur liest; im Stack steht kein anderes Werkzeug. Der epic-import-pipeline-Entwickler müsste eine neue C++-Ausnahme oder eine neue Bibliothek erfinden. Betroffen sind R6 und R31.

**Fix:** Den Satz ersetzen durch:

> media wendet die Orientierung an, entfernt im Speicher alle Metadatenfelder außer ICC, setzt nur das EXIF-Copyright-Feld und speichert in einem Schritt über `heifsave`. Technische Pflichtfelder, die libvips dabei selbst schreibt, stehen in einer festen Erlaubnisliste des CI-Tests.

Als Prüfpunkt aufnehmen: „Rust-Binding kann Metadatenfelder entfernen und Copyright setzen“ (zu bestätigen).

### H4: AD-16 / AD-36: Queue, Outbox-Relay und Principal fehlen in `service-core`

AD-36 zählt abschließend auf, wofür `service-core` „einzige Quelle“ ist: Socket Activation, Peer-Credentials, Health, Logs, OTel, Geheimnisse, Deadlines. Job-Queue, Outbox-Relay und Fehlerabbildung fehlen. AD-16 nennt „die Rust-Bibliothek“, ohne zu sagen, welche, und nennt sie „nur eine Implementierung“. Dieser Satz stammt aus der Zeit mit mehreren Sprachen. ingest, media, geocoder und catalog können so vier Queues bauen, genau das, was AD-16 und AD-36 verhindern sollen.

**Fix:**

- AD-36: Liste ergänzen um „Job-Queue und Outbox-Relay (AD-15, AD-16), Principal-Übernahme (AD-8, AD-38), `requestId`-Weitergabe und gRPC-Fehlerabbildung (AD-11)“.
- AD-16, letzter Satz: „Alle Rust-Services nutzen die Implementierung aus `service-core`; Vertrag bleibt die View aus `contracts/jobs/`.“

### H5 (älter): AD-26: TOTP-Geheimnisse und Cursor-Schlüssel ohne Regel

AD-26 legt genau drei Podman-Secrets fest: Konfig-Datei, Geocoder-Keys, URL-HMAC. iam besitzt TOTP-Geheimnisse (AD-1), die für die Prüfung wiederherstellbar sein müssen. Nirgends steht, dass sie verschlüsselt sind; sie lägen damit lesbar in DB, WAL-Archiv und Backups (Aufbewahrung 90 Tage). AD-31 verlangt außerdem authentifiziert verschlüsselte Cursor, ohne Schlüssel oder Besitzer. Mit `drogon_auth` als Basis entfällt nun auch die Vorlage, an der sich iam orientiert hätte.

**Fix:** AD-26 ergänzen:

> TOTP-Geheimnisse liegen verschlüsselt im Schema `iam`, Podman-Secret `iam-key`, gleiche Regeln (`key_id`, AAD). Der Cursor-Schlüssel der api (AD-31) liegt in der verschlüsselten Konfig-Datei.

„Drei Podman-Secrets“ wird „Vier“. Nur die Unit des Besitzers bekommt das jeweilige Secret.

## Medium

### M1: AD-52 / AD-2 / AD-13: Ablauf bei gescheiterter Extraktion offen

Der Dateiname in `originals/` braucht die Aufnahmezeit (R10), also muss die Extraktion vor dem Verschieben liegen; AD-2 nennt die Reihenfolge nicht. „Fehlercode am Job“ lässt offen, ob das Bild ohne Metadaten importiert wird, ob wiederholt wird und wo die Datei bleibt.

**Fix:** In AD-52: „Extraktion läuft vor `Reserve`. Absturz oder Zeitüberschreitung → `retry_wait`, nach der Versuchsgrenze `failed`; die Datei bleibt in `uploads/`, es entsteht keine Bildzeile. Bei `Reextract` bleibt `raw` unverändert. Eine lesbare Datei ohne Metadaten ist kein Fehler (AD-7).“

### M2: AD-52 / AD-34 / Stack: Besitzer von `RawMetadata` und C++-Protobuf fehlen

`contracts/proto/flagme/<service>/v1/` kennt nur Service-Pakete, `RawMetadata` nutzen aber catalog, ingest und der Helfer. Im Stack wurde „gRPC C++ / Protobuf“ gestrichen, der Helfer braucht weiter eine C++-Protobuf-Laufzeit.

**Fix:** AD-52: „`RawMetadata` liegt in `flagme.catalog.v1`.“ Stack: Zeile „Protobuf C++ (nur AD-52)“ mit Version ergänzen. Zusätzlich `buf` und `protoc` für den Rust-Codegen pinnen.

### M3: AD-36 / AD-48: Gemeinsame Versionen können auseinanderlaufen

„Version je Repo in `rust-toolchain.toml`“ und je ein `Cargo.lock` erlauben jedem Repo andere Stände, der Stack nennt dagegen feste. Das Release-Manifest in AD-48 pinnt Service-Repos, Verträge und Web, aber nicht `service-core`; epic-plattform-zugang zählt es dort bereits mit auf. Zwei Services können so mit verschiedenen Ständen der Peer-Credential-Prüfung in einem Image landen.

**Fix:** AD-48: „…pinnt den Tag jedes Service-Repos, von `service-core`, der Verträge und des Web-Builds; alle Services eines Releases nutzen denselben Tag von `service-core`, CI prüft das am `Cargo.lock`.“ AD-36: „Toolchain und Versionen von `tokio`, `tonic`, `prost`, `sqlx` gibt `service-core` vor.“

### M4: AD-23 / AD-1 / AD-36: Regeln passen nicht auf webauthn und backup-adapter

AD-36 sagt „Alle Services nutzen `sqlx`“, AD-23 „jeder Service erfüllt: eigenes Schema und Rollen“; `webauthn` ist zustandslos (AD-24) und der Adapter besitzt nichts (AD-1). In Go kann der Adapter `service-core` nicht nutzen und braucht für Logs, Geheimnisse und Deadlines eine zweite Implementierung, die AD-23 verhindern will. Unklar ist auch, ob er Health und Socket braucht: Im Graphen ruft ihn niemand auf.

**Fix:** AD-23: „Schema, Rollen und Job-Form gelten nur für Services mit Daten. `backup-adapter` ist reiner gRPC-Client ohne Socket und Health; er erfüllt JSON-Logs, Geheimnisse (AD-26) und Deadlines (AD-11) selbst. Seinen Zustand meldet er über `ReportBackup`.“ AD-36: „Services mit Schema nutzen `sqlx`.“

### M5: AD-50 / AD-51: Zwei Regeln aus dem alten AD-36 verloren

Der alte Text verlangte für die Geocoding-Bibliothek typisierte Fehler mit `retry_after` und „Keys ohne Klartext in URLs/Logs“. Kontingente und Sekundentakt sind in AD-50/51 gedeckt, diese beiden nicht: AD-50 nennt Logs, Views und Antworten, aber keine URLs in Traces oder Fehlertexten. Einige Anbieter erwarten den Key im Query-String, den eine OTel-Instrumentierung des HTTP-Clients aufzeichnen würde. AD-51 beachtet `Retry-After` nicht.

**Fix:** AD-50: „Sie erscheinen nie in Logs, Traces, Fehlertexten, Views oder Antworten; Anbieter-URLs werden nur ohne Query-String aufgezeichnet.“ AD-51, Jobs: „Nennt der Anbieter `Retry-After`, gilt es als Mindestwartezeit für alle Worker dieses Providers.“

Die übrigen gestrichenen Teile (C++-Standard, Conan-Rezepte für die Services, `with_libsystemd`, Snippet-Zuordnung) sind überholt; „ohne Passwort-Login“ deckt R2.

### M6: AD-48 / AD-26: Privates GHCR ohne Zugang und ohne Restore-Pfad

Das Image liegt jetzt privat in GHCR. Das Zugangstoken steht nicht in AD-26, und AD-27 zählt es nicht zu den gesicherten Dingen. Ein Restore auf leeren Host in ≤ 24 h (R24) hängt damit an einem nicht erfassten Geheimnis und einem externen Dienst. Offen ist zudem die Herkunft von `h2o` (eigener Build aus master) und `postgresql` (PostGIS plus PGroonga): AD-48 regelt nur das `flagme`-Image.

**Fix:** AD-48: „Das Manifest pinnt alle drei Images per Digest; alle liegen privat in GHCR.“ AD-27, Pflichten: „die Images des laufenden Releases und das Manifest sichern“. AD-26: Token mit reinem Leserecht liegt beim Host und wird mit den Schlüsseln getrennt gesichert.

### M7: Capability Map: R32 fehlt

`binds` nennt jetzt R32, die Map hat keine Zeile dafür, und AD-50 bindet nur R17 und R18. Inhaltlich ist R32 durch AD-50 gedeckt. Alle anderen Anforderungen R1–R31 stehen in der Map.

**Fix:** Zeile „R32 Geocoder-Konfiguration | geocoder + api + web | AD-50, AD-51, AD-26, AD-47“ ergänzen; AD-50 `Binds` um R32, AD-52 `Binds` um R27 (Aufnahmezeit) erweitern.

### M8: AD-25 / AD-48: Austausch einzelner Services gegen „nur aus dem Manifest“ (teils älter)

AD-25 tauscht Binaries im laufenden Container, AD-48 kennt nur das Image. Quadlet legt Container beim Start üblicherweise neu an (zu bestätigen); ein getauschtes Binary wäre nach einem Host-Neustart verschwunden, die Migration aber nicht. Neu durch das Update: media und der Helfer binden native Bibliotheken. Ein einzeln gebautes Binary kann daher nicht zu libvips, Exiv2 oder glibc im Basis-Image passen.

**Fix:** AD-48: „Service-Binaries werden im Builder-Image des jeweiligen `flagme`-Basis-Images gebaut. Auch ein Einzelaustausch folgt einem neuen Manifest; Binaries liegen in einem Volume je Release, damit ein Neustart denselben Stand startet. Eine Änderung nativer Bibliotheken ist ein Basis-Update.“

## Low

### L1: AD-23 / AD-49: „C++23 nur für den Hilfsprozess“ widerspricht dem Qt-Client

AD-49 nennt den bestehenden Desktop-Client in C++23.

**Fix:** AD-23: „Die Regel gilt für Komponenten im `flagme`-Container, nicht für Frontends (AD-49).“ Titel passend ändern, z. B. „Sprachen und sprachneutrale Verträge“.

### L2: Deferred: „Migrationswerkzeug pro Service frei“ ist überholt

Bei einheitlichem Rust und `sqlx` gibt es keinen Grund mehr für verschiedene Werkzeuge. Das Ausrollen (Owner-Rolle, Reihenfolge) müsste sonst je Service eigene Wege kennen.

**Fix:** Eintrag streichen, AD-28 ergänzen: „Migrationen mit `sqlx migrate`, eigener Schritt unter der Owner-Rolle vor dem Neustart, nie beim Start des Service.“

### L3: AD-35: „api-Plugin“ ist ein Drogon-Begriff

axum kennt keine Plugins in diesem Sinn.

**Fix:** „Audit ist ein Modul der api“; „Rust-Neubau“ streichen, das steht in AD-36.

### L4: AD-1 / Structural Seed: Hilfsprozess nicht sichtbar

AD-1 sagt „genau diese Komponenten“, der Helfer fehlt dort und im Diagramm.

**Fix:** In der Zeile ingest „(Hilfsprozess nach AD-52)“ ergänzen, im Seed `ingest --> exiv2-Helfer` als Kindprozess zeigen. Der Aufrufgraph bleibt unverändert.

## Checkliste

| Punkt | Ergebnis |
| --- | --- |
| Divergenzpunkte der Epics | Lücken: H2, H3, H4, M1 |
| Regeln durchsetzbar | AD-52 nicht (H1); AD-36 beim Copyright nicht (H3) |
| Deferred ohne Divergenzrisiko | ja, bis auf Migrationswerkzeug (L2) |
| R1–R32 gedeckt | inhaltlich ja; R32 fehlt in der Map (M7); R6/R31 mit H3 offen |
| Widerspruchsfrei | M3, M4, M8, L1 |
| Altes AD-36 | zwei Regeln verloren (M5), Rest überholt oder anderswo gedeckt |
| Deployment, Umgebungen, Betrieb | entschieden; Lücken bei Images und Restore (M6) und Einzelaustausch (M8) |
| gRPC intern, FlatBuffers nur api ↔ Frontend | durchgängig, keine Reste der zurückgenommenen Richtung |
