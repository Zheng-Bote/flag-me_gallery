---
id: 14
type: story
title: "PostgreSQL 19 mit PostGIS läuft auf dem Server in Podman"
parent: epic-plattform-zugang
after: [3]
refined: true
hitl: true
risk: high
---

# PostgreSQL 19 mit PostGIS läuft auf dem Server in Podman

## Description

Die Datenbank läuft als Container `postgresql` auf dem Server, mit PostgreSQL 19, PostGIS und PGroonga. Damit steht der erste der drei Container der Plattform, unabhängig von H2O. Eine Person führt die Anleitung auf dem Server aus und nimmt dort ab.

## Requirements

1. **Image mit Erweiterungen**
   **Given** ein Checkout des Haupt-Repos
   **When** die CI das Image baut und startet
   **Then** meldet der Server PostgreSQL 19, und in einer Wegwerf-Datenbank lassen sich PostGIS 3.7 und PGroonga anlegen und je mit einer Abfrage benutzen
   **And** der Lauf scheitert, wenn Hauptversion, Erweiterung oder Abfrage nicht stimmt

2. **Services laufen mit PostgreSQL 19**
   **Given** eine leere Datenbank unter PostgreSQL 19
   **When** der Linux-Lauf der CI startet
   **Then** sind Migrationen, SQL-Tests von iam und api und die Schutzprüfung grün
   **And** kein Teil des Laufs nutzt noch PostgreSQL 18

3. **Nur verschlüsselter Zugriff**
   **Given** der laufende Container
   **When** sich ein Client aus dem Netz verbindet
   **Then** gelingt das nur mit TLS und Passwort; ohne TLS wird jede Datenbank abgelehnt
   **And** ein Client, der das Zertifikat prüft, lehnt ein falsches ab
   **And** der Superuser kann sich aus dem Netz nicht anmelden

4. **Keine Geheimnisse im Klartext**
   **Given** die Dateien im Repo, das Image und die Unit auf dem Server
   **When** jemand sie liest
   **Then** steht dort kein Passwort und kein privater Schlüssel; der Container bekommt sie als Podman-Secret

5. **Daten überleben Neustart und neues Image**
   **Given** ein Container mit Daten
   **When** der Container durch einen mit neu gebautem Image derselben Hauptversion ersetzt oder der Server neu gestartet wird
   **Then** startet die Datenbank ohne Handgriff mit denselben Daten
   **And** ein Datenordner einer anderen Hauptversion führt zu einem Startfehler, nie zu einer leeren Datenbank

6. **Umzug von 18.2**
   **Given** die Datenbank `flagme` auf dem vorhandenen PostgreSQL 18.2
   **When** die Person der Anleitung folgt und die Services auf dem Mac auf den Container umstellt
   **Then** gelingt die Anmeldung mit dem bisherigen Passkey, und Konten, Rollen, Gruppen und Audit-Log sind vollständig
   **And** die Anleitung nennt den Rückweg, solange die alte Datenbank unverändert besteht

## Boundaries

- Must not change: Das vorhandene PostgreSQL und seine anderen Datenbanken laufen weiter; der Container nutzt einen eigenen Port.
- Must not change: Rollen und Rechte aus AD-3; die Laufzeitrollen bekommen keine zusätzlichen Rechte.
- Nicht hier: H2O (Story 11); Image in GHCR und Pinnen per Digest (Story 13); Backup mit PITR (epic-datensicherheit-betrieb); PostGIS und PGroonga in `flagme` aktivieren (das Epic, das sie braucht).

## References

- parent — _bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/epic-plattform-zugang.md, section Constraints, Done when
- architecture — _bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md, AD-3, AD-25, AD-26, AD-37, AD-54, Stack

## Notes

- Decision: 2027-01-01, Nutzer — PostgreSQL 19.0 statt 18.7, obwohl das PostGIS-Image-Projekt für den Betrieb noch 18 empfiehlt. Das nächste geplante Korrektur-Release nach dem Erscheinen einspielen.
- Decision: 2027-01-01, Nutzer — Die vorhandenen FlagMe-Daten ziehen per Dump um, statt neu zu beginnen.
- Decision: 2027-01-01, Nutzer — Die Datenbank bleibt im lokalen Netz vom Mac aus erreichbar, weil dort entwickelt wird.
- Open question: Prozessorarchitektur des Servers; die Anleitung baut das Image auf dem Server selbst, die CI prüft amd64.
- Prüfung über die Kriterien hinaus (Risiko hoch): vor dem Umstellen die Zeilenzahl jeder Tabelle in alter und neuer Datenbank vergleichen.
- Schritte der Person: Podman installieren, Image bauen, Secrets und Zertifikat anlegen, Daten umziehen, abnehmen. Die CI der Service-Repos nutzt PostgreSQL 19 erst, wenn das Tag `ci-v1` verschoben ist; das braucht eine Freigabe.
