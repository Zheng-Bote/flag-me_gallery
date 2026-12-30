#!/usr/bin/env bash
# Belegt auf Linux, was macOS nicht zeigen kann (AD-9, AD-11, AD-23, AD-26, AD-38, AD-54).
#
# Zu jedem Schutz gibt es eine Gegenprobe mit absichtlich aufgehobenem Schutz.
# Bleibt die Prüfung dabei grün, prüft sie nichts, und der Lauf scheitert.
# Aufruf nach linux-setup.sh: sudo deploy/ci/linux-check.sh
set -euo pipefail

[[ "$(id -u)" == 0 && "${GITHUB_ACTIONS:-}" == true ]] || { echo "nur als root auf einem GitHub-Runner" >&2; exit 2; }
work="$(mktemp -d)"
chmod 0755 "$work"
trap 'rm -rf "$work"' EXIT
services=(api iam webauthn)
cd / # der Arbeitsordner des Runners ist für die Service-User nicht lesbar

ok() { echo "ok      $*"; }
bad() { echo "FEHLER  $*" >&2; return 1; }

# Führt eine Prüfung in eigener Shell aus. Nicht in `if` oder `||`: Dort schaltet
# Bash `set -e` ab, und ein Fehler mitten in der Prüfung bliebe unbemerkt.
result=0
check() {
  set +e
  (set -e; "$@")
  result=$?
  set -e
}
expect() { # <text> <funktion> [<argumente>]
  local text="$1"; shift
  check "$@"
  if [[ "$result" == 0 ]]; then ok "$text"; else echo "FEHLER  $text" >&2; exit 1; fi
}
sabotaged() { # <text> <funktion> [<argumente>]
  local text="$1"; shift
  check "$@" >/dev/null 2>&1
  if [[ "$result" == 0 ]]; then
    echo "FEHLER  Gegenprobe blieb unbemerkt: $text" >&2
    exit 1
  fi
  ok "Gegenprobe bemerkt: $text"
}

request() { # <methode> <pfad> [<argumente für curl>]
  curl --silent --show-error --max-time 15 --unix-socket /run/flagme/api.sock -X "$1" "${@:3}" "http://localhost$2"
}

healthy() { # iam prüft die Datenbank alle zwei Sekunden, daher kurz warten
  local body=""
  for _ in $(seq 20); do
    body="$(request GET /health)" || true
    if jq -e '.code == "OK" and ([.data[]] | all(. == "healthy")) and (.data | keys == ["api","db","iam","webauthn"])' <<<"$body" >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.5
  done
  bad "nicht gesund: $body"
}

inactive() { [[ "$(systemctl is-active "$1.service")" == inactive ]] || bad "$1 läuft"; }

login_starts() { # api → iam → webauthn und Datenbank
  request POST /api/v1/login/start |
    jq -e '.code == "OK" and (.data.options.challenge | length > 20) and .data.options.rpId == "localhost"' >/dev/null
}

restarts_on_request() {
  # Nur die Services, die Sockets bleiben offen; den Hinweis darauf braucht hier niemand.
  # Auch die api, sonst weckt ihr Abholer für das Audit-Log iam schon vorher.
  systemctl stop api.service iam.service 2>/dev/null
  inactive iam
  healthy
  systemctl is-active --quiet iam.service
}

own_user() { # läuft als eigener User, ohne neue Rechte
  local pid
  pid="$(systemctl show -p MainPID --value "$1.service")"
  [[ "$pid" != 0 && "$(stat -c %U "/proc/$pid")" == "flagme-$1" ]] || return 1
  grep -q '^NoNewPrivs:[[:space:]]*1$' "/proc/$pid/status" || return 1
  grep -q '^CapEff:[[:space:]]*0*$' "/proc/$pid/status"
}

has_capability() { # für die Gegenprobe: eigener User, aber mit Rechten
  local pid
  pid="$(systemctl show -p MainPID --value "$1.service")"
  [[ "$pid" != 0 && "$(stat -c %U "/proc/$pid")" == "flagme-$1" ]] || return 1
  ! grep -q '^CapEff:[[:space:]]*0*$' "/proc/$pid/status"
}

files_private() { # Einstellungen und Schlüssel liest nur der eigene User
  local file owner user
  for file in /etc/flagme/*.{json,key}; do
    owner="$(stat -c %U "$file")"
    sudo -u "$owner" cat "$file" >/dev/null || return 1
    for user in flagme-api flagme-iam flagme-webauthn flagme-migrate; do
      if [[ "$user" != "$owner" ]] && sudo -u "$user" cat "$file" >/dev/null 2>&1; then
        bad "$user liest $file" || return 1
      fi
    done
  done
}

can_connect() { # <benutzer> <service>; meldet nur „kein Zugriff“ als nein
  sudo -u "$1" python3 -I -c '
import socket, sys
try:
    socket.socket(socket.AF_UNIX).connect(sys.argv[1])
except PermissionError:
    sys.exit(3)
' "/run/flagme/$2.sock"
}

graph() { # genau die erlaubten Kanten; der eigene User besitzt seinen Socket
  local from to code want
  for from in api iam webauthn migrate; do
    for to in "${services[@]}"; do
      [[ "$from" != "$to" ]] || continue
      case "$from-$to" in
        api-iam | api-webauthn | iam-webauthn) want=0 ;;
        *) want=3 ;;
      esac
      code=0
      can_connect "flagme-$from" "$to" || code=$?
      [[ "$code" == "$want" ]] || bad "$from → $to: $code statt $want" || return 1
    done
  done
}

listeners() { # <service>; offene TCP-Ports im Netz-Namespace des laufenden Service
  local pid
  pid="$(systemctl show -p MainPID --value "$1.service")"
  [[ "$pid" != 0 ]] || return 1
  nsenter -t "$pid" -n ss -Hltne
}

no_tcp() { # webauthn hat ein eigenes Netz, dort muss man nachsehen
  local service open
  [[ -n "$(ss -Hltn 'sport = :5432')" ]] || return 1 # ss sieht überhaupt etwas
  for service in "${services[@]}"; do
    open="$(listeners "$service")"
    if grep -E "uid:$(id -u "flagme-$service")( |$)" <<<"$open"; then bad "$service hat einen offenen TCP-Port"; fi
  done
}

refuses() { # <benutzer> <text> <programm> <einstellungen>
  local output
  if output="$(sudo -u "$1" timeout 10 "$3" "$4" 2>&1)"; then bad "$3 startet"; return 1; fi
  grep -qF "$2" <<<"$output" || bad "andere Meldung: $output"
}

unencrypted_refused() { # <datenbank>
  local output
  output="$(PGPASSWORD=x psql -X "host=localhost dbname=$1 user=iam_app sslmode=disable" -c 'SELECT 1' 2>&1)" && return 1
  grep -q 'pg_hba.conf rejects' <<<"$output" || bad "$output"
}

printf '\0\0\0\0\0' >"$work/empty" # leere Protobuf-Nachricht im gRPC-Rahmen
chmod 0644 "$work/empty"
grpc() { # <benutzer> <service> <methode> [<argumente für curl>]; gibt den Statuscode aus
  sudo -u "$1" curl --silent --show-error --max-time 15 --http2-prior-knowledge \
    --unix-socket "/run/flagme/$2.sock" -H 'content-type: application/grpc' -H 'te: trailers' "${@:4}" \
    --data-binary "@$work/empty" --output /dev/null --dump-header - "http://localhost/$3" |
    tr -d '\r' | sed -n 's/^grpc-status: //p'
}
answers() { # <statuscode> <argumente wie grpc>
  local got
  got="$(grpc "${@:2}")"
  [[ "$got" == "$1" ]] || bad "$2 → $4: Status '$got' statt $1"
}
start_login=flagme.iam.v1.AuthService/StartLogin
start_authentication=flagme.webauthn.v1.WebauthnService/StartAuthentication
health_check=grpc.health.v1.Health/Check
list_events=flagme.iam.v1.AuditService/ListEvents
list_accounts=flagme.iam.v1.AccountService/ListAccounts
update_account=flagme.iam.v1.AccountService/UpdateAccount

other_passwd() { # <service> <sed-ausdruck>; der Service ordnet uids danach falsch zu
  install -d -m 0755 /run/flagme-ci "/run/systemd/system/$1.service.d"
  sed -E "$2" /etc/passwd >/run/flagme-ci/passwd
  chmod 0644 /run/flagme-ci/passwd
  printf '[Service]\nBindReadOnlyPaths=/run/flagme-ci/passwd:/etc/passwd\n' >"/run/systemd/system/$1.service.d/ci.conf"
  systemctl daemon-reload
  systemctl restart "$1.service"
}
real_passwd() { # <service>
  rm "/run/systemd/system/$1.service.d/ci.conf"
  systemctl daemon-reload
  systemctl restart "$1.service"
}

no_dev_caller() { # <programm>; der Name als Metadatum fehlt in Linux-Builds
  if grep -qaF x-flagme-caller "$1"; then bad "$1 enthält den Dev-Ersatz"; fi
}

db_admin() { sudo -u postgres psql -X -q -A -t -v ON_ERROR_STOP=1 -d "dbname=flagme application_name=flagme-ci" -c "$1"; }
lock_ceremonies() { # Anmeldungen warten, bis die Sperre fällt
  db_admin 'BEGIN; LOCK TABLE iam.ceremonies; SELECT pg_sleep(60)' >/dev/null 2>&1 &
  for _ in $(seq 50); do
    [[ "$(db_admin "SELECT count(*) FROM pg_locks WHERE relation = 'iam.ceremonies'::regclass AND mode = 'AccessExclusiveLock' AND granted")" != 1 ]] || return 0
    sleep 0.1
  done
  bad "Tabelle nicht gesperrt"
}
unlock_ceremonies() {
  db_admin "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = 'flagme-ci' AND query LIKE '%pg_sleep(60)%' AND pid <> pg_backend_pid()" >/dev/null
  wait || true
}
milliseconds() { echo $(($(date +%s%N) / 1000000)); }
within() { # <von> <bis> <beginn>, alles in Millisekunden
  local took=$(($(milliseconds) - $3))
  ((took >= $1 && took <= $2)) || bad "dauerte $took ms statt $1 bis $2"
}

call_expires() { # iam meldet den Ablauf selbst, und in der Datenbank läuft nichts weiter
  local begin
  begin="$(milliseconds)"
  answers 4 flagme-api iam "$start_login" -H 'grpc-timeout: 1S'
  within 800 3000 "$begin"
  sleep 1
  [[ "$(db_admin "SELECT count(*) FROM pg_stat_activity WHERE usename = 'iam_app' AND state = 'active' AND query LIKE 'INSERT INTO iam.ceremonies%'")" == 0 ]] ||
    bad "Abfrage läuft nach dem Ablauf weiter"
}

request_expires() { # Budget der api: 5 Sekunden
  local begin
  begin="$(milliseconds)"
  request POST /api/v1/login/start | jq -e '.status == 503 and .code == "SERVICE_UNAVAILABLE"' >/dev/null
  within 4500 7000 "$begin"
}

logged_everywhere() { # <request-id>; jq scheitert auch an jeder Zeile, die kein JSON ist
  local service
  journalctl --sync
  for service in "${services[@]}"; do
    journalctl --quiet --output=cat "_SYSTEMD_UNIT=$service.service" |
      jq -en --arg id "$1" --arg service "$service" '
        [inputs | select(.requestId == $id and .service == $service and (.ts | type) == "string" and (.level | type) == "string")]
        | length > 0' >/dev/null || bad "$service: kein Eintrag mit $1"
  done
}

bootstrap() { # der Link landet nicht im öffentlichen Log
  sudo -u flagme-iam /opt/flagme/bin/flagme-iam-bootstrap /etc/flagme/iam.json ci-admin >/dev/null
}
recorded() { # <anzahl>; so viele Bootstraps stehen im Audit-Log, und in iam wartet nichts mehr
  local got=""
  for _ in $(seq 20); do
    got="$(db_admin "SELECT (SELECT count(*) FROM audit.events WHERE kind = 'bootstrap') || ' ' || (SELECT count(*) FROM iam.audit_outbox)")"
    [[ "$got" != "$1 0" ]] || return 0
    sleep 0.5
  done
  bad "im Audit-Log und wartend: $got statt $1 0"
}
waiting() { # <anzahl>; so viele Ereignisse warten in iam
  local got
  got="$(db_admin 'SELECT count(*) FROM iam.audit_outbox')"
  [[ "$got" == "$1" ]] || bad "$got Ereignisse warten statt $1"
}
bootstrap_entry() { # <beginn> <ende>, Zeit der Datenbank; der jüngste Eintrag ist der Bootstrap selbst
  [[ "$(db_admin "SELECT request_id IS NULL AND account_id = (SELECT id FROM iam.accounts WHERE user_name = 'ci-admin')
      AND occurred_at BETWEEN '$1' AND '$2' FROM audit.events WHERE kind = 'bootstrap' ORDER BY id DESC LIMIT 1")" == t ]] ||
    bad "Eintrag passt nicht zum Bootstrap"
}
warned() { # die api meldet seit ihrem letzten Start nicht übernommene Audit-Ereignisse
  local start
  start="$(systemctl show -p InvocationID --value api.service)"
  [[ -n "$start" ]] || bad "api läuft nicht" || return 1
  journalctl --sync
  journalctl --quiet --output=cat _SYSTEMD_UNIT=api.service "_SYSTEMD_INVOCATION_ID=$start" |
    jq -en '[inputs | select(.level == "WARN" and (.message | startswith("Audit-Ereignisse nicht übernommen")))] | length > 0' >/dev/null ||
    bad "keine Warnung im Log der api"
}
new_session() { # <benutzername>; Session ohne Passkey, gibt ihr Token aus
  local token
  token="$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=\n')"
  db_admin "INSERT INTO iam.sessions (account_id, token_hash)
    SELECT id, sha256(convert_to('$token', 'UTF8')) FROM iam.accounts WHERE user_name = '$1'"
  echo "$token"
}
accounts() { # <token>; Inhalt der Antwort, ihre Kopfzeilen stehen danach in $work/headers
  request GET /api/v1/accounts --dump-header "$work/headers" -H "Cookie: __Host-flagme_session=$1"
}
answered() { # <http-status> <code> <inhalt>; prüft auch, dass Kopfzeile und Envelope dieselbe ID nennen
  local id
  id="$(answer_id)"
  [[ "$id" =~ ^[0-9a-f-]{36}$ && "$(head -n 1 "$work/headers")" == "HTTP/1.1 $1 "* ]] || bad "Kopfzeilen: $(cat "$work/headers")" || return 1
  jq -e --argjson status "$1" --arg code "$2" --arg id "$id" \
    '.status == $status and .code == $code and .id == $id' <<<"$3" >/dev/null || bad "Antwort: $3"
}
answer_id() { tr -d '\r' <"$work/headers" | sed -n 's/^x-request-id: //Ip'; }
entries() { # <request-id>; Zahl der Einträge zu einer Anfrage, vorgemerkt oder schon übernommen
  db_admin "SELECT (SELECT count(*) FROM iam.audit_outbox WHERE request_id = '$1')
    + (SELECT count(*) FROM audit.events WHERE request_id = '$1')"
}
accounts_shown() { # <token>; 200 mit allen Konten, kein Eintrag im Audit-Log
  local body
  body="$(accounts "$1")"
  answered 200 OK "$body"
  jq -e '[.data[].userName] == ["ci-admin","ci-editor","ci-viewer"] and .meta.count == 3' <<<"$body" >/dev/null || bad "Konten: $body"
  [[ "$(entries "$(answer_id)")" == 0 ]] || bad "Eintrag trotz Erlaubnis"
}
one_entry() { # <benutzername> <bedingung>; zur letzten Anfrage genau ein Eintrag dieses Kontos, und er passt
  local id got=""
  id="$(answer_id)"
  for _ in $(seq 20); do
    # Alle Einträge zur Anfrage, davon passende, und was in iam noch wartet.
    got="$(db_admin "SELECT count(*) || ' ' || count(*) FILTER (WHERE $2
        AND account_id = (SELECT id FROM iam.accounts WHERE user_name = '$1')) || ' ' || (SELECT count(*) FROM iam.audit_outbox)
      FROM audit.events WHERE request_id = '$id'")"
    [[ "$got" != "1 1 0" ]] || return 0
    sleep 0.5
  done
  bad "Einträge zu $id: $got statt 1 1 0"
}
accounts_refused() { # <token> <benutzername>; 403 ohne Daten und genau ein passender Eintrag
  local body
  body="$(accounts "$1")"
  answered 403 FORBIDDEN "$body"
  jq -e '.data == null' <<<"$body" >/dev/null || bad "Daten trotz Ablehnung"
  one_entry "$2" "kind = 'action_denied' AND permission = 'user.read'"
}
accounts_need_session() { # <token>; 401, kein Eintrag im Audit-Log
  local body
  body="$(accounts "$1")"
  answered 401 UNAUTHENTICATED "$body"
  [[ "$(entries "$(answer_id)")" == 0 ]] || bad "Eintrag ohne Konto"
}
account_id() { db_admin "SELECT id FROM iam.accounts WHERE user_name = '$1'"; }
account_status() { db_admin "SELECT status FROM iam.accounts WHERE user_name = '$1'"; }
set_status() { # <token> <benutzername> <status>; wie accounts, über die api
  local id
  id="$(account_id "$2")"
  request PATCH "/api/v1/accounts/$id" --dump-header "$work/headers" -H "Cookie: __Host-flagme_session=$1" \
    -H 'Content-Type: application/json' --data "{\"status\":\"$3\"}"
}
change_refused() { # <token> <benutzername>; 403, der Editor bleibt aktiv, genau ein passender Eintrag
  local body
  body="$(set_status "$1" ci-editor locked)"
  answered 403 FORBIDDEN "$body"
  [[ "$(account_status ci-editor)" == active ]] || bad "Status trotz Ablehnung geändert"
  one_entry "$2" "kind = 'action_denied' AND permission = 'user.manage'"
}
status_changed() { # <token> <benutzername> <status>; der Admin ändert, genau ein passender Eintrag
  local body id
  body="$(set_status "$1" "$2" "$3")"
  answered 200 OK "$body"
  jq -e --arg status "$3" '.data.status == $status' <<<"$body" >/dev/null || bad "Konto: $body"
  id="$(account_id "$2")"
  one_entry ci-admin "kind = 'status_changed' AND target_account_id = '$id' AND new_value = '$3'"
}
session_works() { # <token>
  request GET /api/v1/me -H "Cookie: __Host-flagme_session=$1" | jq -e '.status == 200 and .code == "OK"' >/dev/null
}
locked_out() { # <token> <benutzername>; die Session gilt nicht mehr, und keine ist übrig
  request GET /api/v1/me -H "Cookie: __Host-flagme_session=$1" |
    jq -e '.status == 401 and .code == "UNAUTHENTICATED"' >/dev/null || bad "Session gilt noch"
  [[ "$(db_admin "SELECT count(*) FROM iam.sessions s JOIN iam.accounts a ON a.id = s.account_id WHERE a.user_name = '$2'")" == 0 ]] ||
    bad "Sessions übrig"
}
swap_roles() { # Admin und Viewer tauschen, ihre Sessions laufen weiter
  db_admin "UPDATE iam.accounts SET role = CASE role WHEN 'admin' THEN 'viewer' ELSE 'admin' END WHERE user_name IN ('ci-admin', 'ci-viewer')"
}
denied() { # <rolle> <sql>; nur fehlende Rechte zählen, kein anderer Fehler
  local output
  if output="$(sudo -u postgres psql -X -q -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -d flagme -c "SET ROLE $1; $2" 2>&1)"; then
    bad "$1 darf: $2"
    return 1
  fi
  [[ "$output" == *42501* ]] || bad "anderer Fehler: $output"
}

echo "== Socket Activation"
for service in "${services[@]}"; do expect "$service läuft vor der ersten Anfrage nicht" inactive "$service"; done
expect "erste Anfrage startet alles, alle Teile gesund" healthy
expect "Anmeldung beginnt über api, iam und webauthn" login_starts
expect "gestopptes iam startet mit der nächsten Anfrage" restarts_on_request
systemctl stop iam.socket iam.service
sabotaged "ohne Socket kein Neustart" healthy
systemctl start iam.socket
expect "danach wieder gesund" healthy

echo "== Eigene Benutzer und Dateirechte"
for service in "${services[@]}"; do expect "$service läuft als eigener User ohne Sonderrechte" own_user "$service"; done
install -d /run/systemd/system/webauthn.service.d
printf '[Service]\nCapabilityBoundingSet=CAP_NET_RAW\nAmbientCapabilities=CAP_NET_RAW\n' \
  >/run/systemd/system/webauthn.service.d/ci.conf
systemctl daemon-reload
systemctl restart webauthn.service
expect "webauthn läuft jetzt mit Sonderrecht" has_capability webauthn
sabotaged "webauthn mit Sonderrecht" own_user webauthn
rm /run/systemd/system/webauthn.service.d/ci.conf
systemctl daemon-reload
systemctl restart webauthn.service
expect "webauthn wieder ohne Sonderrechte" own_user webauthn
expect "Einstellungen und Schlüssel sind privat" files_private
chmod 0444 /etc/flagme/iam.key
sabotaged "Schlüssel von iam für alle lesbar" files_private
chmod 0400 /etc/flagme/iam.key
chmod 0444 /etc/flagme/iam-totp.key
sabotaged "Schlüssel für TOTP-Geheimnisse für alle lesbar" files_private
chmod 0400 /etc/flagme/iam-totp.key
expect "danach wieder privat" files_private
expect "Sockets erreichen nur erlaubte Aufrufer" graph
chmod 0666 /run/flagme/iam.sock
sabotaged "Socket von iam für alle offen" graph
chmod 0660 /run/flagme/iam.sock

echo "== Kein macOS-Ersatz"
expect "kein Service öffnet einen TCP-Port" no_tcp
# Der Port entsteht im Netz des Service: bei der api das des Rechners, bei webauthn ein eigenes.
for service in api webauthn; do
  nsenter -t "$(systemctl show -p MainPID --value "$service.service")" -n \
    runuser -u "flagme-$service" -- python3 -I -m http.server --directory / --bind 127.0.0.1 8099 >/dev/null 2>&1 &
  for _ in $(seq 50); do [[ "$(listeners "$service")" != *:8099* ]] || break; sleep 0.1; done
  sabotaged "offener TCP-Port von $service" no_tcp
  pkill -u "flagme-$service" -f 'http.server --directory / --bind 127.0.0.1 8099'
  wait || true
done
expect "danach wieder kein TCP-Port" no_tcp
jq '. + {dev_http_port: 8080}' /etc/flagme/api.json |
  cat >"$work/api-dev.json"
chmod 0644 "$work/api-dev.json" # enthält kein Geheimnis
expect "api kennt den Port für den Mac nicht" refuses flagme-api "unknown field \`dev_http_port\`" /opt/flagme/bin/flagme-api "$work/api-dev.json"
for service in "${services[@]}"; do
  expect "$service bindet ohne systemd keinen Socket" refuses "flagme-$service" "systemd hat keinen passenden Socket" "/opt/flagme/bin/flagme-$service" "/etc/flagme/$service.json"
done

echo "== Aufrufgraph"
# Den Socket erreicht ein fremder User sonst gar nicht; hier zählt die zweite Sperre.
chmod 0666 /run/flagme/iam.sock
expect "api ruft iam auf" answers 0 flagme-api iam "$start_login"
expect "fremder User wird abgewiesen" answers 7 flagme-migrate iam "$start_login"
expect "api holt Audit-Ereignisse bei iam ab" answers 0 flagme-api iam "$list_events"
expect "fremder User bekommt keine Audit-Ereignisse" answers 7 flagme-migrate iam "$list_events"
expect "fremder User bekommt keine Konten" answers 7 flagme-migrate iam "$list_accounts"
expect "auch die api bekommt ohne Principal keine Konten" answers 3 flagme-api iam "$list_accounts"
expect "fremder User kann keine Konten ändern" answers 7 flagme-migrate iam "$update_account"
expect "auch die api kann es ohne Principal nicht" answers 3 flagme-api iam "$update_account"
expect "fremder User wird auch mit falschem Namen abgewiesen" answers 7 flagme-migrate iam "$start_login" -H 'x-flagme-caller: api'
other_passwd iam "s/^(flagme-api:[^:]*:)[0-9]+/\\1$(id -u flagme-migrate)/"
expect "mit vertauschter uid gilt der fremde User als api" answers 0 flagme-migrate iam "$start_login"
sabotaged "iam hält den fremden User für die api" answers 7 flagme-migrate iam "$start_login"
sabotaged "dasselbe mit falschem Namen" answers 7 flagme-migrate iam "$start_login" -H 'x-flagme-caller: api'
real_passwd iam
expect "danach wieder abgewiesen" answers 7 flagme-migrate iam "$start_login"
chmod 0660 /run/flagme/iam.sock
expect "unbekannte Methode wird abgewiesen" answers 7 flagme-api iam flagme.iam.v1.AuthService/Unknown
expect "iam ruft webauthn auf" answers 0 flagme-iam webauthn "$start_authentication"
expect "api darf in webauthn keine Passkeys prüfen" answers 7 flagme-api webauthn "$start_authentication"
expect "api darf webauthn nach Health fragen" answers 0 flagme-api webauthn "$health_check"
other_passwd webauthn "s/^(flagme-api:[^:]*:)[0-9]+/\\1$(id -u flagme-iam)/; s/^(flagme-iam:[^:]*:)[0-9]+/\\1$(id -u flagme-api)/"
expect "mit vertauschten uids gilt die api als iam" answers 0 flagme-api webauthn "$start_authentication"
sabotaged "webauthn verwechselt api und iam" answers 7 flagme-api webauthn "$start_authentication"
real_passwd webauthn
expect "danach wieder abgewiesen" answers 7 flagme-api webauthn "$start_authentication"
for service in "${services[@]}"; do expect "$service enthält den Namen als Metadatum nicht" no_dev_caller "/opt/flagme/bin/flagme-$service"; done
{ cat /opt/flagme/bin/flagme-iam; printf 'x-flagme-caller'; } >"$work/flagme-iam"
sabotaged "Programm mit Dev-Ersatz" no_dev_caller "$work/flagme-iam"

echo "== Zeitlimit"
expect "alles gesund" healthy
lock_ceremonies
expect "abgelaufener Aufruf endet mit DEADLINE_EXCEEDED, auch in der Datenbank" call_expires
expect "api antwortet nach ihrem Zeitbudget mit 503" request_expires
unlock_ceremonies
sabotaged "ohne Sperre läuft der Aufruf nicht ab" call_expires
sabotaged "ohne Sperre läuft die Anfrage nicht ab" request_expires

echo "== Logs"
request_id="$(cat /proc/sys/kernel/random/uuid)"
request POST /api/v1/login/start -H "X-Request-ID: $request_id" >/dev/null
expect "api, iam und webauthn schreiben JSON mit derselben requestId" logged_everywhere "$request_id"
sabotaged "requestId einer anderen Anfrage" logged_everywhere "$(cat /proc/sys/kernel/random/uuid)"

echo "== Audit-Log"
systemctl stop api.service 2>/dev/null
begin="$(db_admin 'SELECT now()')"
expect "Bootstrap gelingt ohne laufende api" bootstrap
end="$(db_admin 'SELECT now()')"
expect "api läuft dabei nicht" inactive api
expect "das Ereignis wartet in iam" waiting 1
sabotaged "Bootstrap ohne Abholer im Audit-Log" recorded 1
expect "eine Anfrage startet die api" healthy
expect "der Bootstrap steht im Audit-Log" recorded 1
expect "mit Konto, ohne Request-ID, mit der Zeit des Bootstraps" bootstrap_entry "$begin" "$end"
sabotaged "Eintrag zu einer anderen Zeit" bootstrap_entry "$end" "$(db_admin 'SELECT now()')"

db_admin 'REVOKE INSERT ON audit.events FROM api_app'
expect "zweiter Bootstrap mit neuem Link" bootstrap
systemctl restart api.service
expect "ohne Schreibrecht beginnen Anmeldungen weiter" login_starts
sabotaged "Audit-Log nicht beschreibbar" recorded 2
expect "das Ereignis bleibt in iam" waiting 1
expect "die api warnt in ihrem Log" warned
db_admin 'GRANT INSERT ON audit.events TO api_app'
systemctl restart api.service
expect "mit Schreibrecht kommt es nach" recorded 2
sabotaged "keine Warnung, solange audit beschreibbar ist" warned

# WHERE false: PostgreSQL prüft die Rechte trotzdem, die Gegenprobe ändert aber nichts.
change="UPDATE audit.events SET kind = 'signed_in' WHERE false"
delete='DELETE FROM audit.events WHERE false'
# TRUNCATE kennt kein WHERE, deshalb zurückgerollt.
truncate='BEGIN; TRUNCATE audit.events; ROLLBACK'
read_audit='SELECT count(*) FROM audit.events'
read_iam='SELECT count(*) FROM iam.accounts'
expect "api_app kann Einträge nicht ändern" denied api_app "$change"
expect "api_app kann Einträge nicht löschen" denied api_app "$delete"
expect "api_app kann das Audit-Log nicht leeren" denied api_app "$truncate"
db_admin 'GRANT UPDATE, DELETE, TRUNCATE ON audit.events TO api_app'
sabotaged "api_app mit Recht zum Ändern" denied api_app "$change"
sabotaged "api_app mit Recht zum Löschen" denied api_app "$delete"
sabotaged "api_app mit Recht zum Leeren" denied api_app "$truncate"
expect "die Gegenproben haben nichts gelöscht" recorded 2
db_admin 'REVOKE UPDATE, DELETE, TRUNCATE ON audit.events FROM api_app'
expect "danach kann api_app wieder nicht ändern" denied api_app "$change"
expect "danach kann api_app wieder nicht löschen" denied api_app "$delete"
expect "danach kann api_app wieder nicht leeren" denied api_app "$truncate"
expect "iam_app erreicht audit nicht" denied iam_app "$read_audit"
db_admin 'GRANT USAGE ON SCHEMA audit TO iam_app; GRANT SELECT ON audit.events TO iam_app'
sabotaged "iam_app mit Zugang zu audit" denied iam_app "$read_audit"
db_admin 'REVOKE SELECT ON audit.events FROM iam_app; REVOKE USAGE ON SCHEMA audit FROM iam_app'
expect "danach erreicht iam_app audit wieder nicht" denied iam_app "$read_audit"
expect "api_app erreicht iam nicht" denied api_app "$read_iam"
db_admin 'GRANT USAGE ON SCHEMA iam TO api_app; GRANT SELECT ON iam.accounts TO api_app'
sabotaged "api_app mit Zugang zu iam" denied api_app "$read_iam"
db_admin 'REVOKE SELECT ON iam.accounts FROM api_app; REVOKE USAGE ON SCHEMA iam FROM api_app'
expect "danach erreicht api_app iam wieder nicht" denied api_app "$read_iam"

echo "== Rollen"
db_admin "INSERT INTO iam.accounts (user_name, display_name, role) VALUES ('ci-viewer', 'Viewer', 'viewer'), ('ci-editor', 'Editor', 'editor')"
admin="$(new_session ci-admin)" viewer="$(new_session ci-viewer)" editor="$(new_session ci-editor)"
expect "der Admin aus dem Bootstrap sieht die Konten" accounts_shown "$admin"
expect "ein Viewer nicht, das Audit-Log hält es fest" accounts_refused "$viewer" ci-viewer
expect "ein Editor auch nicht" accounts_refused "$editor" ci-editor
expect "ohne gültige Session ist es keine Ablehnung" accounts_need_session unbekannt
swap_roles
sabotaged "Viewer mit der Rolle Admin" accounts_refused "$viewer" ci-viewer
sabotaged "Admin mit der Rolle Viewer" accounts_shown "$admin"
expect "vertauscht gilt sofort die neue Rolle: Viewer sieht die Konten" accounts_shown "$viewer"
expect "und der Admin nicht mehr" accounts_refused "$admin" ci-admin
swap_roles
expect "danach sieht der Admin die Konten wieder" accounts_shown "$admin"
expect "und der Viewer nicht" accounts_refused "$viewer" ci-viewer

echo "== Konten ändern"
expect "ein Viewer kann kein Konto sperren, das Audit-Log hält es fest" change_refused "$viewer" ci-viewer
swap_roles
sabotaged "Viewer mit der Rolle Admin sperrt" change_refused "$viewer" ci-viewer
swap_roles
# Die Gegenprobe hat den Editor wirklich gesperrt und damit seine Session beendet.
expect "der Admin aktiviert den Editor wieder" status_changed "$admin" ci-editor active
expect "danach kann der Viewer wieder nicht sperren" change_refused "$viewer" ci-viewer
editor="$(new_session ci-editor)"
expect "die Session des Editors läuft" session_works "$editor"
sabotaged "laufende Session" locked_out "$editor" ci-editor
expect "der Admin sperrt den Editor, das Audit-Log hält es fest" status_changed "$admin" ci-editor locked
expect "seine Session endet sofort" locked_out "$editor" ci-editor
sabotaged "dieselbe Sperre noch einmal ist keine Änderung" status_changed "$admin" ci-editor locked
expect "der Admin aktiviert ihn wieder" status_changed "$admin" ci-editor active
expect "die alte Session lebt nicht wieder auf" locked_out "$editor" ci-editor
expect "der Admin selbst bleibt angemeldet" session_works "$admin"

echo "== Datenbank"
for db in flagme flagme_test; do expect "$db lehnt unverschlüsselte Verbindungen ab" unencrypted_refused "$db"; done
hba=/etc/postgresql/18/main/pg_hba.conf
cp -p "$hba" "$work/pg_hba.conf"
sed -i '/^hostnossl/d' "$hba"
systemctl reload postgresql@18-main.service
sleep 1
sabotaged "Datenbank nimmt unverschlüsselte Verbindungen an" unencrypted_refused flagme
cat "$work/pg_hba.conf" >"$hba"
systemctl reload postgresql@18-main.service
sleep 1
expect "flagme lehnt sie wieder ab" unencrypted_refused flagme
expect "zum Schluss alles gesund" healthy
