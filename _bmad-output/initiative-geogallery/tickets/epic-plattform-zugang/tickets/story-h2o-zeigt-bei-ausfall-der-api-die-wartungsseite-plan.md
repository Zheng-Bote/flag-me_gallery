---
title: 'H2O zeigt bei Ausfall der api die Wartungsseite'
type: feature
ticket: '11'
created: '2026-12-31'
status: built
baseline_revision: '53b98952c6897ee6542ee19a9d42fd90374c4420'
route: full
route_source: auto
risk: medium
review: quick
review_source: pinned
lenses_ran: [quick]
review_loop_iteration: 0
context: []
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Läuft die api nicht, antwortet H2O mit einer nackten Fehlermeldung. Für das H2O auf dem Server gibt es im Repo noch keine Konfiguration.

**Approach:** `deploy/h2o/` liefert den Teil der H2O-Konfiguration für die Galerie samt statischer Wartungsseite. Er leitet alles an die api weiter; ist sie nicht erreichbar, kommt für jede Adresse die Wartungsseite. Der Nutzer bindet ihn auf dem Server ein und bringt H2O auf den nötigen Stand.

## Boundaries & Constraints

**Always:** Die Datei gilt nur für den Host der Galerie; andere Dienste auf diesem H2O bleiben unberührt. Hostname, Port und Zertifikat stehen nur in der Konfiguration des Servers, nicht im Repo. Fehlerantworten der api selbst gehen unverändert durch. Die Seite braucht nichts nachzuladen, enthält kein JavaScript und nennt keine technischen Einzelheiten. H2O ist master-Commit 52a34761 oder neuer, mit mruby (AD-48).

**Never:** Container, TLS-Einstellungen, CSP der Anwendung, Auslieferung des Angular-Builds, signierte URLs (Story 13 und später); Änderungen an api, web oder Verträgen; Zugriff von Claude auf den Server; ein H2O-Build in der CI.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| api läuft | beliebige Anfrage | Antwort der api unverändert | – |
| api meldet Fehler | api antwortet 404 oder 503 mit Envelope | Envelope unverändert | – |
| Socket fehlt | GET, POST, PATCH, DELETE auf `/`, `/api/v1/me`, `/beliebig` | 503, Wartungsseite, `Retry-After`, `Cache-Control: no-store` | – |
| Socket ohne Prozess | Socket-Datei liegt noch da | wie „Socket fehlt“ | – |
| HEAD bei Ausfall | HEAD `/` | 503 ohne Inhalt | – |
| api wieder da | erste Anfrage nach dem Start | Antwort der api, ohne Neustart von H2O | – |
| Anderer Host | Dienst auf demselben H2O antwortet 502 | seine eigene Antwort, keine Wartungsseite | – |

</frozen-after-approval>

## Code Map

- `deploy/systemd/api.socket` -- `/run/flagme/api.sock`, Gruppe `flagme-call-api`: Der User von H2O muss in dieser Gruppe sein. Nicht ändern
- `services/api/src/envelope.rs`, `auth.rs`, `health.rs` -- die api antwortet nur mit 500 und 503, nie mit 502; H2O meldet jeden Verbindungsfehler als 502 (`lib/core/proxy.c`). 502 heißt also: api nicht erreichbar
- `web/src/styles.css`, `web/public/favicon.svg` -- Farben und Schrift als Vorlage; nichts importieren
- `deploy/dev/README.md`, `deploy/postgres/README.md` -- Ton und Aufbau der Anleitungen
- `.github/workflows/ci.yml` -- ShellCheck-Aufruf, um `deploy/h2o/*.sh` erweitern

## Tasks & Acceptance

**Execution:**
- [x] `deploy/h2o/maintenance.html` -- eigenständige Seite auf Deutsch, `lang="de"`, hell und dunkel, für kleine Bildschirme: „FlagMe ist gerade nicht erreichbar“ und „Bitte versuche es in ein paar Minuten noch einmal.“
- [x] `deploy/h2o/flagme.yaml` -- Inhalt eines Host-Eintrags, einzubinden mit `!file`: mruby-Handler vor `proxy.reverse.url` auf den Socket; eigene CSP für die Seite (`default-src 'none'`, Style per Hash)
- [x] `deploy/h2o/check.sh` -- nimmt den Pfad zu einem H2O-Programm, startet es mit dieser Konfiguration, einem zweiten Host und einer Ersatz-api in einem temporären Ordner und prüft jede Zeile der Matrix sowie den CSP-Hash; räumt immer auf; unter einer Minute, auf macOS und Linux
- [x] `deploy/h2o/README.md` -- H2O bauen (Commit, `WITH_MRUBY=ON`, OpenSSL 3), Einbinden, Konfiguration testen, neu laden, zurücknehmen, Abnahme mit `curl`; api zum Test mit `systemctl stop api.socket api.service` anhalten, weil der Socket sie sonst wieder startet
- [x] `.github/workflows/ci.yml` -- ShellCheck auch für `deploy/h2o/*.sh`
- [x] `_bmad-output/initiative-geogallery/deferred-work.md` -- zwei Punkte für Story 13: Liefert H2O den Angular-Build selbst aus, muss die Wartungsseite auch diese Adressen abdecken; `check.sh` in der CI mit dem H2O aus dem Container ausführen. Beim Eintrag zu `X-Forwarded-For` ergänzen, was der Versuch zeigt

**Acceptance Criteria:**
- Given ein gebautes H2O, when `deploy/h2o/check.sh <h2o>` läuft, then sind alle Zeilen der Matrix grün, und ohne den Handler scheitert der Lauf.
- Given das H2O des Servers mit eingebundener Datei und keine laufende api, when der Nutzer beliebige Adressen der Galerie öffnet, then sieht er überall die Wartungsseite, und die anderen Dienste antworten wie zuvor.

## Implementation Notes

- Direkt in der Session umgesetzt, ohne Subagent: H2O war aus dem Versuch schon gebaut.
- Der Handler liegt in `maintenance.rb` statt in der YAML-Datei; so tauscht `check.sh` ihn für die Gegenprobe aus.
- `h2o -m test` bemerkt eine fehlende `maintenance.html` nicht. H2O startet trotzdem, nur die Galerie antwortet mit 500. Steht in der README.
- `check.sh` lief auf macOS mit einem H2O, dessen ENGINE-Funktionen (OpenSSL 4) durch Platzhalter ersetzt sind, also ohne TLS. Auf Linux nicht gelaufen.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 3, low 2, false 1. Prüfer: `quick`.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| HTML-Kommentar nennt interne Dateien | low | patch | Seite geht unverändert an jeden Besucher; Kommentar entfernt |
| `install` in der README findet die Dateien nicht | medium | patch | Schritt 2 startet im Haupt-Repo, Schritt 3 nannte nur Dateinamen |
| Installation von H2O unvollständig beschrieben | medium | patch | `mruby.c` bricht ohne `share/h2o/mruby/preloads.rb` ab; im Versuch gesehen. Jetzt eigener Ordner je Stand |
| Handler hält den Inhalt der Anfrage im Speicher | medium | patch, defer | `prepare_subreq_entity` liest alles, Vorgabe von H2O ist 1 GB. Grenze 1 MiB mit 413; Uploads in `deferred-work.md` |
| `check.sh` prüft die dokumentierte Einbindung nicht | low | patch | Skript nutzt jetzt `<<: !file` mit `listen` je Host |
| Belege für Linux und Server fehlen | false | reject | Kein Fehler im Code; steht offen in den Implementation Notes, der Server ist Abnahme durch den Nutzer |

## Design Notes

Versuch am 2026-12-31 mit H2O 52a34761 auf macOS, ohne TLS: `error-doc` für 502 scheidet aus. PATCH und DELETE bekommen damit „method not allowed“ statt der Seite, weil H2O nur POST in GET umwandelt. Der mruby-Handler bestand mit allen vier Methoden, ließ 404 und 503 der api durch und berührte den zweiten Host nicht. Im selben Versuch hängte H2O die Adresse des Clients an ein mitgeschicktes `X-Forwarded-For` an.

```ruby
lambda do |env|
  status, headers, body = H2O.next.call(env)
  next [status, headers, body] unless status == 502
  [503, maintenance_headers, [page]]
end
```

503 statt 502, damit Suchmaschinen die Seite als vorübergehend werten. Nimmt der Socket Verbindungen an, ohne dass die api antwortet, erscheint die Seite erst nach dem Zeitlimit von H2O.

H2O baut nicht vollständig mit OpenSSL 4: Dort fehlt die ENGINE-Schnittstelle. Darum OpenSSL 3.

## Verification

**Commands:**
- `deploy/h2o/check.sh <h2o>` -- erwartet: alle Prüfungen `ok`
- `shellcheck deploy/h2o/*.sh` -- erwartet: ohne Befund

**Manual checks (if no CLI):**
- Nutzer am Server: `h2o --version` nennt den Commit und `mruby: YES`; Wartungsseite auf mehreren Adressen; andere Dienste unverändert
