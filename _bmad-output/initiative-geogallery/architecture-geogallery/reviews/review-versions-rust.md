---
review: versions-and-fit-rust
target: architecture-geogallery.md (status final, updated 2026-12-28, Stand nach Wechsel auf Rust)
lens: "Jede Technologieentscheidung gegen das Web geprüft: aktuelle Version, Existenz, Eignung, Verträglichkeit, Sicherheitsmeldungen"
date: 2026-12-28
method: crates.io-Index, Quelltext der Crates, RustSec advisory-db (Stand 2026-12-28) mit cargo-audit, GitHub-Releases und -Advisories, Herstellerdoku, zwei Kompilier- und Laufversuche (macOS arm64, Rust 1.100.1)
---

# Review — Versionen und Eignung nach dem Wechsel auf Rust

**Urteil:** Der Rust-Stack passt zusammen und hat keine offene Sicherheitsmeldung; vor der Umsetzung zu ändern sind aber der H2O-Commit, das libvips-Binding samt Copyright-Weg (AD-36) und die Geo-Suche unter RLS (AD-33/AD-39).

Kennzeichen: **[getestet]** = selbst ausgeführt, **[Quelle]** = in Quelltext oder Doku gelesen, **[Schluss]** = daraus abgeleitet, nicht ausgeführt.

## Befunde

### V1 — Gepinnter H2O-Commit hat 22 bekannte Lücken (kritisch)

`d3e43fcf` liegt 117 Commits hinter `master`. Am 2026-12-08 hat H2O 22 Advisories veröffentlicht: 1 kritisch, 18 hoch, 2 mittel, 1 niedrig. Alle Korrekturen kamen nach dem Pin. [Quelle] Für diese Architektur wichtig:

- **Kritisch:** WebSocket-Upgrades können ungerahmte Daten an einen HTTP/1-Upstream weiterreichen; damit lassen sich Requests in die Verbindung zur api einschleusen. Voraussetzung sind `proxy.tunnel` OFF und dauerhafte Upstream-Verbindungen; Letztere sind Vorgabe.
- **Hoch:** Nach einem Fehler wiederverwendete HTTP/1-Upstream-Verbindungen können Antworten vertauschen. Zwischen h2o und api hieße das: Antwort eines Nutzers an einen anderen.
- **Hoch:** Request-Ziele ohne führenden Schrägstrich führen bei internen Weiterleitungen, auch `X-Reproxy-URL`, zu ungültigen Speicherzugriffen. AD-12 nutzt `reproxy`.
- **Hoch:** Header mit Unterstrich überdecken vertrauenswürdige Header in mruby. AD-12 prüft Signaturen in mruby.

**Änderung (Stack):** H2O `master`-Commit `52a34761` (2026-12-08) oder neuer. Dazu eine Regel in AD-48: H2O hat keine Releases, also Advisories regelmäßig prüfen und den Pin nachziehen.

Quellen: https://github.com/h2o/h2o/security/advisories · https://github.com/h2o/h2o/security/advisories/GHSA-7vg6-f5pg-mf8h · https://github.com/h2o/h2o/security/advisories/GHSA-94mq-frrj-r7x5 · https://github.com/h2o/h2o/security/advisories/GHSA-6mf6-h9vf-5cpp · https://github.com/h2o/h2o/security/advisories/GHSA-ppvx-vcfm-7cjc · https://github.com/h2o/h2o/compare/d3e43fcf...master

### V2 — PostGIS-Indizes greifen unter RLS nicht (hoch)

PostgreSQL 18 sagt ausdrücklich: Bei Tabellen mit RLS-Policies kann kein Index-Scan gewählt werden, wenn die Funktion hinter dem Operator nicht `LEAKPROOF` ist. In PostGIS 3.7 sind `geography_overlaps` (`&&`) und `ST_DWithin(geography)` nicht so markiert. [Quelle] Radius-, Polygon- und BBox-Suche nach AD-33 würden unter AD-39 also alle für die Policy sichtbaren Zeilen einzeln prüfen; bei 1 Mio. Bildern ist das Leistungsziel gefährdet. [Schluss]

Nicht betroffen: die PGroonga-Operatorfunktionen für Volltext (`pgroonga_match_text`, `pgroonga_query_text`) sind `LEAKPROOF`, ebenso `starts_with` und die Text- und Zeitvergleiche; Quadkey-Cluster und Volltextsuche bleiben indexfähig. Ebenfalls nicht `LEAKPROOF` sind `LIKE`, reguläre Ausdrücke und Array-Überlappung (`&&`), was Tag-Filter über Arrays trifft. Die Policy selbst darf `vis_group_ids && …` nutzen.

**Änderung (AD-33):** Radius, Polygon und BBox zuerst über Quadkey-Bereiche auf dem B-Tree-Index eingrenzen, danach mit PostGIS exakt nachfiltern. **AD-39** ergänzen: „Filter in Leseabfragen nutzen für den Indexzugriff nur `LEAKPROOF`-Operatoren; CI prüft den Plan unter `catalog_app`.“ Alternative: PostGIS-Funktionen per Superuser `LEAKPROOF` setzen; das ist eine eigene Sicherheitszusage und nach jedem Extension-Update zu prüfen. Prüfpunkt mit `EXPLAIN` in epic-import-pipeline aufnehmen.

Quellen: https://www.postgresql.org/docs/18/rules-privileges.html · https://www.postgresql.org/docs/18/ddl-rowsecurity.html · https://raw.githubusercontent.com/postgis/postgis/stable-3.7/postgis/geography.sql.in · https://raw.githubusercontent.com/pgroonga/pgroonga/main/data/pgroonga.sql

### V3 — Crate `libvips` 2.3.0 kann das Copyright-Feld nicht setzen; der Weg in AD-36 geht so nicht (hoch)

AD-36 verlangt: ohne Metadaten speichern, „danach nur das Copyright-Feld“ schreiben.

- Nachträglich schreiben geht mit Exiv2 nicht: Für AVIF (BMFF) wirft `writeMetadata()` immer einen Fehler. [Quelle]
- Beim Speichern setzen geht mit dem Crate `libvips` nicht: Es bietet kein Setzen oder Entfernen von Bildfeldern und gibt den rohen Zeiger nicht heraus. `ForeignKeep` ist ein einfaches Enum, `EXIF|ICC` also nicht kombinierbar (offenes Issue #145); über die Optionszeichenkette `x.avif[keep=exif|icc]` geht es. [Quelle, getestet]
- Offene Speicherfehler im Crate `libvips`: #188 (`*_with_opts` der Loader übergibt Ausgabeparameter falsch, undefiniertes Verhalten), #120 (`new_from_buffer`/`new_from_memory` nicht speichersicher). Laut README ist `VipsImage` nicht threadsicher.

**Alternative `rs-vips` 0.8.0** (Fork, 2026-12-11, erzeugt gegen 8.19.0): kann Felder setzen und entfernen, `keep` als Bitmaske annehmen und macht den rohen Zeiger zugänglich. Test gegen libvips 8.18.8 mit libheif 1.23.7: Quellbild mit GPS, Artist, Kommentar, XMP, IPTC und Orientierung; alle Felder `exif-*`, `xmp-*`, `iptc-*` entfernt, `exif-ifd0-Copyright` gesetzt, `keep = EXIF|ICC`. Ergebnis: Copyright und ICC vorhanden, keine der Quellangaben mehr. [getestet] Risiko: ein einzelner Betreuer, rund 25.000 Downloads (`libvips`: rund 1,57 Mio.).

libvips ergänzt beim Schreiben von EXIF immer technische Pflichtfelder (Orientierung = 1, Auflösung, Maße, ExifVersion, ColorSpace). „Nur Copyright“ ist wörtlich nicht erreichbar.

**Änderung (AD-36):** „media entfernt vor dem Speichern alle EXIF-, XMP- und IPTC-Felder, setzt das Copyright-Feld und speichert mit `heifsave` und `keep = EXIF|ICC`; zulässig sind nur Copyright, ICC und die technischen Pflichtfelder von libvips.“ **Stack:** `rs-vips` 0.8.0 statt `libvips` 2.3.0, gekapselt in einem Modul; Rückfallweg ist ein eigenes schmales FFI-Modul.

Quellen: https://github.com/olxgroup-oss/libvips-rust-bindings/issues/145 · https://github.com/olxgroup-oss/libvips-rust-bindings/issues/188 · https://github.com/olxgroup-oss/libvips-rust-bindings/issues/120 · https://crates.io/crates/rs-vips · https://github.com/mrdkprj/rs-vips · https://raw.githubusercontent.com/Exiv2/exiv2/v0.28.9/src/bmffimage.cpp · https://raw.githubusercontent.com/libvips/libvips/v8.18.8/libvips/foreign/exif.c

### V4 — libheif „≥ 1.23“ lässt verwundbare Versionen zu (hoch)

libheif 1.23.7 (2026-10-26) behebt eine Reihe als hoch eingestufter Lücken, darunter einen Heap-Überlauf und ein Use-after-free; betroffen sind je nach Meldung Versionen bis 1.23.6. media dekodiert fremde HEIC-Dateien damit. Debian trixie liefert 1.23.6; 1.23.7 liegt dort erst in `proposed-updates`.

**Änderung (Stack):** libheif ≥ 1.23.7. Zu erwägen: AD-52 schützt nur die Metadaten-Extraktion, media dekodiert dieselben fremden Dateien ungeschützt im Service. Mindestens Zeit- und Speichergrenzen und kein Netz für media festlegen.

Quellen: https://github.com/strukturag/libheif/security/advisories · https://github.com/strukturag/libheif/releases · https://sources.debian.org/src/libheif/

### V5 — Weitere nicht mehr aktuelle Zeilen (mittel)

| Zeile | Spine | Vorschlag | Grund |
| --- | --- | --- | --- |
| libvips | 8.18.7 | **8.18.8** (2026-11-27) | zahlreiche Überlauf- und Grenzprüfungen. 8.19.0 (2026-11-30) ist die neue Reihe; für den Start reicht 8.18.8. Debian trixie hat nur 8.16.1, also selbst bauen |
| PostgreSQL | 18 | **≥ 18.7** (2026-11-12) | viele CVEs; dazu eine RLS-Korrektur: `ON CONFLICT`-Bedingungen konnten verborgene Zeilen sehen. Für vollen Schutz bei CVE-2026-6460 müssen C-Erweiterungen neu gebaut werden. Vorhandene inkrementelle Backups gelten als unzuverlässig (betrifft AD-27) |
| PostGIS | 3.7.0 | **3.7.1** (2026-12-22) | falsche Treffer und fehlende Indextreffer bei `geography` nahe ±180° und den Polen, SP-GiST- und Raster-Härtung |
| PostGIS-Image | `postgis/postgis:18-3.7` | Tag bleibt, per **Digest** pinnen | Der Tag wandert. Das Image vom 2026-12-21 enthält noch 3.7.0; 3.7.1 liegt schon im PGDG-Repo. Es gibt nur `amd64` |
| PGroonga | 4.1.0 | **4.1.1** (2026-12-10) | Paket `postgresql-18-pgdg-pgroonga` 4.1.1 für trixie vorhanden. Neu: Unterstützung für PG 19, `pgroonga.enable_plugins` |
| Podman | 6.2.0 | **6.2.1** (2026-11-24) | behebt u. a. Startfehler bei read-only-Containern mit Secrets (AD-25/26). Sicherheitskorrekturen stecken schon in 6.2.0 |
| Exiv2 | ≥ 0.28.9 | unverändert | neueste Version; Debian trixie hat 0.28.5, also selbst bauen |
| Angular | 22 | unverändert | aktuell 22.3.4 |

AD-37 bleibt richtig, die Begründung „Erweiterungen fehlen“ gilt für PG 19 aber nicht mehr: PostGIS 3.7 und PGroonga 4.1.1 unterstützen es.

Quellen: https://github.com/libvips/libvips/releases/tag/v8.18.8 · https://www.postgresql.org/docs/release/18.7/ · https://postgis.net/2026/12/PostGIS-Patch-Releases/ · https://postgis.net/docs/manual-3.7/release_notes.html · https://hub.docker.com/r/postgis/postgis · https://github.com/pgroonga/pgroonga/releases/tag/4.1.1 · https://github.com/podman-container-tools/podman/releases · https://github.com/Exiv2/exiv2/security/advisories

### V6 — Stack-Tabelle nennt mehrere nötige Crates nicht (mittel)

`service-core` ist einzige Quelle für Socket Activation und OTel (AD-36). Ohne Pin wählt jedes Repo selbst; OpenTelemetry-Crates vertragen sich nur innerhalb derselben 0.x-Reihe.

**Änderung (Stack), neue Zeilen:**

| Name | Version |
| --- | --- |
| tonic-prost-build | 0.14.11 |
| opentelemetry / opentelemetry_sdk / opentelemetry-otlp (`grpc-tonic`) | 0.33.1 |
| tracing-opentelemetry | 0.34.0 |
| tonic-tracing-opentelemetry (optional, Trace-Weitergabe) | 0.42.1 |
| listenfd | 1.0.2 |
| postgis (Rust-Crate, Feature `sqlx-0_9`) | 1.0.1 |
| webauthn-rs | 0.6.3, Feature `danger-allow-state-serialisation` |

Quellen: https://index.crates.io/op/en/opentelemetry-otlp · https://index.crates.io/tr/ac/tracing-opentelemetry · https://index.crates.io/to/ni/tonic-tracing-opentelemetry · https://crates.io/crates/listenfd · https://crates.io/crates/postgis

### V7 — WebAuthn-Zustand: machbar, aber nur mit „danger“-Feature (mittel)

`PasskeyRegistration` und `PasskeyAuthentication` sind nur mit `danger-allow-state-serialisation` serialisierbar. [Quelle] Die Bibliothek verlangt, dass der Zustand serverseitig bleibt, sonst drohen Replay-Angriffe. Die Ablage bei iam erfüllt das.

**Änderung (AD-24):** „iam speichert den Zustand als undurchsichtigen Wert mit kurzer Frist, an Konto und Vorgang gebunden, und löscht ihn beim ersten Einlösen atomar. Er verlässt nie den Server. Der nach der Prüfung geänderte Credential-Stand (Zähler) geht an iam zurück.“ Das Format ist keine stabile Schnittstelle: Bei einem Update von webauthn-rs dürfen offene Vorgänge verfallen. [Schluss]

Quelle: https://docs.rs/webauthn-rs/0.6.3/webauthn_rs/prelude/struct.PasskeyRegistration.html

### V8 — FlatBuffers 25.9.23: Pin vertretbar, für den Qt-Client nicht (niedrig, später hoch)

npm steht weiter bei 25.9.23; Upstream und crates.io sind bei 26.12.11 (2026-12-12) mit Korrekturen an Verifier und Grenzprüfungen, vor allem in C++ und Swift. Eine Meldung bei RustSec oder GitHub für 25.9.23 gibt es weder für npm noch für das Crate. Die zwei Rust-Korrekturen betreffen eigene Allokatoren und 32-Bit-x86, nicht den Einsatz hier. Die api schreibt FlatBuffers nur und liest keine fremden.

**Änderung (AD-30/Stack):** 25.9.23 für flatc, Crate und npm behalten; ergänzen: „die api nimmt keine FlatBuffers entgegen“. Der Qt-Client nutzt mit dem Desktop-Epic die dann aktuelle C++-Version; das Binärformat ist versionsübergreifend gleich.

Quellen: https://github.com/google/flatbuffers/releases/tag/v26.12.11 · https://github.com/google/flatbuffers/pull/8898 · https://github.com/google/flatbuffers/pull/9465 · https://registry.npmjs.org/flatbuffers

### V9 — Identität nicht in gRPC-Metadaten (niedrig)

tonic bis 0.14.9 ließ Clients geprüfte Metadaten über HTTP/2-Trailer überschreiben (hoch, behoben in 0.14.10; Pin 0.14.11 ist sicher). Die Meldung steht nicht bei RustSec, cargo-audit hätte sie also nicht gezeigt.

**Änderung (AD-38):** Service-Identität nur aus der Peer-uid in den Request-Extensions, nie aus Metadaten. `X-Request-ID` als Metadatum ist unkritisch.

Quelle: https://github.com/grpc/grpc-rust/security/advisories/GHSA-mmfq-w86w-pw4w

## Antworten auf die acht Fragen

1. **libvips-Binding:** `libvips` 2.3.0 läuft gegen 8.18.8, hat `heifsave` und `keep`, kann aber kein Copyright setzen. `rs-vips` 0.8.0 kann es. [getestet, V3]
2. **Socket Activation und UDS:** Ja. `listenfd` übernimmt den Socket, danach `set_nonblocking(true)`, `UnixListener::from_std` und `serve_with_incoming`. Clients verbinden sich mit `unix:///pfad`. Ein Versuch mit übergebenem `LISTEN_FDS`, tonic-health und Peer-uid lief durch, simuliert auf macOS, nicht unter systemd. `listenfd` vor dem Start der Laufzeit aufrufen, da es Umgebungsvariablen ändert.
3. **Verträglichkeit:** Alle Pins lösen gemeinsam auf und kompilieren: je eine Version von tokio 1.55.1, hyper 1.13.1, tower 0.5.3, http 1.6.0, prost 0.14.6, tonic 0.14.11. Höchste angegebene MSRV ist 1.94 (sqlx), unter 1.101. OTel-Reihe 0.33 passt zu tonic 0.14 und gehört in die Tabelle (V6).
4. **FlatBuffers 25.9.23:** Pin haltbar, keine Meldung dafür gefunden (V8).
5. **RUSTSEC:** cargo-audit über den aufgelösten Lockfile fand keine Schwachstelle. Einziger Hinweis: `chrono` „unmaintained“ (RUSTSEC-2026-0543), nur als nicht genutzte optionale Abhängigkeit im Lockfile. Bei sqlx das Feature `time` statt `chrono` wählen.
6. **sqlx 0.9:** `begin()` und `set_config(…, true)` auf derselben Transaktion sind poolsicher, weil PostgreSQL den Wert am Transaktionsende verwirft. `PgListener` verbindet sich neu, verliert aber Meldungen während der Trennung: Worker müssen zusätzlich regelmäßig abfragen (in AD-16 ergänzen). PostGIS-Typen liefert nicht sqlx, sondern das Crate `postgis` 1.0.1, das `geometry` und `geography` kann; `geozero` 0.15.1 unterstützt nur sqlx 0.8. [kompiliert, nicht gegen eine Datenbank ausgeführt]
7. **Übrige Zeilen:** siehe V1, V4, V5.
8. **WebAuthn-Zustand:** Ja, mit `danger-allow-state-serialisation` (V7).

## Geprüft und in Ordnung

- Rust 1.101.0 ist die aktuelle stabile Version (Kanal vom 2026-12-24).
- `totp-rs` 6.0.0 (MSRV 1.88) und `chacha20poly1305` 0.11.0 (MSRV 1.85): keine offenen Meldungen.
- `opentelemetry_sdk` 0.33.1 liegt über der Korrektur für CVE-2026-48504 (0.32.1).
- webauthn-rs 0.6.3 enthält die Korrektur zur Origin-Prüfung (GHSA-22w3-693w-x895).

## Nicht geprüft

- Kein Lauf auf Linux, unter systemd oder mit Rust 1.101 (lokal 1.100.1; die MSRV-Angaben lassen kein Problem erwarten).
- Kein Lauf gegen PostgreSQL: RLS-Pläne (V2), `set_config`, `LISTEN` und PostGIS-Typen beruhen auf Doku und Quelltext.
- libvips-Test nur mit JPEG als Eingabe, nicht mit HEIC, TIFF und den übrigen Formaten; keine Leistung oder Parallelität gemessen.
- Zusammenspiel von PGroonga 4.1.1 und PostGIS 3.7.1 in einem Image; ob die Pakete nach PG 18.7 neu gebaut wurden.
- Mehrere Sockets in einen systemd-Container durchreichen (bleibt Prüfpunkt der Spine).
- Verfügbarkeit von Podman 6.2.1 in der Ziel-Distribution, da diese nicht festgelegt ist.
- Conan 2, CMake, Spartan/UI und Qt 6.10+ wurden nicht erneut geprüft.
