#!/usr/bin/env bash
set -euo pipefail
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export FIXTURE=$dir PATH="$dir:$PATH"
cat > "$dir/ssh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
read -r token
source /dev/stdin
SH
cat > "$dir/docker" <<'SH'
#!/usr/bin/env bash
echo "unexpected Harbor access" >&2
exit 1
SH
cat > "$dir/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[[ ${!#} == http://127.0.0.1:8200/v1/secret/data/lab/cognee ]] || exit 1
while (($#)); do
  case $1 in
    -o) out=$2 ;;
    --data-binary) request=${2#@} ;;
  esac
  shift
done
if [[ -n ${request:-} ]]; then
  echo write >> "$FIXTURE/events"
  jq -e '.options.cas == 7' "$request" >/dev/null
  [[ ! -f $FIXTURE/conflict ]] || { printf 400; exit 0; }
  jq '{data:{data:.data,metadata:{version:8}}}' "$request" > "$FIXTURE/current"
  printf 200
else
  cp "$FIXTURE/current" "$out"
  printf '%s' "${STATUS:-200}"
fi
SH
chmod +x "$dir"/{ssh,docker,curl}
run() { scripts/bootstrap-cognee-runtime.sh <<<fixture; }
scenario='Bootstrap preserves registry identities'
grep -Fq "Scenario: $scenario" scripts/bootstrap-cognee-runtime.feature
jq -n '{data:{metadata:{version:7},data:{POSTGRES_PASSWORD:"original",extra:"keep",
  HARBOR_DOCKERCONFIGJSON:({auths:{"harbor.homelab.pastelariadev.com":{auth:("fixture:password"|@base64)}}}|tojson)}}}' > "$dir/current"
cp "$dir/current" "$dir/start"
run
run
test "$(wc -l < "$dir/events")" -eq 1
jq -e --slurpfile start "$dir/start" '.data.data as $d |
  ($start[0].data.data | to_entries | all(.[]; $d[.key] == .value)) and
  ([$d.FASTAPI_USERS_JWT_SECRET,$d.FASTAPI_USERS_VERIFICATION_TOKEN_SECRET,
    $d.FASTAPI_USERS_RESET_PASSWORD_TOKEN_SECRET,$d.COGNEE_INGEST_PASSWORD] | all(length == 64))' "$dir/current" >/dev/null
echo "PASS: $scenario"
scenario='Missing input or concurrent changes stop provisioning'
grep -Fq "Scenario: $scenario" scripts/bootstrap-cognee-runtime.feature
cp "$dir/start" "$dir/current"
for status in 403 404; do
  if STATUS=$status run; then exit 1; fi
done
jq 'del(.data.data.HARBOR_DOCKERCONFIGJSON)' "$dir/start" > "$dir/current"
if run; then exit 1; fi
test "$(wc -l < "$dir/events")" -eq 1
# Invalid alphabet, missing separator, empty username, empty password.
for bad in '   ' 'not-base64!' 'Zml4dHVyZQ==' 'OnBhc3M=' 'dXNlcjo='; do
  jq --arg bad "$bad" '.data.data.HARBOR_DOCKERCONFIGJSON |= (fromjson | .auths[].auth = $bad | tojson)' \
    "$dir/start" > "$dir/current"
  if run; then echo "accepted malformed registry authentication" >&2; exit 1; fi
  test "$(wc -l < "$dir/events")" -eq 1
done
cp "$dir/start" "$dir/current"
touch "$dir/conflict"
if run; then exit 1; fi
cmp "$dir/start" "$dir/current"
test "$(wc -l < "$dir/events")" -eq 2

# A new installation supplies only the pull configuration before setup.
rm "$dir/conflict"
jq 'del(.data.data.POSTGRES_PASSWORD)' "$dir/start" > "$dir/current"
if run; then exit 1; fi
jq 'del(.data.data.POSTGRES_PASSWORD,.data.data.extra)' "$dir/start" > "$dir/current"
run
jq -e '.data.data.POSTGRES_PASSWORD | length == 64' "$dir/current" >/dev/null
echo "PASS: $scenario"
