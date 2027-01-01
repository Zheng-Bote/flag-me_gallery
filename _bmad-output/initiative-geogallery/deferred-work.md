# Zurückgestellte Arbeit

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-tracer-browser-erreicht-uber-api-und-iam-die-datenbank-plan.md`
  summary: Request-ID als gRPC-Metadatum weitergeben und in jede Logzeile schreiben (Story 4).
  evidence: `service_core::health::check` hat keinen Parameter dafür; die Konvention verlangt es.
  status: erledigt mit Story 4 (`service-core` 0.3.0)

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-tracer-browser-erreicht-uber-api-und-iam-die-datenbank-plan.md`
  summary: Kopien der Verträge in `web` und `service-core` automatisch mit dem Git-Tag vergleichen (Story 3, CI).
  evidence: Beide Kopien sind heute gleich, eine Abweichung fiele aber nicht auf.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-tracer-browser-erreicht-uber-api-und-iam-die-datenbank-plan.md`
  summary: `AGENTS.md` um Build- und Testbefehle ergänzen und „Noch kein Code“ streichen.
  evidence: Der Eintrag war als TODO nach Story 1 vorgemerkt.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-erster-admin-richtet-seinen-passkey-ein-und-meldet-sich-an-plan.md`
  summary: Deadlines nach AD-11 weitergeben, gestaffelt statt überall 10 Sekunden, und als `DEADLINE_EXCEEDED` melden (Story 4).
  evidence: `uds_channel` setzt nur eine feste Obergrenze; api und iam warten gleich lang, die api kann also vor iam aufgeben.
  status: erledigt mit Story 4 (`service-core` 0.3.0)

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-erster-admin-richtet-seinen-passkey-ein-und-meldet-sich-an-plan.md`
  summary: Request-ID auch an iam und webauthn weitergeben, damit sich abgewiesene Anmeldungen im Log zuordnen lassen (Story 4).
  evidence: Den Grund einer Abweisung nennt nur das Log von webauthn, dort fehlt die ID.
  status: erledigt mit Story 4 (`service-core` 0.3.0)

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-ci-baut-jedes-repo-und-pruft-den-linux-schutz-plan.md`
  summary: Mit dem ersten FlatBuffers-Schema `flatc --conform` gegen den letzten Tag in `deploy/ci/contracts.sh` einrichten (AD-34).
  evidence: Entscheidung des Nutzers vom 2026-12-28. Bis dahin scheitert CI, sobald `contracts/fbs` existiert. Der Vergleich der Vertragskopien in `web` und `service-core` aus dem älteren Eintrag ist mit dieser Story erledigt.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-services-nehmen-nur-aufrufe-aus-dem-erlaubten-graphen-an-plan.md`
  summary: OTel-Export aller Services an den lokalen Collector einbauen (Teil von Story 4).
  evidence: Entscheidung des Nutzers vom 2026-12-28; es gibt noch keinen Collector. webauthn hat unter systemd kein Netz (`PrivateNetwork`), der Collector braucht dort einen Unix-Socket; die api hat seit Story 5 Netz für die Datenbank.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-audit-log-halt-anmeldungen-und-kontoereignisse-fest-plan.md`
  summary: Aufbewahrungsfrist für das Audit-Log festlegen und Löschlauf mit eigenem Recht bauen.
  evidence: Entscheidung des Nutzers vom 2026-12-29; Einträge bleiben vorerst unbegrenzt, `api_app` darf nicht löschen.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-audit-log-halt-anmeldungen-und-kontoereignisse-fest-plan.md`
  summary: Outbox-Übergabe (Vormerken, Abholen, Quittieren) nach `service-core` ziehen, mit Zeitlimit aus der Konfiguration, sobald catalog die zweite Outbox baut; oder AD-36 für das Audit-Log anpassen.
  evidence: AD-36 nennt `service-core` als einzige Quelle für das Outbox-Relay, AD-11 verlangt dafür einen Standardwert aus der Konfiguration. Heute liegt beides in api und iam, das Limit fest bei 5 Sekunden.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-audit-log-halt-anmeldungen-und-kontoereignisse-fest-plan.md`
  summary: `deploy/ci/contracts.sh` soll mit dem letzten Tag vor der eigenen Version vergleichen, nicht mit dem neuesten.
  evidence: Neue Vertrags-Tags werden vor dem Pull Request gepusht. `git tag --sort=-v:refname | head -n 1` liefert dann das eigene Tag, und `buf breaking` bemerkt keinen Bruch.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-rollen-bestimmen-was-ein-konto-tun-darf-plan.md`
  summary: Rate Limit (Story 10) auch für abgewiesene Aktionen, damit ein angemeldetes Konto das Audit-Log nicht beliebig füllen kann.
  evidence: Jede Ablehnung ist ein eigener Eintrag, und Einträge bleiben vorerst unbegrenzt.
  status: erledigt mit Story 10 (`flagme-api` 0.9.0)

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-admin-verwaltet-konten-rollen-und-gruppen-in-der-oberflache-plan.md`
  summary: Gruppen umbenennen und löschen sowie Benutzer- und Anzeigenamen ändern.
  evidence: Story 7 schließt beides aus. Ein Tippfehler in einem Namen lässt sich bis dahin nur in der Datenbank beheben.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-admin-verwaltet-konten-rollen-und-gruppen-in-der-oberflache-plan.md`
  summary: Abruf der Audit-Ereignisse mit Cursor (`after_id` in `ListEventsRequest`), damit unbekannte Ereignisse bekannte nicht aufhalten.
  evidence: `ListEvents` liefert immer die 100 ältesten, und die api quittiert Unbekanntes nicht. Stehen 100 unbekannte vorn, wartet alles dahinter, bis die api aktualisiert ist. Bis dahin die api immer vor iam aktualisieren.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-mitglieder-richten-totp-ein-und-melden-sich-damit-an-plan.md`
  summary: Schlüsselwechsel für `iam-key`, mit dem alten und dem neuen Schlüssel nebeneinander und neu verschlüsselten Zeilen.
  evidence: Story 8 schließt ihn aus. `key_id` steht schon in jeder Zeile von `iam.totp`, iam kennt aber nur einen Schlüssel; ein ausgetauschter macht alle eingerichteten TOTP unbrauchbar.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-mitglieder-richten-totp-ein-und-melden-sich-damit-an-plan.md`
  summary: Rate Limit je IP (Story 10) auch für `/api/v1/login/totp`.
  evidence: Die Bremse zählt je Konto. Wer einen Benutzernamen kennt, kann dessen Anmeldung mit TOTP mit falschen Codes dauerhaft bremsen; der Passkey bleibt frei.
  status: erledigt mit Story 10 (`flagme-api` 0.9.0); je IP höchstens 30 Schritte pro Minute. Die Bremse je Konto lässt sich damit weiter auslösen, nur langsamer.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-mitglieder-richten-totp-ein-und-melden-sich-damit-an-plan.md`
  summary: Antwortzeit abgewiesener Anmeldungen mit TOTP angleichen, zusammen mit dem Rate Limit (Story 10).
  evidence: Nur bei aktivem, ungebremstem TOTP schreibt ein Fehlversuch in die Datenbank; das Festschreiben dauert messbar länger als bei unbekannten Namen. Aus dem Code geschlossen, nicht gemessen. Schreiben auch für unbekannte Namen gäbe Fremden einen Weg, die Datenbank zu belasten; infrage kommt eine feste Mindestdauer.
  status: erledigt mit Story 10 (`flagme-api` 0.9.0), mindestens 500 ms

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-admin-setzt-verlorene-faktoren-zuruck-plan.md`
  summary: Weg für den Fall, dass der einzige Admin alle Faktoren verliert.
  evidence: Eigene Faktoren setzt niemand zurück, und der Bootstrap stellt keinen Link aus, solange iam den alten Passkey kennt. Heute hilft nur ein Eingriff in der Datenbank oder vorher ein zweiter Admin.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-api-setzt-csrf-schutz-und-rate-limit-durch-plan.md`
  summary: H2O muss die Adresse des Clients an `X-Forwarded-For` anhängen, und ein Test muss das am laufenden H2O belegen (Story 13).
  evidence: Die api zählt nur den letzten Eintrag. Fehlt er, teilen alle Clients ein Kontingent, und einer kann alle aussperren; reicht H2O nur den Wert des Clients durch, wählt jeder seine Adresse selbst. Dass H2O von sich aus anhängt, ist in der Doku nicht nachgeprüft. Nachtrag Story 11: H2O 52a34761 hängt die Adresse an; `deploy/h2o/check.sh` belegt es mit einer Ersatz-api. Offen bleibt der Beleg am H2O des Servers.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-h2o-zeigt-bei-ausfall-der-api-die-wartungsseite-plan.md`
  summary: Die Wartungsseite muss auch die Adressen abdecken, die H2O ohne die api ausliefert, sobald es den Angular-Build selbst bereitstellt (Story 13).
  evidence: R7 verlangt sie für jede Adresse. `deploy/h2o/maintenance.rb` erkennt den Ausfall nur an der 502 des Proxys; statische Dateien lösen keine aus. Die CSP der Anwendung darf die eigene CSP der Seite nicht ersetzen.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-h2o-zeigt-bei-ausfall-der-api-die-wartungsseite-plan.md`
  summary: `deploy/h2o/check.sh` in der CI mit dem H2O aus dem Container ausführen (Story 13).
  evidence: Die CI baut kein H2O; das Skript läuft bis dahin nur von Hand, und eine kaputte Konfiguration fiele nicht auf.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-h2o-zeigt-bei-ausfall-der-api-die-wartungsseite-plan.md`
  summary: Uploads (epic-import-pipeline) brauchen in `deploy/h2o/flagme.yaml` einen eigenen Pfad ohne den mruby-Handler.
  evidence: AD-46 verlangt Uploads als Stream. `H2O.next` liest den ganzen Inhalt in den Speicher, darum weist der Handler mehr als 1 MiB ab. Die Wartungsseite braucht dort einen anderen Weg.

- source_plan: `_bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/tickets/story-postgresql-19-mit-postgis-lauft-auf-dem-server-in-podman-plan.md`
  summary: Beim Servertest von H2O (Story 11) prüfen, ob `NoNewPrivileges=true` in `deploy/h2o/podman/h2o-edge.container` die Verbindung zum Socket der api oder den Schlüsselprozess blockiert.
  evidence: PostgreSQL hing mit derselben Option auf Ubuntu 26.04 an jeder Verbindung über einen Unix-Socket. H2O nutzt ebenfalls Unix-Sockets, lief in Podman aber noch nie.
