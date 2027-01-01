#!/usr/bin/env bash
# Richtet auf einem frischen GitHub-Runner PostgreSQL und die Services ein.
#
# Nur für CI: ändert Benutzer, /etc und die Datenbank des Rechners.
# Aufruf: sudo deploy/ci/linux-setup.sh <ordner der programme> <ordner für die SQL-Tests> <dessen benutzer>
set -euo pipefail

[[ $# -eq 3 && "$(id -u)" == 0 && "${GITHUB_ACTIONS:-}" == true ]] ||
  { echo "nur als root auf einem GitHub-Runner: linux-setup.sh <programme> <testordner> <benutzer>" >&2; exit 2; }
bin="$(realpath "$1")" tests="$2" tester="$3"
root="$(cd "$(dirname "$0")/../.." && pwd)"
umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "== PostgreSQL 19 mit TLS"
# Der Runner bringt 18 mit; ohne dessen Cluster bekommt 19 den Port 5432.
pg_dropcluster --stop 18 main
/usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y >/dev/null
apt-get install -y -qq postgresql-19 >/dev/null
data=/etc/postgresql/19/main
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj "/CN=FlagMe CI CA" \
  -keyout "$work/ca.key" -out "$work/ca.crt" 2>/dev/null
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=localhost" \
  -keyout "$work/server.key" -out "$work/server.csr" 2>/dev/null
printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' >"$work/ext"
openssl x509 -req -in "$work/server.csr" -CA "$work/ca.crt" -CAkey "$work/ca.key" -CAcreateserial \
  -days 2 -extfile "$work/ext" -out "$work/server.crt" 2>/dev/null
install -o postgres -g postgres -m 0600 "$work/server.key" "$data/flagme.key"
install -o postgres -g postgres -m 0644 "$work/server.crt" "$data/flagme.crt"
cat >"$data/conf.d/flagme.conf" <<CONF
listen_addresses = 'localhost'
port = 5432
ssl = on
ssl_cert_file = '$data/flagme.crt'
ssl_key_file = '$data/flagme.key'
CONF
chmod 0644 "$data/conf.d/flagme.conf"
# Wie auf dem Server: unverschlüsselt abgelehnt, sonst nur mit Passwort.
cat >"$data/pg_hba.conf" <<'CONF'
local      all                 postgres       peer
hostnossl  flagme,flagme_test  all       all  reject
host       all                 all       all  scram-sha-256
CONF
systemctl restart postgresql@19-main.service

for db in flagme flagme_test; do
  (cd / && sudo -u postgres psql -X -q -v ON_ERROR_STOP=1 -v db="$db" -v keep_passwords=1 -f -) <"$root/deploy/postgres/setup.sql"
done
for role in iam_app iam_owner api_app api_owner; do
  openssl rand -hex 24 >"$work/$role"
  # Über stdin, damit das Passwort in keiner Prozessliste steht.
  printf "ALTER ROLE %s PASSWORD '%s';\n" "$role" "$(cat "$work/$role")" |
    (cd / && sudo -u postgres psql -X -q -v ON_ERROR_STOP=1)
done

echo "== Benutzer, Programme, Einstellungen"
install -m 0644 "$root/deploy/systemd/flagme-sysusers.conf" /usr/lib/sysusers.d/flagme.conf
systemd-sysusers flagme.conf
install -d -m 0755 /opt/flagme /opt/flagme/bin /etc/flagme
for program in flagme-{api,iam,webauthn,api-migrate,iam-migrate,iam-bootstrap,config}; do
  install -m 0755 "$bin/$program" /opt/flagme/bin/
done
install -m 0644 "$work/ca.crt" /etc/flagme/db-ca.crt

access() { # <rolle> <datenbank> <ordner> <name>
  printf '{"db":{"host":"localhost","port":5432,"database":"%s","user":"%s","ca_file":"/etc/flagme/db-ca.crt"},"secrets_file":"%s/%s.secrets.json","key_file":"%s/%s.key"}' \
    "$2" "$1" "$3" "$4" "$3" "$4"
}
seal() { # <rolle> <ordner> <name> <benutzer>; der Service steht vorn im Namen der Rolle
  /opt/flagme/bin/flagme-config keygen "$2/$3.key" k1
  python3 -I "$root/deploy/ci/seal.py" "$work/$1" /opt/flagme/bin/flagme-config seal "$2/$3.key" "$2/$3.secrets.json" "${1%%_*}" db_password
  chown "$4:" "$2/$3.key" "$2/$3.secrets.json"
}
config() { # <benutzer> <pfad>; Inhalt von stdin
  install -o "$1" -m 0400 /dev/null "$2"
  cat >"$2"
}
seal iam_app /etc/flagme iam flagme-iam
# Nur für TOTP-Geheimnisse in der Datenbank, getrennt vom Schlüssel der Geheimnisdatei.
/opt/flagme/bin/flagme-config keygen /etc/flagme/iam-totp.key k1
chown flagme-iam: /etc/flagme/iam-totp.key
seal iam_owner /etc/flagme iam-migrate flagme-migrate
seal api_app /etc/flagme api flagme-api
seal api_owner /etc/flagme api-migrate flagme-migrate
printf '{"socket":"/run/flagme/webauthn.sock","rp_id":"localhost","origin":"http://localhost:4200"}\n' |
  config flagme-webauthn /etc/flagme/webauthn.json
printf '{"socket":"/run/flagme/iam.sock","webauthn_socket":"/run/flagme/webauthn.sock","public_url":"http://localhost:4200","totp_key_file":"/etc/flagme/iam-totp.key","access":%s}\n' \
  "$(access iam_app flagme /etc/flagme iam)" | config flagme-iam /etc/flagme/iam.json
printf '{"access":%s}\n' "$(access iam_owner flagme /etc/flagme iam-migrate)" | config flagme-migrate /etc/flagme/iam-migrate.json
printf '{"socket":"/run/flagme/api.sock","iam_socket":"/run/flagme/iam.sock","webauthn_socket":"/run/flagme/webauthn.sock","access":%s}\n' \
  "$(access api_app flagme /etc/flagme api)" | config flagme-api /etc/flagme/api.json
printf '{"access":%s}\n' "$(access api_owner flagme /etc/flagme api-migrate)" | config flagme-migrate /etc/flagme/api-migrate.json

echo "== Zugang für die SQL-Tests, nur flagme_test"
install -d -o "$tester" -m 0700 "$tests" "$tests/config"
tests="$(realpath "$tests")/config"
for service in iam api; do
  seal "${service}_app" "$tests" "$service" "$tester"
  seal "${service}_owner" "$tests" "$service-owner" "$tester"
  printf '{"app":%s,"owner":%s}\n' "$(access "${service}_app" flagme_test "$tests" "$service")" \
    "$(access "${service}_owner" flagme_test "$tests" "$service-owner")" | config "$tester" "$tests/$service-test.json"
done

echo "== Schema und Units"
for service in iam api; do
  sudo -u flagme-migrate "/opt/flagme/bin/flagme-$service-migrate" "/etc/flagme/$service-migrate.json"
done
install -m 0644 "$root"/deploy/systemd/*.{socket,service} /etc/systemd/system/
systemd-analyze verify /etc/systemd/system/{api,iam,webauthn}.{socket,service}
systemctl daemon-reload
# Nur die Sockets: Die Services startet erst die erste Anfrage.
systemctl start webauthn.socket iam.socket api.socket
