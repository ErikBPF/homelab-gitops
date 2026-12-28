#!/usr/bin/env bash
set -euo pipefail

BAO_SSH="${BAO_SSH:-192.168.10.210}"
BAO_SSH_PORT="${BAO_SSH_PORT:-2222}"

IFS= read -r bao_token || [ -n "$bao_token" ]
[ -n "$bao_token" ] || { echo "OpenBao operator token required on stdin" >&2; exit 2; }

# shellcheck disable=SC2317,SC2329 # Serialized and invoked by the remote shell.
remote_main() (
  local token=$1 dir endpoint status
  dir=$(mktemp -d)
  chmod 700 "$dir"
  cleanup() {
    find "$dir" -type f -exec shred -u {} + 2>/dev/null || true
    rmdir "$dir" 2>/dev/null || true
  }
  trap cleanup EXIT
  printf 'X-Vault-Token: %s\n' "$token" >"$dir/header"
  chmod 600 "$dir/header"
  unset token

  endpoint=http://127.0.0.1:8200/v1/secret/data/lab/cognee
  status=$(curl -q -sS --noproxy '*' -o "$dir/current" -w '%{http_code}' --header @"$dir/header" "$endpoint")
  [ "$status" = 200 ] || { echo "Provision the Cognee pull configuration first" >&2; return 1; }
  jq -e '
    def valid_auth:
      . as $encoded | @base64d |
      (@base64 == $encoded) and test("^[^:[:space:]]+:[^[:space:]]+$");
    .data.metadata.version as $v |
    ($v | type == "number" and . > 0 and . == floor) and
    (.data.data.HARBOR_DOCKERCONFIGJSON | fromjson |
      .auths["harbor.homelab.pastelariadev.com"].auth | valid_auth)
  ' "$dir/current" >/dev/null 2>&1 || { echo "Invalid Cognee version or pull configuration" >&2; return 1; }

  # Do not regenerate a database credential from a partial runtime record.
  jq -e '.data.data | has("POSTGRES_PASSWORD") or (keys == ["HARBOR_DOCKERCONFIGJSON"])' \
    "$dir/current" >/dev/null || { echo "Reconcile missing database password" >&2; return 1; }
  for field in POSTGRES_PASSWORD FASTAPI_USERS_JWT_SECRET FASTAPI_USERS_VERIFICATION_TOKEN_SECRET \
    FASTAPI_USERS_RESET_PASSWORD_TOKEN_SECRET COGNEE_INGEST_PASSWORD; do
    if jq -e --arg key "$field" '.data.data | has($key)' "$dir/current" >/dev/null; then
      jq -e --arg key "$field" '.data.data[$key] | type == "string" and length > 0' "$dir/current" >/dev/null
    else
      openssl rand -hex 32 | jq -Rn --arg key "$field" '{($key):input}' >>"$dir/missing"
    fi
  done
  [ -s "$dir/missing" ] || return 0
  jq -c --slurpfile missing "$dir/missing" \
    '{options:{cas:.data.metadata.version},data:(.data.data + ($missing | add))}' \
    "$dir/current" >"$dir/request"
  status=$(curl -q -sS --noproxy '*' -o /dev/null -w '%{http_code}' --header @"$dir/header" \
    -H 'Content-Type: application/json' --data-binary @"$dir/request" "$endpoint")
  [ "$status" = 200 ] || { echo "Cognee write failed. Reconcile before retrying." >&2; return 1; }
)

{
  printf '%s\n' "$bao_token"
  declare -f remote_main
  # shellcheck disable=SC2016 # Expanded by the remote shell.
  printf '%s\n' 'remote_main "$token"'
} | ssh -p "$BAO_SSH_PORT" -o BatchMode=yes "$BAO_SSH" \
  "bash -c 'set -euo pipefail; IFS= read -r token || [ -n \"\$token\" ]; . /dev/stdin'"

unset bao_token
echo "Cognee runtime settings present. Registry credentials unchanged."
