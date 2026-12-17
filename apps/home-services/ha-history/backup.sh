#!/bin/bash
set -euo pipefail
umask 077
export GNUPGHOME
GNUPGHOME=$(mktemp -d)
out=/backups
tmp=$(mktemp "$out/.history-XXXXXXXX")
trap 'rm -f "$tmp"; rm -rf "$GNUPGHOME"' EXIT
# K3s network-policy ipset updates can lag a new pod IP by a few seconds.
# Wait for the backup role's verified TLS login before dumping.
if ! timeout 30 bash -ec '
  until psql --no-password -XAtq -d "$PGDATABASE" -U "$PGUSER" -c "SELECT 1" >/dev/null 2>&1; do
    sleep 2
  done
'; then
  echo 'database did not accept the backup login in time' >&2
  exit 1
fi
pg_dump --no-password --format=custom --no-owner --no-acl |
  gpg --no-options --batch --no-auto-key-locate --trust-model always \
    --recipient-file /keys/recipient.asc --encrypt >"$tmp"
test -s "$tmp"
mv "$tmp" "$out/history-$(date -u +%Y%m%dT%H%M%SZ).dump.gpg"
find "$out" -maxdepth 1 -type f -name 'history-*.dump.gpg' -mmin +10080 -delete
find "$out" -maxdepth 1 -type f -name '.history-*' -mmin +1440 -delete
