---
type: review
lens: adversary
target: _bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md
target_scope: Rust-Update vom 2026-12-28 (AD-23, AD-36, AD-52) und seine Wechselwirkung mit den übrigen ADs
reviewed: '2026-12-28'
---

# Adversarial Review: Rust-Update

**Methode:** Paare von Einheiten eine Ebene tiefer (Services, Epics, Repos), die jedes AD wörtlich einhalten und trotzdem nicht zusammenpassen. Befunde aus `review-adversary.md` und `review-adversary-ad50.md` sind nicht wiederholt. Wo `review-rubric-rust.md` denselben Punkt schon nennt, steht hier nur, was hinzukommt.

**Urteil:** Die Sprachwahl trägt, aber die Spine ist noch nicht baufertig: Die RLS-Rollen widersprechen der geforderten gemeinsamen Transaktion, die Abschottung in AD-52 ist auf dem naheliegenden Weg (systemd) nicht erreichbar, und für Deadlines, generierte Typen und Konfig-Geheimnisse gibt es über Repo-Grenzen keine eindeutige Regel.

**Belege:** Aussagen zu tonic 0.14.11 und sqlx 0.9.1 stammen aus dem Quelltext der veröffentlichten Crates, zu `security_invoker` aus der PostgreSQL-18-Doku, zu `PrivateNetwork`/`OOMPolicy` aus den systemd-Manpages. Nichts wurde in einem Podman-Container ausgeführt; solche Stellen sind als „zu prüfen“ markiert.

| # | Schwere | Lücke | Einheiten | Fix |
| --- | --- | --- | --- | --- |
| A1 | kritisch | Pflege-Pool und Service-Aufrufe passen nicht zu RLS und gemeinsamer Transaktion | import-pipeline × alben-sichtbarkeit (beide in catalog) | AD-39, AD-42 |
| A2 | hoch | Sandbox aus AD-52 so nicht erreichbar; Helfer hat die Identität von ingest | ingest × Hilfsprozess / Betrieb | AD-52 |
| A3 | hoch | Abgelaufene Deadline kommt als `CANCELLED` an, wird nicht weitergegeben und bricht Handler ab | api × iam/catalog, Outbox-Relay × media | AD-11, AD-36 |
| A4 | hoch | Eine Konfig-Datei, ein Schlüssel: jeder Service liest alle DB-Passwörter; ihr Format ist unversioniert | service-core × alle Services, backup-adapter (Go) | AD-26 |
| A5 | hoch | `security_invoker`-Views zwingen zu Rechten auf der Basistabelle | ingest/geocoder × api (Monitoring) | AD-3, AD-16 |
| A6 | hoch | `RawMetadata`: Paket, Größe und Kodierung offen | Hilfsprozess/ingest × catalog | AD-52, AD-34 |
| A7 | hoch | Kein Besitzer für generierten Code und geteilte Typen | service-core × api/iam/catalog × web | AD-34, AD-48 |
| A8 | hoch | `ReportBackup` ohne Bedeutung von „gesichert bis T“ | backup-adapter (Go, je Hosting) × catalog | AD-27, AD-23 |
| A9 | mittel | Migrationen: Ausführer, Tabelle und Rückweg offen | zwei Services × Release | AD-28, Deferred |
| A10 | mittel | `running` und Absturz-Erholung sind zwei Queue-Dialekte | media × geocoder/ingest × Admin-Ansicht | AD-16 |
| A11 | mittel | Fachlicher Fehlergrund hat keinen Vertrag | iam × catalog × api | AD-11, AD-34 |

---

## A1: Pflege-Pool und Service-Aufrufe passen nicht zu RLS (kritisch)

**Einheiten:** epic-import-pipeline (Reserve/Confirm in catalog) und epic-alben-sichtbarkeit (Neuberechnung in catalog).

**Kollision:**

1. AD-42 verlangt die Neuberechnung „in der Transaktion der auslösenden Änderung“. AD-39 gibt der Pflege `catalog_maint` mit eigenem Pool. Zwei Pools sind zwei Verbindungen und damit zwei Transaktionen. Ändert `catalog_app` ein Album oder Bild und wartet auf die Pflege, die dieselbe Zeile per `FOR UPDATE` sperrt, wartet der Handler auf sich selbst. PostgreSQL erkennt das nicht als Deadlock, weil die erste Transaktion aus seiner Sicht nur untätig ist. Committet man vorher, ist eine Einengung nicht mehr synchron.
2. `Reserve`, `Confirm` und `Report*` tragen keinen Principal (AD-38). Ohne `gg.principal` sieht `catalog_app` nichts (AD-39, `FORCE RLS`). `Reserve` kann die `image_id` für `DUPLICATE(image_id)` nicht lesen, `Confirm` trifft 0 Zeilen. `catalog_maint` ist „nie für Leseantworten“. Ein Entwickler erfindet einen Service-Principal, der andere nutzt `catalog_maint` für alles und umgeht damit RLS.
3. Die Form von `gg.principal` ist offen: JSON, einzelne Variablen oder nur eine UUID. Policies und Rust-Code entstehen in verschiedenen Epics. Zusätzliche Falle: Nach einer Transaktion mit `set_config(..., true)` liefert eine eigene Variable auf derselben Pool-Verbindung danach einen leeren String statt NULL. Wer „anonym“ als leeren String kodiert, macht aus „Principal vergessen“ den anonymen Zugriff; wer nur auf NULL prüft, bekommt je nach Verbindung einen Cast-Fehler statt 0 Zeilen. Der CI-Test auf frischer Verbindung bemerkt das nicht.

**Kosten:** Umbau aller Schreibpfade in catalog, sobald das zweite Epic darauf aufsetzt.

**AD-39, ergänzen:**

> Synchrone Neuberechnung (AD-42) läuft auf der Verbindung und in der Transaktion von `catalog_app` über `SECURITY DEFINER`-Funktionen mit festem `search_path`, Eigentümer `catalog_maint`. Der eigene Pool von `catalog_maint` dient nur dem Prüfjob und nachlaufenden Erweiterungen. `catalog_maint` erhält dafür eigene Policies, kein `BYPASSRLS`.
>
> Service-Aufrufe (AD-38) setzen `gg.principal` auf `service:<name>`, abgeleitet aus der uid; je Service gibt es eigene Policies nur für die Zeilen und Befehle seiner Methoden.
>
> `gg.principal` hat genau eine Form (JSON mit `kind = user | anon | service`, `user_id`, `group_ids`, `permissions`). NULL und leerer String gelten beide als fehlend und liefern 0 Zeilen; anonym ist immer ausdrücklich `kind = anon`. Nur eine Funktion in catalog öffnet Transaktionen auf RLS-Tabellen und verlangt den Principal als Argument; der Pool ist sonst nicht erreichbar. Der CI-Test läuft auch auf einer wiederverwendeten Verbindung.

---

## A2: Die Sandbox aus AD-52 ist so nicht erreichbar (hoch)

**Einheiten:** ingest-Repo (startet den Prozess) und epic-datensicherheit-betrieb bzw. Quadlet/Unit-Entwickler (soll „ohne Netz, DB, Dateisystem“ herstellen).

**Kollision:**

- **systemd-Optionen gelten je Unit.** ingest braucht DB, catalog-Socket und `/storage`. Eine Sperre an `ingest.service` träfe ingest selbst; das Kind erbt nur, was ingest darf. Eine eigene Unit für den Helfer widerspricht „nur ingest startet es“ und „kein Socket“; eine transiente Unit bräuchte Rechte am systemd-Manager, die ein unprivilegierter Dienst nicht haben sollte.
- **Namespaces sind im Container unsicher.** `PrivateNetwork=` oder `unshare` brauchen Rechte, die ein Container üblicherweise nicht hat (zu prüfen). Die Manpage warnt, dass `PrivateNetwork=` unmöglich sein kann und man sich nicht allein darauf verlassen soll. `CAP_SYS_ADMIN` für den Container zu vergeben, wäre ein schlechter Tausch.
- **„Ohne Netz“ reicht nicht.** Auch in einem Netz-Namespace bleiben Unix-Sockets mit Dateipfad erreichbar (Manpage). Der Helfer hat die uid von ingest; `SO_PEERCRED` (AD-38) hält ihn für ingest und erlaubt `Reserve`, `Confirm`, `ReportRawMetadata`. Bei gleicher uid sind je nach Einstellung auch `/proc/<pid>` und `ptrace` auf ingest möglich.
- **„Beendet ingest nicht“ widerspricht dem systemd-Standard.** Der Helfer liegt in der cgroup von ingest. Tötet ihn der OOM-Killer, beendet `OOMPolicy=stop` (üblicher Standard) die ganze Unit, also auch ingest.
- **Vererbung:** Die per Socket Activation übergebenen Deskriptoren von ingest dürfen nicht beim Helfer ankommen.
- **AD-36:** Sperren zwischen `fork` und `exec` brauchen in Rust `pre_exec`, also `unsafe` außerhalb eines FFI-Moduls. Das ist nicht erlaubt.

**Erreichbar ist es so:** Der Helfer sperrt sich selbst. Ein seccomp-Filter mit `no_new_privs` braucht keine Capability. Die Datei kommt als stdin; das geht in Rust ohne `unsafe`. Exiv2 liest aus einem Speicherpuffer statt über einen Pfad. Achtung: Bibliotheken und Zeichensatz-Module müssen vor dem Setzen des Filters geladen sein, sonst scheitern einzelne Dateien später am gesperrten Öffnen. Das ist mit dem Vorschlag H1 in `review-rubric-rust.md` vereinbar; neu sind Selbstsperre, OOM-Regel und Startreihenfolge.

**Durchsatz:** 10.000 Bilder/h sind 2,8 Bilder/s, also 360 ms je Bild über alle Worker und auf Profil M rund 5,8 Thread-Sekunden je Bild. Ein kurzer Prozessstart mit Exiv2 liegt nach Schätzung bei einigen zehn Millisekunden (nicht gemessen). Ein Prozess je Datei gefährdet das Ziel nicht; die AVIF-Kodierung bestimmt den Durchsatz. Ein wiederverwendeter Helfer wäre ein Rückschritt, weil eine präparierte Datei die Ergebnisse der folgenden verfälschen könnte. Der Benchmark bleibt als Prüfpunkt richtig.

**AD-52, dritten Punkt ersetzen:**

> Ein Prozess je Datei, kein Pool. ingest startet ihn mit leerer Umgebung und genau drei Deskriptoren: stdin = Datei (nur lesend), stdout = Ausgabe, stderr = verworfen. Der Helfer lädt zuerst alle Bibliotheken und Tabellen, setzt dann selbst `rlimit` (Speicher, CPU), `no_new_privs` und einen seccomp-Filter als Positivliste (kein `socket`, `connect`, `open*`, `execve`, `ptrace`, `kill`) und liest erst danach das erste Byte. Gelingt eine Sperre nicht, bricht er ab. Die Abschottung hängt nicht von Namespaces, Capabilities oder systemd-Optionen ab. ingest überwacht Laufzeit und Ausgabegröße. `ingest.service` nutzt `OOMPolicy=continue`; das Speicherlimit des Helfers liegt unter dem der Unit. Ein CI-Test im `flagme`-Container belegt, dass Socket, Datei und Programmstart scheitern und ingest einen Speicherabbruch des Helfers überlebt.

---

## A3: Deadline- und Abbruchverhalten in tonic (hoch)

**Einheiten:** api-Repo × iam/catalog-Repo; catalog-Outbox-Relay × media.

**Kollision:**

- tonic meldet einen abgelaufenen Zeitrahmen als `CANCELLED` („Timeout expired“), nicht als `DEADLINE_EXCEEDED`. Die api bildet nach gRPC-Standard `DEADLINE_EXCEEDED` auf 504 ab und behandelt `CANCELLED` als „Client weg“. Alle Zeitüberschreitungen verschwinden aus Fehlerzählern und Envelope-Codes. Ein Go-Client meldet dagegen lokal `DEADLINE_EXCEEDED`.
- AD-11 sagt „jeder Service gibt sie weiter“. tonic setzt die Grenze am Server durch, reicht den Restwert aber nicht an ausgehende Aufrufe weiter. Service A gibt den ursprünglichen Wert erneut weiter, Service B den Rest, Service C nichts.
- Läuft die Zeit ab, wird das Handler-Future verworfen, auch mitten in einer Änderung. sqlx stellt den Rollback nur in die Warteschlange der Verbindung; eine laufende Abfrage arbeitet in PostgreSQL weiter und belegt so lange eine Pool-Verbindung. Schritte außerhalb der DB (Umbenennen, `spawn_blocking`) werden nicht zurückgenommen. Ein Entwickler verlässt sich auf Abbruch, der andere entkoppelt mit `tokio::spawn`.
- Nur die api setzt Deadlines. `Confirm`, `Report*`, das Relay und der Backup-Adapter haben keine und können ewig hängen. Ein Relay, das `CANCELLED` als endgültig wertet, verliert Aufträge; eines, das es wiederholt, nicht.

**AD-11, ergänzen:**

> `service-core` liefert die einzige Client- und Server-Schicht: Sie gibt die verbleibende Zeit weiter, setzt `statement_timeout` je Transaktion auf höchstens diesen Rest und meldet Zeitablauf auf beiden Seiten als `DEADLINE_EXCEEDED`, nie als `CANCELLED`. Aufrufe ohne eingehende Deadline (Relay, `Confirm`, `Report*`, `ReportBackup`) nutzen einen Standardwert aus der Konfiguration.
>
> Wiederholbar sind `UNAVAILABLE`, `DEADLINE_EXCEEDED`, `CANCELLED`, `ABORTED` und `RESOURCE_EXHAUSTED`; alle anderen Codes sind für Job und Outbox endgültig. Die api wiederholt nur lesende Methoden. Jeder ändernde Handler muss an jedem `await` abbrechbar sein; Dateioperationen laufen nur in Jobs, nie im RPC-Handler. Ausnahme ist der Upload-Stream, dessen `*.part` ingest aufräumt.

---

## A4: Eine Konfig-Datei und ein Schlüssel für alle (hoch)

**Einheiten:** flagme-service-core × alle Service-Repos; dazu backup-adapter in Go.

**Kollision:**

- AD-26 beschreibt „eine“ verschlüsselte Datei und ein Secret `config-key`. Damit jeder Service sein Passwort lesen kann, muss er Schlüssel und Datei lesen. Ein übernommener media-Prozess kennt dann das Passwort von `catalog_app` und, falls dort abgelegt, von `catalog_owner`. AD-3, AD-9 und AD-39 sind umgangen, ohne dass ein AD verletzt ist. Die Konvention `/etc/flagme/<service>.*` deutet auf Dateien je Service, AD-26 auf eine gemeinsame.
- Das Format der Datei ist kein Vertrag. api mit `service-core` 0.5 und iam mit 0.3 lesen dieselbe Datei; ändert 0.5 den Aufbau von AAD oder `key_id`, startet iam nach dem nächsten Neustart nicht. AD-28 deckt nur Schema, Proto und `.fbs` ab. Die AAD „Tabelle und Zeilen-ID“ ist für eine Datei undefiniert.
- Der Go-Adapter baut Format und AAD aus dem Rust-Quelltext nach.

**AD-26, ergänzen:**

> Je Service und Rolle gibt es eine eigene verschlüsselte Datei und einen eigenen Schlüssel, beide nur für den Unix-User lesbar, der sie braucht; `config-key` wird zu `config-key-<service>`. Zugangsdaten der Owner-Rolle liegen getrennt und sind für keinen Laufzeit-User lesbar.
>
> Das Dateiformat ist Vertrag in `contracts/config/`: Formatversion, `key_id`, Nonce, AAD = `<service>/<eintrag>`, mit Testvektoren. Leser unterstützen die aktuelle und die vorige Version; geschrieben wird eine neue erst, wenn alle Services eines Releases sie lesen.

---

## A5: Veröffentlichte Views brauchen Rechte auf der Basistabelle (hoch)

**Einheiten:** ingest, media, geocoder (veröffentlichen Job-Views) × api (Admin-Ansicht).

**Kollision:** AD-3 schreibt für veröffentlichte Views `security_invoker = true` vor. Laut PostgreSQL braucht der Leser dann Rechte auf View **und** Basistabelle. Entwickler A gibt der api-Rolle `SELECT` auf die Job-Tabelle; damit liest die api Pfade und exakte Koordinaten offener Jobs, die AD-44 und AD-51 aus der View heraushalten. Entwickler B vergibt nur Rechte auf die View; die Abfrage scheitert. `security_invoker` ist nur für Views über RLS-Tabellen von catalog sinnvoll.

**AD-3, letzten Satz ersetzen:**

> Fremdzugriff nur per gRPC oder lesend auf ausdrücklich veröffentlichte Views. Views über RLS-Tabellen tragen `security_invoker = true` und werden nicht fremden Rollen freigegeben. Betriebs-Views (AD-16) laufen mit Rechten des Eigentümers, enthalten nur Spalten nach AD-44, und fremde Rollen erhalten `SELECT` nur auf die View, nie auf die Basistabelle. Die Grants stehen in den Migrationen des besitzenden Service.

---

## A6: `RawMetadata` ohne Paket, Grenze und Kodierung (hoch)

**Einheiten:** Hilfsprozess und ingest (Schreiber) × catalog (Empfänger, Besitzer der Metadaten).

**Kollision:**

- **Paket:** AD-34 kennt nur `flagme.<service>.v1`. ingest legt die Message in `flagme.ingest.v1`, weil es sie erzeugt; catalog in `flagme.catalog.v1`, weil `Confirm` dort liegt. Richtig ist catalog: Es besitzt die Daten und die RPCs, die sie tragen. (Ebenso `review-rubric-rust.md`.)
- **Größe:** R14 verlangt alle EXIF-, IPTC- und XMP-Metadaten. tonic nimmt standardmäßig höchstens 4 MB je Nachricht an und antwortet sonst mit `OUT_OF_RANGE`. Das passiert erst bei `Confirm`, also nachdem das Original schon in `originals/` liegt: Die Datei hängt dauerhaft zwischen Reservierung und Bestätigung.
- **Kodierung:** Alte EXIF- und IPTC-Texte sind oft kein UTF-8. In proto3 muss `string` UTF-8 sein; prost lehnt sonst die ganze Message ab. Ein NUL-Zeichen besteht diese Prüfung, scheitert aber beim Schreiben in eine `text`-Spalte.
- **Abbildungsstand:** Ändert der Helfer seine Feldabbildung, weiß catalog nicht, welche Bilder mit welchem Stand gelesen wurden. Ein gezielter Reindex ist unmöglich, nur 1 Mio. Bilder am Stück.

**AD-52, zweiten Punkt ergänzen:**

> `RawMetadata` liegt in `flagme.catalog.v1`, Besitzer catalog; Änderungen stimmt epic-import-pipeline ab. Sie trägt `extractor_version`, die catalog je Bild speichert. Texte sind gültiges UTF-8 ohne NUL; nicht umwandelbare Werte kommen als `bytes` mit Kennzeichen. Binärwerte über einer festen Grenze (z. B. eingebettete Vorschauen, MakerNotes) entfallen mit Vermerk. Die ganze Message hat eine feste Obergrenze unter dem gRPC-Limit. ingest prüft das alles **vor** `Reserve` und dem Verschieben; ein Verstoß ist ein Fehlercode am Job.

---

## A7: Generierter Code und geteilte Typen haben keinen Besitzer (hoch)

**Einheiten:** flagme-service-core × flagme-api/-iam/-catalog; flagme-api × flagme-web.

**Kollision:**

- `Principal` steht in Requests mehrerer Services (AD-8), doch jede Message gehört zu einem Service-Paket. iam und catalog definieren je einen eigenen `Principal`, die api rechnet um. Kommt ein Feld hinzu, fehlt es in einem davon.
- Generiert `service-core` den Typ für die Principal-Übernahme und der Service ihn noch einmal in seinem `build.rs`, sind das in Rust zwei verschiedene Typen, auch bei gleichem Vertragsstand.
- `service-core` bindet Vertrags-Tag 1.2, catalog 1.4. Das Manifest (AD-48) pinnt **einen** Tag der Verträge, geprüft wird nichts. Auch `access.yaml` wird beim Bauen eingelesen: Der Aufrufer kennt die neue Methode, der Empfänger lehnt sie ab.
- Gibt `service-core` Typen aus `tonic` oder `sqlx` in seiner Schnittstelle heraus, muss jedes Service-Repo dieselbe unverträgliche Version nutzen. Ein Sprung auf die nächste tonic-Version ist dann eine Änderung an acht Repos zugleich.
- `buf breaking` prüft `.fbs` nicht. Fügt die api ein Feld in der Mitte einer Tabelle ein, liest ein älterer Web-Stand oder der Desktop-Client falsche Werte ohne Fehler.

**AD-34, ergänzen:**

> Mehrfach genutzte Messages (`Principal`, Fehlergründe) liegen in `flagme.common.v1`, Besitzer Haupt-Repo. Der Rust-Code aller Protos entsteht einmal, als Crate `flagme-contracts` im Haupt-Repo, veröffentlicht mit dem Vertrags-Tag; `service-core` und Services binden diese Crate und generieren nicht selbst. C++ (AD-52) und Go generieren aus demselben Tag mit den im Stack gepinnten Werkzeugen. `.fbs`: neue Felder nur am Tabellenende, CI prüft mit `flatc --conform` gegen den letzten Tag.

**AD-48, ergänzen:**

> Das Manifest pinnt auch `service-core`. Alle Rust-Binaries eines Releases nutzen dieselbe Version von `flagme-contracts` und `service-core`; CI prüft das an den `Cargo.lock`-Dateien. `service-core` reexportiert `tonic`, `prost` und `sqlx`; Services binden diese nicht direkt. Bei Einzelaustausch (AD-25) darf ein Service höchstens einen Vertragsstand voraus sein, und der Empfänger wird vor dem Aufrufer getauscht.

---

## A8: `ReportBackup` ohne festgelegte Bedeutung (hoch)

**Einheiten:** backup-adapter in Go (je Hosting ein anderer) × catalog.

**Kollision:**

- catalog führt je Original „gesichert bis T“. Der Adapter sieht nur Dateien, keine `image_id`, und darf nur `ReportBackup` aufrufen. Adapter A meldet Pfade mit SHA256, Adapter B nur „Lauf fertig um T“. Bei 1 Mio. Originalen überschreitet eine Liste zudem das 4-MB-Limit.
- Ist T der Start, das Ende oder der Zeitpunkt des Snapshots? Mit dem Ende gelten Bilder als gesichert, die während des Laufs importiert wurden und fehlen. Die Admin-Ansicht zeigt dann „alles gesichert“, obwohl Originale ungesichert sind. Genau das soll AD-27 verhindern.
- AD-23 verlangt von „jedem Service“ Socket, Health, Schema und Job-Form; der Graph hat keine Kante zum Adapter. Der Go-Entwickler baut einen Socket, den niemand abfragen darf, oder lässt ihn weg. Bleibt der Adapter stehen, merkt es niemand.

**AD-27, ergänzen:**

> `ReportBackup` meldet je Lauf und Gegenstand (`originals | db | ledger`): Lauf-ID, `snapshot_started_at`, Ergebnis und Ausnahmen (SHA256, in Seiten). Ein Original gilt als gesichert, wenn es vor `snapshot_started_at` bestätigt wurde, der Lauf vollständig ist und es keine Ausnahme ist. Maßgeblich ist der Beginn, nie das Ende. Wiederholte Meldungen derselben Lauf-ID ändern nichts. Bleibt eine Meldung länger als die konfigurierte Frist aus, warnt catalog.

**AD-23, ergänzen:**

> `backup-adapter` ist reiner gRPC-Client: kein Socket, kein Health, kein Schema. Er erfüllt Deadline, Logs und Geheimnisse nach den Verträgen in `contracts/` und besteht einen gemeinsamen Vertragstest gegen catalog, der für jeden Hosting-Adapter gilt.

---

## A9: Migrationen (mittel)

**Einheiten:** zwei beliebige Service-Repos; dazu das Release aus AD-48.

**Kollision:**

- Das Werkzeug ist frei (Deferred). Service A ruft `sqlx::migrate!` beim Start auf und braucht dafür Owner-Rechte im Dienst; Service B nutzt einen eigenen Schritt.
- sqlx führt seine Historie standardmäßig in `_sqlx_migrations` ohne Schema. Zeigt der `search_path` zweier Owner-Rollen auf `public`, teilen sich beide Services die Tabelle, und der zweite bricht mit „Migration fehlt“ ab.
- Derselbe Fehler (`VersionMissing`) tritt beim Rückweg auf: Ein älteres Binary, das beim Start migriert, startet gegen das neuere Schema nicht, obwohl Expand/Contract es erlauben würde.
- Wer PostGIS und PGroonga anlegt und in welchem Schema, ist offen; catalog und geocoder können beide `CREATE EXTENSION` ausführen.

**AD-28, ergänzen, Deferred-Eintrag streichen:**

> Alle Services nutzen `sqlx migrate`. Migrationen laufen in einer eigenen Oneshot-Unit je Service unter eigenem Unix-User mit der Owner-Rolle vor dem Neustart, nie im Dienst. Die Historie liegt im eigenen Schema (`<service>._sqlx_migrations`), der `search_path` enthält kein fremdes Schema. Ein Service prüft beim Start nur die Mindestversion und startet auch gegen ein neueres Schema. Rollen, Schemata und Erweiterungen (Schema `extensions`) legt nur die Cluster-Einrichtung in `deploy/` an.

---

## A10: Zwei Bedeutungen von `running` (mittel)

**Einheiten:** media × geocoder/ingest; Leser ist die Admin-Ansicht.

**Kollision:** AD-16 verlangt `FOR UPDATE SKIP LOCKED`, sagt aber nicht, wie lange die Sperre hält. media hält die Transaktion über die ganze Kodierung: Nach einem Absturz ist der Job sofort frei, `running` ist aber für andere nie sichtbar, und jede Kodierung belegt eine Pool-Verbindung. ingest committet `running` und arbeitet danach: Der Status stimmt, aber nach einem Absturz bleibt der Job für immer `running`. Zusätzlich zum fehlenden Platz der Queue in `service-core` (siehe `review-rubric-rust.md`, H4) fehlt also die Semantik.

**AD-16, ergänzen:**

> Holen und Bearbeiten sind getrennte Transaktionen: Der Worker setzt `running` mit `lease_until` und Lauf-Token, committet, verlängert während der Arbeit und schließt nur mit gültigem Token ab. Abgelaufene Leases gehen nach `retry_wait` und zählen als Versuch. Es gilt die DB-Uhr. `LISTEN/NOTIFY` ist nur Beschleunigung; jeder Worker fragt zusätzlich regelmäßig ab.

---

## A11: Fachlicher Fehlergrund ohne Vertrag (mittel)

**Einheiten:** iam × catalog als Sender, api als Übersetzer.

**Kollision:** AD-11 erlaubt nur Standardcodes, AD-29 verlangt aber einen fachlichen `code` aus einer geschlossenen Liste. `FAILED_PRECONDITION` kann „Link abgelaufen“, „letzter Admin“ oder „Obergrenze zu eng“ bedeuten. iam schreibt den Grund in die Message, catalog in einen Trailer, die api wertet Texte aus. Eine Textänderung in iam ändert dann unbemerkt die öffentliche API.

**AD-11, ergänzen:**

> Fachliche Gründe stehen als `google.rpc.ErrorInfo.reason` in den Statusdetails, Werte aus einem Enum in `flagme.common.v1`. Die Zuordnung Grund → Envelope-`code` liegt in `contracts/` und wird in CI auf Vollständigkeit geprüft. Der Text der Statusmeldung ist nur fürs Log und unterliegt AD-44.

---

## Geprüft, keine Lücke

- **Dateiübergabe und AD-46:** Ein von ingest per `openat2` geöffneter Deskriptor passt genau zur Übergabe in AD-52.
- **`SO_PEERCRED` in tonic:** Laut Memlog über `UdsConnectInfo` verfügbar; AD-38 bleibt mit Rust umsetzbar.
- **RLS-Principal und Abbruch:** Weil `set_config(..., true)` an die Transaktion gebunden ist und sqlx vor der Wiederverwendung zurückrollt, gelangt kein Principal in die nächste Anfrage. Offen ist nur die Form (A1).
- **FlatBuffers nur außen:** Kein Konflikt mit Protobuf innen, solange die Umwandlung nur in der api liegt (AD-30).
