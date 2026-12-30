---
title: 'api setzt CSRF-Schutz und Rate Limit durch'
type: feature
ticket: '10'
created: '2026-12-30'
status: built
baseline_revision: 'fe702fc3c9ebd3865c406b159d99ecd1ed16b800'
route: full
route_source: auto
risk: high
review: quick
review_source: pinned
lenses_ran: [quick]
review_loop_iteration: 0
context:
  - '{project-root}/_bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Vor fremden Seiten schützen bisher nur `SameSite=Strict` und die Pflicht zu JSON; `login/start` und `logout` verlangen nicht einmal das. Und niemand begrenzt, wie viele Anfragen eine Adresse oder ein Konto stellt.

**Approach:** Die api verlangt für jeden zustandsändernden Request ein CSRF-Token, das die Weboberfläche automatisch holt und mitschickt, und begrenzt Anfragen je IP und je Session mit 429.

## Boundaries & Constraints

**Always:** Beide Prüfungen laufen in der api vor jedem Aufruf an iam (AD-10, AD-47). Das Token gilt für alle Methoden außer GET und HEAD, auch vor der Anmeldung. Alle Cookies tragen `Secure`, `HttpOnly`, `SameSite=Strict`; darum bekommt der Browser das Token als JSON, nicht aus einem lesbaren Cookie. Tokens werden konstantzeitig verglichen und stehen in keinem Log, IP-Adressen ebenso wenig (AD-44). Abgewiesene Anfragen antworten im Envelope mit `id` = `X-Request-ID` (AD-29). Der Speicher des Limits ist fest begrenzt, egal wie viele Adressen anfragen. Vertrag nur additiv (AD-28).

**Never:** CSP, TLS und H2O-Konfiguration (Story 13); neue Abhängigkeiten, Services oder Aufrufkanten; Zähler in der Datenbank; Limits für Uploads oder Bilder; Desktop-Client (AD-49); Änderungen an der TOTP-Bremse je Konto.

**Decisions (Nutzer, 2026-12-30):**
- Limits: je IP 10 pro Sekunde, 200 auf einmal; je Session 5 pro Sekunde, 100 auf einmal; Anmelden und Einrichten zusammen je IP 30 pro Minute, 30 auf einmal. Eine Antwort `FORBIDDEN` zählt je Session zehnfach.
- Jede abgewiesene Anmeldung mit TOTP dauert mindestens 500 ms.
- Der Plan bleibt ungeteilt.
- OpenCode darf für diese Story den Branch `feat/csrf-rate-limit` (alle sechs Repos) und die Tags `contracts-v0.9.0` (Haupt-Repo) und `v0.9.0` (`flagme-service-core`) ohne einzelne Rückfrage pushen. `main`, Merges und Pull Requests brauchen weiter eine Freigabe.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Token holen | `GET /api/v1/csrf`, kein oder unlesbares Cookie | 200 mit Token, neues Cookie | – |
| Token erneut holen | gültiges Cookie | 200 mit demselben Token | – |
| Token passt | POST/PATCH mit Cookie und gleichem Header | wie bisher | – |
| Token fehlt oder falsch | Header oder Cookie fehlt, ist doppelt oder verschieden | iam nicht aufgerufen, nichts geändert | 403 `CSRF_TOKEN_INVALID` |
| Token im Browser veraltet | Cookie ersetzt oder gelöscht | Oberfläche holt ein neues und wiederholt genau einmal | danach Fehler wie bisher |
| Schwall | mehr Anfragen als erlaubt, je IP oder je Session | iam nicht aufgerufen | 429 `RATE_LIMITED` mit `Retry-After` |
| Nach der Wartezeit | `Retry-After` abgelaufen | wieder erlaubt | – |
| Gefälschte Adresse | Client schickt eigenes `X-Forwarded-For` | es zählt nur der letzte, von H2O angehängte Eintrag | – |
| Adresse fehlt | kein oder unlesbares `X-Forwarded-For` | alle solchen Anfragen teilen ein Kontingent | – |
| IPv6 | Adressen im selben /64 | ein gemeinsames Kontingent | – |
| Viele Ablehnungen | Konto ohne Berechtigung fragt wiederholt | nach 10 Ablehnungen auf einmal 429, kein weiterer Audit-Eintrag | – |
| TOTP abgewiesen | unbekannter Name, falscher Code oder gebremst | gleiche Antwort, frühestens nach 500 ms | 401 `LOGIN_FAILED` |

</frozen-after-approval>

## Code Map

- `services/api/src/lib.rs` -- `router`: Schichten; `request_id::assign` bleibt außen, damit ID, Log und Zeitbudget auch für Abweisungen gelten. `AppState` wird je Test gebaut, das Limit gehört hinein
- `services/api/src/{auth,cookie,envelope}.rs` -- `Failure::respond` (neue Varianten), `cookie::session_token` und `build` als Muster; `request_id.rs` erfüllt `X-Request-ID` = Envelope-`id` schon, samt Test in `tests/http.rs`
- `services/api/src/main.rs` -- derselbe Router bedient Unix-Socket und den Dev-Port auf macOS
- `services/api/tests/auth.rs` -- `Api::send`, `post`, `with_cookie`, `send_json`: Token dort zentral ergänzen; `calls()` zeigt, ob iam gerufen wurde. `tests/http.rs` -- `POST /health` erwartet 405
- `contracts/openapi/api.yaml`, `contracts/rust/src/lib.rs` -- `Code`-Enum gleich `ApiCode::ALL` (17). Kopie in `web/contracts/`, daraus `npm run gen:api`; `web/src/app/api/envelope.ts` zählt Codes auf
- `web/src/app/app.config.ts` -- `provideHttpClient`; `auth.service.ts` (`postJson`, `outcomeForFailedRequest`) und `accounts.service.ts` senden alles
- `web/e2e/passkey.mjs` -- prüft Session-Cookie und `document.cookie === ''`; alle Tabs teilen eine Adresse
- `deploy/ci/linux-check.sh` -- `request`, `set_status`, `request_expires`, `login/start`: senden ohne Token und ohne Adresse; Muster `expect` und `sabotaged`
- `deploy/ci/same-versions.sh` -- verlangt in allen Rust-Repos denselben Stand, darum auch iam und webauthn heben

## Tasks & Acceptance

**Execution:**
- [x] `contracts/` 0.9.0 -- `GET /api/v1/csrf`, Header `X-CSRF-Token`, Codes `CSRF_TOKEN_INVALID` und `RATE_LIMITED`, 403 und 429 an den Endpunkten
- [x] `libs/service-core`, `services/webauthn`, `services/iam` 0.9.0 -- nur heben
- [x] `services/api/src/csrf.rs` -- Endpunkt, Cookie `__Host-flagme_csrf`, Prüfung
- [x] `services/api/src/rate_limit.rs` -- Adresse bestimmen, Kontingente, `Retry-After`; Uhr im Test steuerbar
- [x] `services/api/src/totp.rs` -- Mindestdauer abgewiesener Anmeldungen
- [x] `services/api/tests/` -- jede Zeile der Matrix; jede zustandsändernde Route ohne Token abgewiesen; jedes `Set-Cookie` mit allen drei Merkmalen
- [x] `web/` -- Vertragskopie, Typen, Codes; Interceptor nur für eigene Adressen; verständlicher Text bei 429; Tests
- [x] `web/e2e/passkey.mjs` -- Merkmale beider Cookies; direkter POST ohne Token bekommt 403
- [x] `deploy/ci/linux-check.sh` -- Helfer schicken ein Token; POST ohne Token 403, Schwall 429 mit eigener Adresse, Cookie-Merkmale; je mit Gegenprobe
- [x] `architecture-geogallery.md` (AD-47), `deferred-work.md`, READMEs -- nachziehen; für Story 13 festhalten, dass H2O `X-Forwarded-For` anhängen muss

**Acceptance Criteria:**
- Given die laufende Plattform, when der ganze e2e-Ablauf im Browser läuft, then gelingt er ohne sichtbare Änderung und ohne 429.
- Given ein laufender Service, when der Linux-Check läuft, then meldet er für jedes Cookie `Secure`, `HttpOnly` und `SameSite=Strict` und scheitert, wenn eines fehlt.
- Given ein Client hat sein Kontingent verbraucht, when ein anderer von anderer Adresse anfragt, then wird dieser normal bedient.

## Implementation Notes

- Eigene Repos, je Branch `feat/csrf-rate-limit` (schon angelegt). Ausgangsstände: Haupt-Repo fe702fc3c9ebd3865c406b159d99ecd1ed16b800, `libs/service-core` 6917a3a3dd8440472f357a7ae6c764cf526b0634, `services/api` 8d7f7a87ad0e9fed1f968b3c261eb4df4054134d, `services/iam` defde59565e45e6b67e2e0dd4a96a5c1a1718eff, `services/webauthn` af39ebe52f0fa8368d16652332a8437063e1afa2, `web` 655828e107bff82cdc3ece23bc9acc125567985c.
- Nichts committen, nichts pushen, keine Tags anlegen. Bis die Tags `contracts-v0.9.0` und `v0.9.0` existieren, lokal gegen die Arbeitsstände bauen; keine lokalen Pfade in Manifesten oder Lockfiles.
- `.dev/config` nicht lesen oder ändern; SQL-Tests und e2e nur gegen `flagme_test` über `deploy/dev/flagme`. `linux-check.sh` läuft nur in der CI.

## Plan Change Log

## Review Triage Log

Durchgang 1: medium 8, low 5, false 1. Prüfer: `quick`, dazu `agy-review` für den sicherheitskritischen Teil.

| Befund | Urteil | Weg | Beleg |
|---|---|---|---|
| Kaputtes Byte vorn in `X-Forwarded-For` macht die angehängte Adresse unlesbar (`quick`) | medium | patch | `client()` ruft `to_str()` auf dem ganzen Wert auf, erst danach `rsplit(',')`; so zweites Kontingent und Zugriff auf den gemeinsamen Topf |
| dasselbe (`agy-review`) | medium | patch | wie oben |
| Gleichzeitige `FORBIDDEN` zählen erst nach der Antwort zehnfach (`quick`) | medium | patch | `admit` nimmt 1, `charge` folgt nach `next.run`; bis zu 100 Einträge statt 10 |
| dasselbe (`agy-review`) | medium | patch | wie oben |
| Abgebrochene Anfrage zählt nur einfach (`quick`) | medium | patch | Bei Abbruch oder Zeitablauf wird `check` verworfen, `charge` läuft nie; gleiche Ursache: erst nehmen, dann nachbuchen |
| `Retry-After` nennt nur das erste leere Kontingent (`quick`) | medium | patch | `admit` bricht mit `?` beim ersten ab; Matrixzeile „Nach der Wartezeit“ verletzt |
| Abgewiesene Anfragen verbrauchen das Kontingent der IP (`quick`) | medium | patch | `ip.take` bucht vor `login` und `session`; bremst andere am selben Anschluss |
| dasselbe (`agy-review`) | low | patch | wie oben |
| Fremde Seite verbraucht das Kontingent zum Anmelden (`agy-review`) | medium | patch | `signs_in` prüft nur den Pfad und läuft vor `csrf::check`; 30 Bilder oder POSTs ohne Token genügen |
| Linux-Check prüft kein ungleiches Token (`agy-review`) | low | patch | `change_without_token` schickt weder Cookie noch Header; ein zweiter Aufruf genügt |
| Linux-Check sieht das Session-Cookie nur beim Löschen (`agy-review`) | low | reject | Stimmt, aber `cookie::build` baut beide; das Setzen prüfen `tests/auth.rs` und e2e. Eine Anmeldung auf Linux bräuchte einen Passkey |
| Zweite Kopfzeile `Cookie` mit kaputtem Byte wird übersprungen (`agy-review`) | low | reject | Kein Weg an der Prüfung vorbei: Das Token muss weiter passen, und Limit und Anmeldung lesen dasselbe Cookie |
| Überlauf nahe `u64::MAX` (`agy-review`) | false | reject | Die Uhr zählt ab dem Start des Prozesses; erreichbar nach rund 584 Jahren |
| Zufällige Kollision lässt den Linux-Check scheitern (`agy-review`) | low | reject | Rund 1 von 700 Läufen; ein Neustart des Laufs genügt |

## Design Notes

- Token = Zufallswert im Cookie; der Header muss gleich sein. Eine fremde Seite kann die Antwort von `/api/v1/csrf` nicht lesen (kein CORS), und `__Host-` verhindert, dass eine Subdomain das Cookie setzt. Bindung an die Session ist damit unnötig, und der Schutz gilt auch für die Anmeldung.
- Limit: feste Tabelle mit zufällig gestreuten Plätzen je Art statt wachsender Map; stoßen zwei Schlüssel zusammen, teilen sie ein Kontingent. Ein Neustart der api setzt die Zähler zurück.
- Zuerst zählt die IP, dann die Session: Erfundene Session-Cookies umgehen das Limit der IP nicht.
- H2O hängt `X-Forwarded-For` nach meinem Stand von selbst an; in der Doku nicht nachgeprüft, Beleg liefert Story 13.

## Verification

**Commands:**
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo deny check` je Rust-Repo -- erwartet: ohne Fehler
- `npm test -- --watch=false`, `npm run build` in `web` -- erwartet: grün
- `deploy/dev/flagme test-db` und `deploy/dev/flagme e2e` -- erwartet: grün
- Linux-Lauf der CI -- erwartet: grün, mit den neuen Prüfungen
