#!/usr/bin/env bash
# Offline synthetic drill. All credentials and the recovery key are ephemeral.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../apps/home-services/ha-history"
tmp=$(mktemp -d)
export GNUPGHOME="$tmp/private"
cleanup() {
  if [[ -n ${db:-} ]]; then podman rm -f "$db" >/dev/null; fi
  gpgconf --kill gpg-agent
  podman unshare rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir "$GNUPGHOME" "$tmp/keys" "$tmp/tls" "$tmp/backups" "$tmp/init"
cp init.sql pg_hba.conf "$tmp/init/"
chmod 755 "$tmp/init" "$tmp/keys" "$tmp/tls"
chmod 644 "$tmp/init/"*
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'history-drill' rsa3072 encr 1d
gpg --armor --export history-drill > "$tmp/keys/recipient.asc"
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:P-256 -days 1 -subj /CN=postgres.ha-history.svc \
  -addext subjectAltName=DNS:postgres.ha-history.svc -keyout "$tmp/tls/tls.key" \
  -out "$tmp/tls/tls.crt" 2>/dev/null
cp "$tmp/tls/tls.crt" "$tmp/keys/ca.crt"
cp "$tmp/tls/tls.crt" "$tmp/tls/ca.crt"
chmod 644 "$tmp/keys/"* "$tmp/tls/"*.crt
podman unshare chgrp 999 "$tmp/tls/tls.key"
chmod 440 "$tmp/tls/tls.key"
podman unshare chown 999:999 "$tmp/backups"
POSTGRES_PASSWORD=$(openssl rand -hex 32)
BACKUP_PASSWORD=$(openssl rand -hex 32)
export POSTGRES_PASSWORD BACKUP_PASSWORD PGPASSWORD="$BACKUP_PASSWORD"
image=$(yq -rN 'select(.kind=="StatefulSet").spec.template.spec.containers[0].image' resources.yaml)
mapfile -t args < <(yq -rN 'select(.kind=="StatefulSet").spec.template.spec.containers[0].args[]' resources.yaml)
base=(--user 999:999 --cap-drop all --security-opt=no-new-privileges)
db=$(podman run -d --network none "${base[@]}" -e POSTGRES_PASSWORD -e BACKUP_PASSWORD \
  -e POSTGRES_DB=history -e PGDATA=/var/lib/postgresql/data/pgdata \
  -v "$tmp/init:/docker-entrypoint-initdb.d:ro" -v "$tmp/tls:/tls:ro" \
  "$image" "${args[@]}")
for _ in {1..45}; do
  if podman exec "$db" pg_isready -h 127.0.0.1 -q; then break; fi
  sleep 1
done
probe=$(yq -rN 'select(.kind=="StatefulSet").spec.template.spec.containers[0].readinessProbe.exec.command[2]' resources.yaml)
podman exec "$db" bash -ec "$probe"
if podman exec -e BACKUP_PASSWORD=wrong "$db" bash -ec "$probe" 2>/dev/null; then exit 1; fi
sql() { podman exec -i "$db" psql -XAtq -v ON_ERROR_STOP=1 -U postgres -d "$1"; }
sql history <<'SQL'
CREATE TABLE probe (v vector(2));
INSERT INTO probe VALUES ('[1,2]');
CREATE DATABASE restored;
SQL
backup() {
  podman run --rm "${base[@]}" --read-only --network "container:$db" \
    -v "$tmp/keys:/keys:ro" -v "$tmp/backups:/backups" -v "$PWD/backup.sh:/backup.sh:ro" \
    -e PGUSER=svc-history-postgres-backup -e PGDATABASE=history -e PGPASSWORD \
    -e PGHOST="$1" -e PGHOSTADDR=127.0.0.1 -e PGSSLMODE=verify-full \
    -e PGSSLROOTCERT=/keys/ca.crt "$image" bash /backup.sh
}
if backup wrong.invalid 2>"$tmp/error"; then exit 1; fi
grep -q 'does not match' "$tmp/error"
test -z "$(podman unshare ls -A "$tmp/backups")"
backup postgres.ha-history.svc
podman unshare bash -c 'cat "$1"/history-*.dump.gpg' _ "$tmp/backups" |
  gpg --batch --decrypt |
  podman exec -i "$db" pg_restore --exit-on-error --no-owner --no-acl -U postgres -d restored
test "$(sql restored <<< 'SELECT v FROM probe')" = '[1,2]'
echo 'Verified TLS hostname rejection and encrypted pgvector restore'
