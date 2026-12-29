---
title: 'Services nehmen nur Aufrufe aus dem erlaubten Graphen an'
type: feature
ticket: '4'
created: '2026-12-28'
status: built
baseline_revision: '589679fa16246d9ffe86dd1131b80a0297ff8b3e'
route: full
route_source: auto
risk: medium
review: quick
review_source: pinned
lenses_ran: [quick]
review_loop_iteration: 0
context:
  - '{project-root}/_bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Wer einen Socket öffnen darf, darf heute jede Methode aufrufen: Die api könnte webauthn direkt Passkeys prüfen lassen. Zeitlimits enden überall gleich, und eine Anfrage lässt sich nicht über die Services verfolgen.

**Approach:** `service-core` bekommt eine Server- und eine Client-Schicht, die jeder Service nutzt. Sie erkennt den Aufrufer am Unix-User, prüft ihn gegen `access.yaml` und reicht Restzeit und Request-ID weiter. Alle Services schreiben JSON-Logs.

## Boundaries & Constraints

**Always:** Abgewiesen wird, was nicht ausdrücklich erlaubt ist, auch bei unbekannter uid oder Methode. Die Identität kommt unter Linux nur aus `SO_PEERCRED`, nie aus Metadaten. Der Dev-Ersatz (Service-Name als Metadatum) wird nur für macOS übersetzt. Logs enthalten nur IDs, Codes und Zähler (AD-44). Zeitablauf heißt auf beiden Seiten `DEADLINE_EXCEEDED`. Antworten nach außen bleiben unverändert.

**Never:** Rollen und Berechtigungen (Story 6), Audit (Story 5), Rate Limit, neue Aufrufkanten, brechende Vertragsänderungen, Wiederholungen von Aufrufen.

**Decisions (Nutzer, 2026-12-28):**
- OTel: nur Logs; der Export kommt mit dem Epic, das den Collector bringt.
- `tonic-types` (MIT) kommt für `google.rpc.ErrorInfo` dazu.
- Zeitbudget je Anfrage 5 Sekunden, `/health` 2 Sekunden.
- OpenCode darf für diese Story die Branches `feat/call-graph` und die Tags `contracts-v0.3.0` (Haupt-Repo) und `v0.3.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Erlaubter Aufruf | api ruft `iam/StartLogin` | Antwort wie bisher | – |
| Fremder User am Socket | anderer Unix-User ruft iam | – | `PERMISSION_DENIED`, Handler läuft nicht |
| Falsche Methode | api ruft `webauthn/StartAuthentication` | – | `PERMISSION_DENIED`; Health bleibt erlaubt |
| Gefälschter Name | Linux, Metadatum nennt `api` | Metadatum ohne Wirkung | `PERMISSION_DENIED` |
| Principal von anderem Aufrufer als api | Prüffunktion in `service-core` | – | `PERMISSION_DENIED` |
| Zeit abgelaufen | `grpc-timeout` kürzer als die Arbeit | – | `DEADLINE_EXCEEDED`; api antwortet 503 |
| Kette | api → iam → webauthn | jeder Aufruf erhält die Restzeit, die Datenbank höchstens diese | – |
| Ohne Zeitangabe | Aufruf ohne `grpc-timeout` | Standardwert gilt | – |
| Fachliche Ablehnung | Link ungültig | Grund in `ErrorInfo.reason`, api bildet ihn auf den bisherigen Code ab | unbekannter Grund: 500 |
| Log | Anmeldung über alle drei Services | JSON mit `ts`, `level`, `service`, gleicher `requestId` | – |

</frozen-after-approval>

## Code Map

- `contracts/proto/flagme/*/v1/access.yaml` -- vollständig, Test vorhanden; der Crate gibt sie bisher nicht heraus
- `contracts/rust/src/lib.rs` -- `ApiCode`; hierher Zugriffslisten und Zuordnung Grund → Code
- `libs/service-core/src/health.rs` -- `uds_channel` (fest 10 s, setzt kein `grpc-timeout`) und `check`; wird zur Client-Schicht
- tonic 0.14.11 -- Server legt `UdsConnectInfo.peer_cred` in die Extensions; erzwingt `grpc-timeout`, meldet Ablauf aber als `CANCELLED`, deshalb eigene Schicht
- `services/api/src/{request_id,auth,health}.rs` -- Request-ID nur im Envelope; `failure()` rät den Grund aus dem Statuscode
- `services/iam/src/auth.rs` -- viele Abfragen direkt am Pool; `is_outage` kennt `DeadlineExceeded`
- `services/*/src/main.rs` -- gleiche Textlogs, dreimal kopiert
- `deploy/ci/linux-check.sh` -- `expect`/`sabotaged`; `curl --http2-prior-knowledge --unix-socket` reicht als gRPC-Client
- Nicht anfassen: `openapi/api.yaml`, Web, Datenbankschema, Socket-Rechte aus Story 3

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` 0.3.0 -- Enum `ErrorReason` in `flagme.common.v1`, Zuordnung zum Envelope-Code mit Vollständigkeitstest, Zugriffslisten im Crate
- [x] `libs/service-core` 0.3.0 -- `caller` (uid → Service über die User `flagme-<name>`), `server` und `client` (Zugriff, Restzeit, Request-ID), `logging`, `db` (Transaktion mit `statement_timeout`)
- [x] `services/webauthn`, `services/iam`, `services/api` -- Schichten nutzen, eigene Kopien entfernen; iam-Abfragen über die neue Transaktion; api setzt das Zeitbudget
- [x] `deploy/ci/linux-check.sh` -- fremder User, falsche Methode, gefälschter Name, abgelaufene Zeit, gleiche `requestId` in allen Logs, je mit Gegenprobe
- [x] `deploy/dev/`, READMEs, `deferred-work.md` -- nachziehen

**Acceptance Criteria:**
- Given ein Aufruf an iam von einem anderen User als api, when er auf dem Linux-Runner ankommt, then endet er mit `PERMISSION_DENIED`, auch mit gefälschtem Namen.
- Given eine Anmeldung über die api, when man das Journal liest, then tragen die Einträge von api, iam und webauthn dieselbe `requestId`.
- Given der Dev-Start auf macOS, when der Ablauf in Chrome läuft, then besteht er wie bisher.

## Implementation Notes

- Eigene Repos, je Branch `feat/call-graph` (lokal angelegt). Ausgangsstände: `libs/service-core` 8fb809a, `services/api` ab0f2de, `services/iam` a2393cd, `services/webauthn` af4849e; `web` bleibt unberührt.
- Die Tags `contracts-v0.3.0` und `v0.3.0` gibt es noch nicht. Bis zum Push lokal gegen die Arbeitsstände bauen, ohne dass lokale Pfade in einem Manifest oder Lockfile bleiben. Nichts pushen, taggen oder committen; Lockfiles, die die neuen Tags brauchen, als offen melden.

## Plan Change Log

## Review Triage Log

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Transaktion mit mehreren Anweisungen läuft über die Restzeit hinaus | medium | patch | `statement_timeout` gilt je Anweisung und wird nur einmal gemessen; `finish_setup` und `finish_login` haben mehrere. Die Matrix verlangt höchstens die Restzeit |
| Client-Zeitlimit endet bei den Headern, `health::check` ohne Gesamtgrenze | medium | patch | tonics `GrpcTimeout` umfasst ebenso nur die Antwort-Future; die frühere Grenze um den ganzen Aufruf fiel weg. Übrige Aufrufe deckt die Grenze in api und die Server-Schicht ab |
| Budget der api bricht die Anfrage nicht ab | medium | patch | `context::scope` setzt nur die Vorgabe; der Body wird innerhalb von `next.run` ohne Grenze gelesen |
| Abgebrochene Anfrage fehlt im Log der api | medium | patch | Eintrag erst nach `next.run`; `CallLog` in `service-core` schreibt dagegen beim Verwerfen |
| Startfehler schreiben freien Text ins Log | low | patch (nur README) | Pfad und Lesefehler der Einstellungen, keine Nutzerdaten und keine Geheimnisse; der Betreiber braucht sie. Falsch ist nur der Satz im README |
| Gegenproben bestehen auch, wenn der Service nicht antwortet | medium | patch | `sabotaged` nimmt jeden Fehler an, `answers 7` scheitert auch bei leerem Status |

## Design Notes

- Restzeit und Request-ID liegen in einer `tokio::task_local`, damit Handler sie nicht durchreichen müssen und kein Aufruf sie vergisst.
- uid-Zuordnung liest `/etc/passwd` beim Start: keine neue Abhängigkeit, kein `unsafe`. Fehlt ein erlaubter Aufrufer, startet der Service nicht.

## Verification

**Commands:**
- `cargo test`, `clippy`, `cargo deny` je Repo -- erwartet: grün
- `deploy/dev/flagme test-db` und `e2e` -- erwartet: grün
- CI aller Pull Requests, Linux-Lauf mit den neuen Prüfungen -- erwartet: grün
