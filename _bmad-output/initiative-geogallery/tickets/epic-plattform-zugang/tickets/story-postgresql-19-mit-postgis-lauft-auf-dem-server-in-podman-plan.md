---
title: 'PostgreSQL 19 mit PostGIS läuft auf dem Server in Podman'
type: feature
ticket: '14'
created: '2027-01-01'
status: in-review
baseline_revision: 'e69d7f217aaf305521a741cb6c6b4eb7eef0fa46'
route: full
route_source: auto
risk: high
review: quick
review_source: pinned
lenses_ran: [quick]
review_loop_iteration: 0
context: []
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** FlagMe nutzt ein fremdverwaltetes PostgreSQL 18.2. Der Container `postgresql` aus AD-25 fehlt.

**Approach:** Image, Quadlet und Anleitung unter `deploy/postgres/podman/`; die CI betreibt genau diese Unit und spielt den Umzug von 18 durch. Der Linux-Lauf wechselt auf PostgreSQL 19.

## Boundaries & Constraints

**Always:** Kriterien und Grenzen der Story-Datei gelten, vom Nutzer am 2027-01-01 freigegeben. Zugriff aus dem Netz nur mit TLS und Passwort; Geheimnisse nur als Podman-Secret.

**Never:** H2O, GHCR, PITR, Erweiterungen in `flagme` anlegen; Zugriff von Claude auf den Server.

</frozen-after-approval>

## Code Map

- `deploy/postgres/setup.sql` -- Rollen und Schemas; unverändert, liegt auch im Image
- `deploy/ci/linux-setup.sh`, `linux-check.sh` -- PostgreSQL des Runners
- `deploy/h2o/podman/` -- Vorbild für Unit und Anleitung
- `deploy/dev/flagme` -- `setup` fragt Host, Port und CA ab, behält Passwörter und Schlüssel; unverändert

## Tasks & Acceptance

**Execution:**
- [x] `deploy/postgres/podman/Containerfile`, `pg_hba.conf`, `rowcounts.sql` -- Image mit PostGIS und PGroonga
- [x] `deploy/postgres/podman/flagme-postgres.container`, `postgres-data.volume` -- Quadlet
- [x] `deploy/postgres/podman/check.sh` -- Kriterien 1, 3, 4, 5 und der Umzug aus 6 am laufenden Dienst
- [x] `deploy/postgres/podman/README.md`, `deploy/postgres/README.md` -- Anleitung
- [x] `deploy/ci/`, `.github/workflows/` -- PostgreSQL 19 im Linux-Lauf, Job `PostgreSQL image`

**Acceptance Criteria:** siehe Story-Datei, Kriterien 1 bis 6.

## Implementation Notes

- Direkt in der Session umgesetzt, ohne Subagent.
- Auf dem Entwicklungsrechner gibt es kein Podman: Image, Unit und `check.sh` liefen noch nie. Der erste Beleg ist die CI.
- Basis ist `postgres:19.0-trixie` per Digest statt `postgis/postgis:19-3.7`, denn dort steckte noch PostGIS 3.7.0.
- Der Schlüssel der PGroonga-Paketquelle liegt im Repo, am 2027-01-01 über HTTPS von packages.groonga.org geladen; sein Fingerabdruck ist nicht unabhängig geprüft.
- `ci-v1` muss nicht verschoben werden: PostgreSQL richtet `linux-setup.sh` ein, und das läuft immer im aktuellen Stand.
- Erster CI-Lauf: Der Container hing beim ersten Start. Von sieben Varianten lief nur die ohne `NoNewPrivileges`; warum, ist nicht geklärt (Ubuntu 26.04, vermutlich AppArmor). Ersatz: keine Setuid-Programme im Image, geprüft in `check.sh`.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 4, low 5, false 2. Prüfer: OpenCode mit DeepSeek, nur lesend.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Geheimnisprüfung in `check.sh` zu schwach | medium | patch | prüft jetzt auch, dass das Passwort nur als Datei ankommt |
| Dump kann eine ältere Sicherung überschreiben | low | patch | Name mit Uhrzeit, eigener Ordner |
| Dump mit Kontodaten im Repo-Ordner | medium | patch | jetzt `~/flagme-backup` |
| Rückweg unvollständig | medium | patch | Services beenden und starten, alte Passwörter |
| Port auf allen Adressen offen | medium | patch | Hinweis steht jetzt vor dem Start; fester Wert geht nicht, die Adresse kennt nur der Server |
| Umzugstest ohne echte Konten und Passkeys | false | reject | Kriterium 6 prüft die Person am Server; Rollenpasswörter ziehen nicht mit um |
| Versionen der Erweiterungen nicht geprüft | low | patch | ab 3.7.1 und 4.1.1 |
| `replaced` grün bei Fehler von `podman inspect` | low | patch | leere Werte scheitern |
| Härtung der Unit nicht geprüft | low | patch | Benutzer, Rechte, lesendes Dateisystem |
| Linux-Lauf belegt PostgreSQL 19 nicht | low | patch | Prüfung in `linux-check.sh` |
| Pakete nicht gepinnt | false | reject | PGDG entfernt alte Stände, der Bau bräche; die Mindestversion prüft `check.sh` |

## Verification

**Commands:**
- `shellcheck deploy/ci/*.sh deploy/postgres/podman/*.sh` -- ohne Befund
- CI `PostgreSQL image` und `linux` -- alle Prüfungen `ok`

**Manual checks:** Abnahme am Server nach `deploy/postgres/podman/README.md`, Abschnitt 8.
