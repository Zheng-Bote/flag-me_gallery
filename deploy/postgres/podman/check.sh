#!/usr/bin/env bash
# Prüft Image und Unit in diesem Ordner an einem echten Podman mit systemd,
# dazu den Umzug von PostgreSQL 18.
#
# Nur für CI: richtet Dienste ein und nutzt das PostgreSQL 18 des Runners.
# Aufruf: sudo deploy/postgres/podman/check.sh
# shellcheck disable=SC2329 # expect ruft Prüfungen über ihren Namen auf
set -euo pipefail

[[ "$(id -u)" == 0 && "${GITHUB_ACTIONS:-}" == true ]] ||
  { echo "nur als root auf einem GitHub-Runner" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
context="$(dirname "$here")"
image=localhost/flagme-postgres:19.0
umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failed=0
# In der Prüfung gilt set -e nicht: Schritte mit && verbinden.
expect() { # <beschreibung> <prüfung …>
  local name="$1"; shift
  if "$@" >"$work/out" 2>&1; then echo "ok      $name"; else
    echo "FEHLER  $name" >&2; sed 's/^/        /' "$work/out" >&2; failed=1
  fi
}
refused() { # <erwarteter text> <befehl …>
  local text="$1" output; shift
  output="$("$@" 2>&1)" && { echo "wurde angenommen"; return 1; }
  grep -q -- "$text" <<<"$output" || { echo "anderer Fehler: $output"; return 1; }
}
admin() { podman exec -i postgresql psql -X -q -A -t -v ON_ERROR_STOP=1 "$@"; }
old() { (cd / && sudo -u postgres "$@"); }
client() { # <rolle> <datenbank> <passwortdatei> <weitere verbindungsangaben> <sql>
  PGPASSWORD="$(cat "$3")" PGCONNECT_TIMEOUT=10 \
    psql -X -q -A -t -v ON_ERROR_STOP=1 "host=localhost port=5433 dbname=$2 user=$1 $4" -c "$5"
}
ready() {
  for _ in {1..60}; do
    podman exec postgresql pg_isready -q -h 127.0.0.1 2>/dev/null && return 0
    sleep 1
  done
  journalctl --no-pager -n 50 -u flagme-postgres >&2
  diagnose >&2
  return 1
}
# VORLÄUFIG: grenzt ein, warum der erste Start hängt. Nach der Klärung entfernen.
diagnose() {
  local name variants=(full no-readonly no-tmpfs no-capdrop no-nnp no-hba no-tls)
  echo "== Diagnose: Prozesse"
  podman top postgresql pid ppid state etime args || true
  # shellcheck disable=SC2016 # wird im Container ausgewertet
  podman exec postgresql bash -c 'for p in /proc/[0-9]*; do
    echo "$p $(tr "\0" " " <"$p/cmdline" | cut -c1-120) | $(cat "$p/wchan" 2>/dev/null)"; done' || true
  timeout 10 podman exec postgresql psql -X -c "SELECT pid, state, wait_event_type, wait_event, query FROM pg_stat_activity" ||
    echo "psql antwortet nicht"
  echo "== Diagnose: Varianten"
  for name in "${variants[@]}"; do
    local args=(-d --name "diag-$name" -e POSTGRES_PASSWORD_FILE=/run/secrets/postgres-superuser)
    local secret command=(postgres)
    for secret in postgres-superuser postgres-tls-cert postgres-tls-key; do
      args+=(--secret "$secret,uid=999,gid=999,mode=0400")
    done
    [[ "$name" == no-readonly ]] || args+=(--read-only)
    [[ "$name" == no-tmpfs ]] || args+=(--tmpfs "/run/postgresql:rw,size=1m,mode=1777")
    [[ "$name" == no-capdrop ]] || args+=(--cap-drop all)
    [[ "$name" == no-nnp ]] || args+=(--security-opt no-new-privileges)
    [[ "$name" == no-hba ]] || command+=(-c hba_file=/etc/flagme-postgres/pg_hba.conf)
    [[ "$name" == no-tls ]] || command+=(-c ssl=on -c ssl_cert_file=/run/secrets/postgres-tls-cert -c ssl_key_file=/run/secrets/postgres-tls-key)
    podman run "${args[@]}" "$image" "${command[@]}" >/dev/null || true
  done
  sleep 20
  for name in "${variants[@]}"; do
    podman logs "diag-$name" >"$work/diag" 2>&1 || true
    if grep -q "ready for start up" "$work/diag"; then echo "startet  $name"; else
      echo "hängt    $name"; tail -n 3 "$work/diag" | sed 's/^/         /'
    fi
    podman rm -f -v -t 0 "diag-$name" >/dev/null 2>&1 || true
  done
}
certificate() { # <name>: eigene CA und Zertifikat für localhost
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj "/CN=$1 CA" \
    -addext "keyUsage=critical,keyCertSign" -keyout "$work/$1-ca.key" -out "$work/$1-ca.crt"
  openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=localhost" \
    -keyout "$work/$1.key" -out "$work/$1.csr"
  printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' >"$work/$1.ext"
  openssl x509 -req -in "$work/$1.csr" -CA "$work/$1-ca.crt" -CAkey "$work/$1-ca.key" -CAcreateserial \
    -days 2 -extfile "$work/$1.ext" -out "$work/$1.crt"
}

echo "== Einrichten wie in der README"
certificate server 2>/dev/null
certificate other 2>/dev/null
for name in superuser iam_app; do openssl rand -hex 24 >"$work/$name"; done
podman secret create postgres-superuser "$work/superuser" >/dev/null
podman secret create postgres-tls-cert "$work/server.crt" >/dev/null
podman secret create postgres-tls-key "$work/server.key" >/dev/null
install -d -m 0755 /etc/containers/systemd
install -m 0644 "$here/flagme-postgres.container" "$here/postgres-data.volume" /etc/containers/systemd/
systemctl daemon-reload
systemctl start flagme-postgres
ready

echo "== Version und Erweiterungen"
major() { [[ "$(admin -c "SELECT current_setting('server_version_num')::int / 10000")" == 19 ]]; }
postgis() {
  admin -d scratch -c "CREATE EXTENSION postgis" &&
  [[ "$(admin -d scratch -c "SELECT split_part(postgis_lib_version(), '.', 1) || '.' || split_part(postgis_lib_version(), '.', 2)")" == 3.7 ]] &&
  # Berlin und Paris liegen rund 878 km auseinander.
  [[ "$(admin -d scratch -c "SELECT ST_Distance('POINT(13.405 52.52)'::geography, 'POINT(2.3522 48.8566)'::geography) BETWEEN 870000 AND 885000")" == t ]]
}
pgroonga() {
  admin -d scratch <<'SQL' &&
CREATE EXTENSION pgroonga;
CREATE TABLE texts (body text);
INSERT INTO texts VALUES ('Sonnenaufgang am Meer'), ('東京タワーの夜景');
CREATE INDEX ON texts USING pgroonga (body);
SQL
  [[ "$(admin -d scratch -c "SET enable_seqscan = off; SELECT count(*) FROM texts WHERE body &@~ '夜景'")" == 1 ]] &&
  grep -q "Index" <<<"$(admin -d scratch -c "SET enable_seqscan = off; EXPLAIN SELECT * FROM texts WHERE body &@~ '夜景'")"
}
at_least() { [[ -n "$2" && "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]]; } # <mindestens> <version>
versions() { # Stack der Architektur
  at_least 3.7.1 "$(admin -d scratch -c "SELECT postgis_lib_version()")" &&
  at_least 4.1.1 "$(admin -d scratch -c "SELECT extversion FROM pg_extension WHERE extname = 'pgroonga'")"
}
admin -c "CREATE DATABASE scratch"
expect "PostgreSQL 19" major
expect "PostGIS 3.7 rechnet" postgis
expect "PGroonga findet über den Index" pgroonga
expect "PostGIS ab 3.7.1, PGroonga ab 4.1.1" versions
admin -c "DROP DATABASE scratch"

echo "== Zugriff"
for db in flagme flagme_test; do
  admin -v db="$db" -v keep_passwords=1 -f /usr/local/share/flagme/setup.sql
done
printf "ALTER ROLE iam_app PASSWORD '%s';\n" "$(cat "$work/iam_app")" | admin
verified="sslmode=verify-full sslrootcert=$work/server-ca.crt"
expect "Rolle mit TLS und Passwort" client iam_app flagme "$work/iam_app" "$verified" "SELECT 1"
expect "falsches Passwort abgelehnt" refused "password authentication failed" \
  client iam_app flagme "$work/superuser" "$verified" "SELECT 1"
expect "flagme ohne TLS abgelehnt" refused "no encryption" client iam_app flagme "$work/iam_app" sslmode=disable "SELECT 1"
expect "postgres ohne TLS abgelehnt" refused "no encryption" client iam_app postgres "$work/iam_app" sslmode=disable "SELECT 1"
expect "fremde CA abgelehnt" refused "certificate verify failed" \
  client iam_app flagme "$work/iam_app" "sslmode=verify-full sslrootcert=$work/other-ca.crt" "SELECT 1"
expect "Superuser aus dem Netz abgelehnt" refused "rejects connection" \
  client postgres flagme "$work/superuser" "$verified" "SELECT 1"
expect "andere Datenbank abgelehnt" refused "no pg_hba.conf entry" \
  client iam_app postgres "$work/iam_app" "$verified" "SELECT 1"

locked_down() {
  [[ "$(podman exec postgresql id -u)" == 999 ]] &&
  [[ "$(podman inspect -f '{{.HostConfig.ReadonlyRootfs}}' postgresql)" == true ]] &&
  [[ "$(podman exec postgresql sed -n 's/^CapBnd:[[:space:]]*//p' /proc/1/status)" =~ ^0+$ ]]
}
expect "ohne root, ohne Rechte, Dateisystem nur lesend" locked_down
no_secrets() {
  podman inspect postgresql "$image" >"$work/inspect" &&
  podman history --no-trunc "$image" >>"$work/inspect" &&
  cat /etc/containers/systemd/flagme-postgres.container >>"$work/inspect" &&
  grep -q "POSTGRES_PASSWORD_FILE=/run/secrets/" "$work/inspect" &&
  ! grep -q "POSTGRES_PASSWORD=" "$work/inspect" &&
  ! grep -qF -e "$(cat "$work/superuser")" -e "$(sed -n 2p "$work/server.key")" "$work/inspect"
}
expect "kein Geheimnis in Image, Container und Unit" no_secrets

echo "== Umzug von PostgreSQL 18"
systemctl start postgresql@18-main.service
old psql -X -q -v ON_ERROR_STOP=1 -v db=flagme -v keep_passwords=1 -f - <"$context/setup.sql"
old psql -X -q -v ON_ERROR_STOP=1 -d flagme <<'SQL'
SET ROLE iam_owner;
CREATE TABLE iam.probe (id uuid PRIMARY KEY DEFAULT uuidv7(), name text NOT NULL);
GRANT SELECT ON iam.probe TO iam_app;
INSERT INTO iam.probe (name) SELECT 'konto ' || n FROM generate_series(1, 500) n;
SET ROLE api_owner;
CREATE TABLE audit.probe (id bigint GENERATED ALWAYS AS IDENTITY, note text);
INSERT INTO audit.probe (note) VALUES ('eins'), ('zwei');
SQL
old pg_dump -Fc flagme >"$work/flagme.dump"
podman exec -i postgresql pg_restore -d flagme --clean --if-exists --single-transaction --exit-on-error <"$work/flagme.dump"
same_rows() {
  old psql -X -A -t -d flagme -f - <"$here/rowcounts.sql" >"$work/before" &&
  admin -d flagme -f /usr/local/share/flagme/rowcounts.sql >"$work/after" &&
  grep -qx 'iam.probe|500' "$work/before" && diff "$work/before" "$work/after"
}
app_reads() { [[ "$(client iam_app flagme "$work/iam_app" "$verified" "SELECT count(*) FROM probe")" == 500 ]]; }
expect "gleiche Zeilenzahl in jeder Tabelle" same_rows
expect "Laufzeitrolle liest umgezogene Daten" app_reads
expect "Laufzeitrolle darf nicht mehr als vorher" refused "permission denied" \
  client iam_app flagme "$work/iam_app" "$verified" "DELETE FROM probe"
expect "fremdes Schema bleibt verschlossen" refused "permission denied" \
  client iam_app flagme "$work/iam_app" "$verified" "SELECT * FROM audit.probe"

echo "== Neustart und neues Image"
systemctl restart flagme-postgres
ready
expect "Daten nach Neustart" app_reads
before="$(podman inspect -f '{{.Image}}' postgresql)"
podman build -q --label flagme.check=rebuilt -t "$image" -f "$here/Containerfile" "$context" >/dev/null
systemctl restart flagme-postgres
ready
replaced() {
  local after
  after="$(podman inspect -f '{{.Image}}' postgresql)" && [[ -n "$before" && -n "$after" && "$after" != "$before" ]]
}
expect "Container nutzt das neue Image" replaced
expect "Daten nach neuem Image" app_reads

wrong_major() {
  local output
  podman run --rm -v wrong-major:/var/lib/postgresql "$image" \
    bash -c 'mkdir -p /var/lib/postgresql/18/docker && echo 18 >/var/lib/postgresql/18/docker/PG_VERSION' || return 1
  output="$(timeout 60 podman run --rm -v wrong-major:/var/lib/postgresql -e POSTGRES_PASSWORD=x "$image" 2>&1)" && return 1
  grep -q "there appears to be PostgreSQL data in" <<<"$output" || { echo "$output"; return 1; }
  podman run --rm -v wrong-major:/var/lib/postgresql "$image" bash -c '! test -e /var/lib/postgresql/19/docker/PG_VERSION'
}
expect "Datenordner einer anderen Hauptversion: Startfehler" wrong_major

exit "$failed"
