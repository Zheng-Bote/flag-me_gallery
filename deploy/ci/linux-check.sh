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
  # Nur der Service, der Socket bleibt offen; den Hinweis darauf braucht hier niemand.
  systemctl stop iam.service 2>/dev/null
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

no_tcp() { # api und webauthn haben ein eigenes Netz, dort muss man nachsehen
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
expect "Sockets erreichen nur erlaubte Aufrufer" graph
chmod 0666 /run/flagme/iam.sock
sabotaged "Socket von iam für alle offen" graph
chmod 0660 /run/flagme/iam.sock

echo "== Kein macOS-Ersatz"
expect "kein Service öffnet einen TCP-Port" no_tcp
# Der Port entsteht im Netz der api selbst, nicht auf dem Rechner.
nsenter -t "$(systemctl show -p MainPID --value api.service)" -n \
  runuser -u flagme-api -- python3 -I -m http.server --directory / --bind 127.0.0.1 8099 >/dev/null 2>&1 &
for _ in $(seq 50); do [[ "$(listeners api)" != *:8099* ]] || break; sleep 0.1; done
sabotaged "offener TCP-Port eines Services" no_tcp
pkill -u flagme-api -f 'http.server --directory / --bind 127.0.0.1 8099'
wait || true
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
