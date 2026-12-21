#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
policy=$tmp/policy.json
printf '%s' '{"version":1,"revision":"r7","groups":{"00000000-0000-4000-8000-000000000001":{"profile":"user","catalogs":["sales"],"compute":[{"catalog":"sales","engine":"east"}],"ai":[{"model":"summary","action":"chat"}]}},"models":{"summary":{"model":"m","base_url":"https://ai.invalid","token_env":"ASTER_AI_TOKEN_M"}}}' > "$policy"
digest=$(sha256sum "$policy" | cut -d' ' -f1)
image="registry.invalid/aster@sha256:$(printf 'a%.0s' {1..64})"
editor=00000000-0000-4000-8000-000000000002
render() {
  python3 scripts/render-aster-access.py "$policy" "$digest" "$1" aster_user_uuid "${2-$editor}" > "$tmp/render.json"
}
render "$image"
jq -e --arg editor "$editor" --arg sha "$digest" --arg image "$image" --rawfile policy "$policy" '
  .items[0] as $cm | .items[1].spec.template.spec as $pod |
  $pod.containers[0] as $s | ($s.env | INDEX(.name)) as $env |
  $cm.immutable and $cm.data["policy.json"] == $policy and
  $s.image == $image and $s.readinessProbe.httpGet.path == "/readyz" and
  $env.ASTER_AUTHENTIK_EDITOR_GROUP_UUID.value == $editor and
  $env.ASTER_ACCESS_POLICY_SHA256.value == $sha and
  $env.ASTER_ACCESS_POLICY_FILE.value == "/etc/aster/access/policy.json" and
  $env.ASTER_AUTHENTIK_READ_TOKEN.valueFrom.secretKeyRef.key == "authentik_read_token" and
  $env.ASTER_AI_TOKEN_M.valueFrom.secretKeyRef.key == "ASTER_AI_TOKEN_M" and
  $env.ASTER_PERSONAL_MODEL_KEYS.valueFrom.secretKeyRef.name == "aster-personal-models" and
  $env.ASTER_PERSONAL_MODEL_ACTIVE_KEY.valueFrom.secretKeyRef.key == "active_key" and
  $env.ASTER_CATALOG_BINDINGS.valueFrom.secretKeyRef.name == "aster-backends" and
  ($env | has("ASTER_GRANTS") | not) and
  any($pod.volumes[]; .name=="access" and .configMap.name==$cm.metadata.name) and
  any($s.volumeMounts[]; .name=="access" and .readOnly and .mountPath=="/etc/aster/access")
' "$tmp/render.json" >/dev/null
if render "$image" editors; then exit 1; fi
if render registry.invalid/aster:latest; then exit 1; fi
pin=${image#*@}
render "registry.invalid:5000/team/aster:v1.2-rc1@$pin"
for ref in https://registry.invalid/aster registry.invalid//aster registry.invalid/Aster registry.invalid/aster: registry.invalid/aster:bad:tag; do
  if render "$ref@$pin" 2>"$tmp/error"; then
    echo "accepted invalid image $ref" >&2
    exit 1
  fi
  test ! -s "$tmp/render.json"
  grep -q 'supply an immutable Aster image' "$tmp/error"
done
printf ' ' >> "$policy"
if render "$image"; then exit 1; fi
test ! -s "$tmp/render.json"
cp "$policy" "$tmp/valid"
reject_policy() {
  digest=$(sha256sum "$policy" | cut -d' ' -f1)
  if render "$image" 2>"$tmp/error"; then echo "accepted malformed policy" >&2; exit 1; fi
  test ! -s "$tmp/render.json"
  if grep -qE 'private-sentinel|Traceback' "$tmp/error"; then exit 1; fi
}
for change in \
  '.groups[].token="private-sentinel"' \
  '.groups[].ai[].token="private-sentinel"' \
  '.groups[].compute[].password="private-sentinel"' \
  '.models.summary.base_url="https://user:private-sentinel@ai.invalid"' \
  '.models.summary.base_url="https://ai.invalid/?token=private-sentinel"' \
  '.models.summary.base_url="https://AI.invalid"' \
  '.models.summary.base_url="https://ai.invalid:443"' \
  '.models.summary.base_url="https://ai.invalid/v1/"' \
  '.groups[].catalogs=[]' '.groups[].ai |= .+.' '.groups[].profile="editor"' \
  '.groups[].compute={}' '.version=true' '.models={}' '.groups=[]'; do
  jq "$change" "$tmp/valid" > "$policy"
  reject_policy
done
sed 's/"model":"m"/"model":"private-sentinel","model":"m"/' "$tmp/valid" > "$policy"
reject_policy
cp "$tmp/valid" "$policy"
printf '%1048576s' '' >> "$policy"
reject_policy
echo "aster-access-contract OK"
