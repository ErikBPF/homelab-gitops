#!/usr/bin/env bash
set -euo pipefail

grep -Fq 'ctx := "homelab"' justfile
grep -Fq 'context=${KUBE_CONTEXT:-homelab}' scripts/capacity.sh
grep -Fq 'context `homelab`' README.md
grep -Fq 'kubectl --context {{ctx}} annotate externalsecrets.external-secrets.io --all --all-namespaces' justfile
test ! -e platform/vcluster-pastelariadev/Chart.yaml
test ! -e clusters/kepler/apps/vcluster-pastelariadev.yaml
! grep -Eq '^(connect|diagnose)-pastelariadev:' justfile

# Exercise the public recipes without contacting Kubernetes.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/kubectl" <<'STUB'
#!/usr/bin/env bash
set -eu
[[ $1 == --context && $2 == "$expected" ]] || {
  echo "Expected context $expected, got $2" >&2
  exit 1
}
echo "$5" >> "$trace"
if [[ $5 == get && $6 == application ]]; then
  echo '{"metadata":{"resourceVersion":"42"}}'
fi
STUB
chmod +x "$tmp/kubectl"
export PATH="$tmp:$PATH" trace="$tmp/trace"
for expected in 'custom context' homelab; do
  export expected KUBE_CONTEXT="$expected"
  if [[ $expected == homelab ]]; then unset KUBE_CONTEXT; fi
  : > "$trace"
  just sync 0123456789012345678901234567890123456789
  just status
  just diff
  diff -u <(printf '%s\n' get patch get exec) "$trace"
done
