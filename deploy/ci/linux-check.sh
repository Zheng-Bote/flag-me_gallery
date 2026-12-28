#!/usr/bin/env bash
# Belegt auf Linux, was macOS nicht zeigen kann (AD-9, AD-23, AD-26, AD-54).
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

request() { # <methode> <pfad>
  curl --silent --show-error --max-time 15 --unix-socket /run/flagme/api.sock -X "$1" "http://localhost$2"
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
