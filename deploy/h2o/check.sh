#!/usr/bin/env bash
# Prüft die Konfiguration in diesem Ordner an einem echten H2O mit Ersatz-api.
# Aufruf: deploy/h2o/check.sh <h2o>; braucht curl und python3.
# Ist H2O nicht installiert, H2O_ROOT auf einen Ordner mit share/h2o setzen.
# shellcheck disable=SC2329 # verify ruft Prüfungen über ihren Namen auf
set -euo pipefail

[[ $# == 1 && -x "$1" ]] || { echo "Aufruf: $0 <h2o>" >&2; exit 2; }
[[ "$(id -u)" != 0 ]] || { echo "nicht als root ausführen" >&2; exit 2; }
h2o="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
here="$(cd "$(dirname "$0")" && pwd)"

# Kurzer Pfad: Unix-Sockets erlauben auf macOS nur 104 Zeichen.
work="$(mktemp -d /tmp/flagme-h2o.XXXXXX)"
h2o_pid=""
api_pid=""
stop() { # <pid>
  [[ -n "$1" ]] || return 0
  kill "$1" 2>/dev/null || true
  wait "$1" 2>/dev/null || true
}
trap 'stop "$h2o_pid"; stop "$api_pid"; rm -rf "$work"' EXIT

failed=0
ok() { echo "ok      $*"; }
bad() { echo "FEHLER  $*" >&2; failed=1; }

cat >"$work/api.py" <<'PY'
import http.server, os, socketserver, sys

class Api(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self):
        sent = self.rfile.read(int(self.headers.get("content-length") or 0)).decode()
        name = self.path.strip("/")
        body = "|".join(["api", self.command, sent, self.headers.get("x-forwarded-for", "")]).encode()
        self.send_response(int(name) if name in ("404", "503") else 200)
        self.send_header("content-type", "application/json")
        self.send_header("x-request-id", "vom-service")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    do_GET = do_HEAD = do_POST = do_PATCH = do_DELETE = answer

if os.path.exists(sys.argv[1]):
    os.unlink(sys.argv[1])
socketserver.ThreadingUnixStreamServer(sys.argv[1], Api).serve_forever()
PY

port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
for file in flagme.yaml maintenance.rb maintenance.html; do
  sed -e "s|/etc/h2o/flagme|$work|g" -e "s|/run/flagme|$work|g" "$here/$file" >"$work/$file"
done
cat >"$work/h2o.conf" <<EOF
hosts:
  "galerie.test:$port":
    listen: {host: 127.0.0.1, port: $port}
    <<: !file $work/flagme.yaml
  "anderer.test:$port":
    listen: {host: 127.0.0.1, port: $port}
    paths:
      "/":
        proxy.reverse.url: "http://[unix:$work/fehlt.sock]/"
EOF

request() { # <host> <methode> <pfad> [<argumente für curl>]; legt head und body ab
  local method=(-X "$2")
  [[ "$2" == HEAD ]] && method=(--head)
  : >"$work/body"
  code="$(curl --silent --max-time 5 "${method[@]}" "${@:4}" -H "Host: $1.test:$port" \
    -D "$work/head" -o "$work/body" -w '%{http_code}' "http://127.0.0.1:$port$3")" || true
}
header() { grep -qi "^$1: *$2" "$work/head"; }

start_h2o() {
  "$h2o" -c "$work/h2o.conf" >"$work/h2o.log" 2>&1 &
  h2o_pid=$!
  for _ in $(seq 50); do
    curl --silent --max-time 1 -o /dev/null "http://127.0.0.1:$port/" && return 0
    kill -0 "$h2o_pid" 2>/dev/null || break
    sleep 0.1
  done
  echo "H2O startet nicht:" >&2
  cat "$work/h2o.log" >&2
  exit 1
}
start_api() {
  python3 "$work/api.py" "$work/api.sock" &
  api_pid=$!
  for _ in $(seq 50); do
    curl --silent --max-time 1 -o /dev/null --unix-socket "$work/api.sock" http://api/ && return 0
    sleep 0.1
  done
  echo "Ersatz-api startet nicht" >&2
  exit 1
}

is_maintenance() {
  [[ "$code" == 503 ]] && cmp -s "$work/body" "$here/maintenance.html" &&
    header content-type "text/html; charset=utf-8" && header cache-control no-store &&
    header retry-after 60 && header content-security-policy "default-src 'none'"
}
down_everywhere() { # <methode>...; jede Adresse zeigt die Wartungsseite
  local method path
  for method in "$@"; do
    for path in / /api/v1/me /beliebig /maintenance.html; do
      request galerie "$method" "$path"
      is_maintenance || { echo "$method $path: $code" >&2; return 1; }
    done
  done
}
verify() { # <text> <befehl>...
  local text="$1"; shift
  if "$@"; then ok "$text"; else bad "$text"; fi
}

style_hash="$(python3 - "$here/maintenance.html" <<'PY'
import base64, hashlib, re, sys
page = open(sys.argv[1], encoding="utf-8").read()
style = re.search(r"<style>(.*?)</style>", page, re.S).group(1)
print("sha256-" + base64.b64encode(hashlib.sha256(style.encode()).digest()).decode())
PY
)"
verify "CSP nennt den Hash des Stils: $style_hash" grep -qF "'$style_hash'" "$here/maintenance.rb"

start_h2o
verify "Socket fehlt: jede Adresse und Methode zeigt die Wartungsseite" down_everywhere GET POST PATCH DELETE
# Bei --head schreibt curl die Kopfzeilen auch nach body; ein Inhalt käme danach.
head_without_content() {
  request galerie HEAD /
  [[ "$code" == 503 ]] && header retry-after 60 && ! grep -q '<html' "$work/body"
}
verify "HEAD bei Ausfall: 503 ohne Inhalt" head_without_content
other_untouched() { request anderer GET /; [[ "$code" == 502 ]] && ! grep -q FlagMe "$work/body"; }
verify "anderer Host behält seine eigene 502" other_untouched

start_api
api_answers() { # <methode> <pfad> <code>
  request galerie "$1" "$2" --data inhalt -H "X-Forwarded-For: 192.0.2.1"
  [[ "$code" == "$3" && "$(<"$work/body")" == "api|$1|inhalt|192.0.2.1, 127.0.0.1" ]] &&
    header x-request-id vom-service && header content-type application/json && ! header retry-after 60
}
verify "api wieder da: Antwort ohne Neustart von H2O" api_answers GET / 200
for method in POST PATCH DELETE; do verify "api läuft: $method unverändert" api_answers "$method" /api/v1/x 200; done
too_large() { # [<argumente für curl>]
  head -c 1048577 /dev/zero >"$work/large"
  request galerie POST / --data-binary "@$work/large" -H "Expect:" "$@"
  [[ "$code" == 413 ]]
}
verify "mehr als 1 MiB: abgewiesen, bevor der Handler es liest" too_large
verify "mehr als 1 MiB ohne Längenangabe: ebenso" too_large -H "Transfer-Encoding: chunked"
verify "404 der api unverändert" api_answers GET /404 404
verify "503 der api unverändert" api_answers GET /503 503

stop "$api_pid"
api_pid=""
stale_socket() { [[ -S "$work/api.sock" ]] && down_everywhere GET PATCH; }
verify "Socket ohne Prozess: Wartungsseite" stale_socket

# Gegenprobe: Ohne den Handler muss dieselbe Prüfung scheitern.
stop "$h2o_pid"
echo 'lambda { |env| H2O.next.call(env) }' >"$work/maintenance.rb"
start_h2o
if down_everywhere GET 2>/dev/null; then bad "Gegenprobe ohne Handler blieb unbemerkt"; else ok "Gegenprobe ohne Handler bemerkt"; fi

exit "$failed"
