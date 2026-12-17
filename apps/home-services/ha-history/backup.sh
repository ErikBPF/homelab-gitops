#!/bin/bash
set -euo pipefail
umask 077
export GNUPGHOME
GNUPGHOME=$(mktemp -d)
out=/backups
tmp=$(mktemp "$out/.history-XXXXXXXX")
trap 'rm -f "$tmp"; rm -rf "$GNUPGHOME"' EXIT
pg_dump --no-password --format=custom --no-owner --no-acl |
  gpg --no-options --batch --no-auto-key-locate --trust-model always \
    --recipient-file /keys/recipient.asc --encrypt >"$tmp"
test -s "$tmp"
mv "$tmp" "$out/history-$(date -u +%Y%m%dT%H%M%SZ).dump.gpg"
find "$out" -maxdepth 1 -type f -name 'history-*.dump.gpg' -mmin +10080 -delete
find "$out" -maxdepth 1 -type f -name '.history-*' -mmin +1440 -delete
