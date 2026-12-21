#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

# Chart.yaml pins each version. Ignored Chart.lock files can be stale on repeat runs.
while IFS= read -r chart; do
  dir=$(dirname "$chart")
  helm dependency update "$dir" >/dev/null
  helm template "$(basename "$dir")" "$dir" |
    kubeconform -strict -summary -ignore-missing-schemas
done < <(find platform argocd apps -name Chart.yaml | sort)

while IFS= read -r kustomization; do
  kubectl kustomize "$(dirname "$kustomization")" |
    kubeconform -strict -summary -ignore-missing-schemas
done < <(find platform apps -name kustomization.yaml | sort)

mapfile -t manifests < <(
  find apps clusters bootstrap -name '*.yaml' \
    ! -name Chart.yaml ! -name values.yaml ! -name patches.yaml \
    ! -path '*/templates/*' | sort
)
kubeconform -strict -summary -ignore-missing-schemas "${manifests[@]}"

if [ -n "${BASE_SHA:-}" ]; then
  python3 scripts/check-image-policy.py --base "$BASE_SHA"
else
  echo "image ref policy: skipped (BASE_SHA unset)"
fi

# Production disables interpreter downloads. Test with the minor shipped by the image.
tts_project=apps/home-services/ha-tts
tts_python=$(sed -nE 's|^ *image: .*astral-sh/uv:.*-python([0-9]+\.[0-9]+)-.*|\1|p' "$tts_project/resources.yaml")
[[ -n "$tts_python" ]] || { echo "Missing HA TTS image Python version" >&2; exit 1; }
uv run --project "$tts_project" --python "$tts_python" --locked python -m unittest discover -s tests -p test_ha_tts.py

python3 tests/security-release-contract.py --all

for contract in \
  tests/security-notification.py \
  tests/apollo-launch.py \
  tests/automated-sync-containment.sh \
  tests/status-alloy.sh \
  tests/operational-context.sh \
  tests/first-wave-image-pins.py \
  tests/harbor-runtime-images.py \
  tests/test_image_advisory.py \
  tests/test_image_archive_advisory.py \
  tests/test_image_debian_advisory.py \
  tests/test_image_policy.py \
  tests/chart-image-parity.py \
  tests/path-boundary-contract.sh \
  tests/ha-history.py \
  tests/resource-contract.sh \
  tests/platform-prerequisites-contract.sh \
  tests/lane-secretstore-contract.sh \
  tests/aster-authentik-reader-contract.sh \
  tests/aster-access-contract.sh \
  tests/authentik-contract.sh \
  tests/authentik-backup.py \
  tests/test_authentik_restore_drill.py \
  tests/changedetection-contract.sh \
  tests/karakeep-contract.sh \
  tests/immich-contract.sh \
  tests/langfuse-contract.sh \
  tests/litellm-contract.sh \
  tests/mcp-echo-contract.sh \
  tests/openwebui-contract.sh \
  tests/unpoller-contract.sh \
  tests/monitoring-contract.sh \
  tests/monitoring-dashboards.sh \
  tests/monitoring-promql.py \
  tests/grafana-alert-template_test.go \
  tests/grafana-alert-status.sh \
  tests/wazuh-contract.sh \
  tests/wazuh-loki-alerts.sh \
  tests/wazuh-recovery.py \
  tests/test_wazuh_index_snapshot.py \
  tests/test_wazuh_prestop.py \
  tests/test_wazuh_restore.py \
  tests/runtime-secret-bootstrap.sh \
  tests/cloudflare-token-handoff.sh \
  tests/grafana-admin-rotation.sh \
  tests/airflow-contract.sh \
  tests/cognee-contract.sh \
  tests/alloy-resilience.sh \
  tests/test_alloy_replica.py \
  tests/replica/test_guest_probe.py \
  tests/replica/test_tls_fixture.py \
  tests/core-scheduling.sh \
  tests/demo-keda-ownership.sh \
  tests/repository-transport.sh \
  tests/trino-contract.sh; do
  case "$contract" in
    tests/replica/test_guest_probe.py)
      # The guest deliberately accepts only 127.0.0.1:6443. Keep host k3s untouched.
      if command -v ss >/dev/null && [[ -n $(ss -H -ltn 'sport = :6443') ]]; then
        unshare --user --map-root-user --net bash -ec 'ip link set lo up; exec python3 "$1"' _ "$contract"
      else
        python3 "$contract"
      fi ;;
    *.py) python3 "$contract" ;;
    *.go) go test "$contract" ;;
    *) bash "$contract" ;;
  esac
done
