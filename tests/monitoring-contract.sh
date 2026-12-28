#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

python3 - "$root" <<'PY'
import json, pathlib, re, sys, yaml
recovery = yaml.safe_load((pathlib.Path(sys.argv[1]) / 'platform/monitoring/files/alerting/recovery-rules.yaml').read_text())
copies = [r for group in recovery['groups'] for r in group['rules'] if r['uid'] == 'discovery-postgres-recovery-stale']
assert len(copies) == 1, "missing Discovery PostgreSQL recovery alert"
expr = copies[0]['data'][0]['model']['expr']
for task in ('postgres-copy-media', 'postgres-copy-orion', 'postgres-rehearsal'):
    assert f'absent(discovery_postgres_last_success_seconds{{task="{task}"}})' in expr
assert '108000' in expr and '777600' in expr
rules = yaml.safe_load((pathlib.Path(sys.argv[1]) / 'platform/monitoring/files/alerting/rules.yaml').read_text())
rule = next(rule for group in rules['groups'] for rule in group['rules'] if rule['uid'] == 'security-ssh-public-login')
assert 'host!="orion"' in rule["data"][0]["model"]["expr"], "fleet rule must exclude Orion"
expression = next(item['model']['expr'] for item in rule['data'] if item['refId'] == 'A')
literal = re.search(r'source_ip !~ ("(?:[^"\\]|\\.)*")', expression).group(1)
allowlist = json.loads(literal)
for source, allowed in [
    ('100.107.225.13', True),
    ('192.168.10.245', True),
    ('192.168.10.244', False),
    ('192.168.10.246', False),
    ('192.168.10.2450', False),
    ('192x168x10x245', False),
    ('192.168.10.245.example', False),
    ('203.0.113.245', False),
]:
    assert bool(re.fullmatch(allowlist, source)) == allowed, f'SSH source allowlist mismatch: {source}'
PY

for app in monitoring loki scrutiny; do
  manifest=$root/clusters/kepler/apps/$app.yaml
  test "$(yq -r '.spec.project' "$manifest")" = platform
  test "$(yq -r '.spec.destination.namespace' "$manifest")" = monitoring
  grep -Fq "$app.yaml" "$root/clusters/kepler/apps/kustomization.yaml"
done

test "$(yq -r '.kube-prometheus-stack.kubeStateMetrics.enabled' "$root/platform/monitoring/values.yaml")" = false
test "$(yq -r '.kube-prometheus-stack.nodeExporter.enabled' "$root/platform/monitoring/values.yaml")" = false
test "$(yq -r '.kube-prometheus-stack.prometheusOperator.tls.enabled' "$root/platform/monitoring/values.yaml")" = false
test "$(yq -r '.kube-prometheus-stack.prometheus.prometheusSpec.resources.requests.cpu' "$root/platform/monitoring/values.yaml")" = 100m
test "$(yq -r '.kube-prometheus-stack.defaultRules.disabled.PrometheusNotConnectedToAlertmanagers' "$root/platform/monitoring/values.yaml")" = true
test "$(yq -r '.kube-prometheus-stack.defaultRules.disabled.KubeletDown // false' "$root/platform/monitoring/values.yaml")" = false
test "$(yq -r '.kube-prometheus-stack.kubelet.serviceMonitor.relabelings[] | select(.targetLabel == "cluster") | .replacement' "$root/platform/monitoring/values.yaml")" = homelab
! grep -Fq 'legacy-monitoring-federation' "$root/platform/monitoring/values.yaml"
test "$(yq -r '.kube-prometheus-stack.prometheus.prometheusSpec.additionalScrapeConfigs // "absent"' "$root/platform/monitoring/values.yaml")" = absent
! grep -Fq 'wazuh_unifi_last_event_seconds' "$root/platform/monitoring/files/alerting/rules.yaml"
yq -e '.deleteRules[] | select(.orgId == 1 and .uid == "security-control-unifi-siem-silent")' "$root/platform/monitoring/files/alerting/rules.yaml" >/dev/null
yq -e '.deleteRules[] | select(.orgId == 1 and .uid == "litellm-semantic-readiness-failed")' "$root/platform/monitoring/files/alerting/recovery-rules.yaml" >/dev/null
yq -e '.deleteRules[] | select(.orgId == 1 and .uid == "strata-chat-health")' "$root/platform/monitoring/files/alerting/rules.yaml" >/dev/null
test "$(yq -r '[.groups[].rules[] | select(.uid == "strata-chat-health")] | length' "$root/platform/monitoring/files/alerting/rules.yaml")" = 0
! yq -e '.groups[].rules[] | select(.uid == "litellm-semantic-readiness-failed")' "$root/platform/monitoring/files/alerting/recovery-rules.yaml" >/dev/null 2>&1
for uid in buzz-relay-down buzz-backup-stale buzz-restore-drill-stale buzz-offsite-restore-drill-stale; do
  yq -e ".deleteRules[] | select(.orgId == 1 and .uid == \"$uid\")" "$root/platform/monitoring/files/alerting/buzz-rules.yaml" >/dev/null
done
test "$(yq -r '.groups | length' "$root/platform/monitoring/files/alerting/buzz-rules.yaml")" = 0
if yq -r '.groups[].rules[] | select(.labels.category == "security") | .annotations.summary' \
  "$root/platform/monitoring/files/alerting/rules.yaml" | \
  grep -Eq '\$labels\.(source_ip|ssh_user|auth_method|fingerprint)|\$values\.'; then
  echo "security alert summaries expose event values" >&2
  exit 1
fi
for component in prometheus grafana; do
  test "$(yq -r ".kube-prometheus-stack.$component.ingress.tls[0].secretName" "$root/platform/monitoring/values.yaml")" = monitoring-ingress-tls
done
test "$(yq -r '.loki.deploymentMode' "$root/platform/loki/values.yaml")" = SingleBinary
test "$(yq -r '.loki.singleBinary.replicas' "$root/platform/loki/values.yaml")" = 1
for mode in backend read write; do
  test "$(yq -r ".loki.$mode.replicas" "$root/platform/loki/values.yaml")" = 0
done
render=$(mktemp)
trap 'rm -f "$render"' EXIT
helm template loki "$root/platform/loki" >"$render"
python3 "$root/scripts/check-first-wave-resources.py" "$render"
helm template monitoring "$root/platform/monitoring" >"$render"
targets=$(yq -rN 'select(.kind == "Probe" and .metadata.name == "user-facing-https") | .spec.targets.staticConfig.static[]' "$render")
grep -Fq 'https://changedetection.homelab.' <<<"$targets"
if grep -Eq 'https://(immich|bookmarks|openwebui)\.' <<<"$targets"; then
  echo 'retired services must not be probed' >&2
  exit 1
fi
yq -e 'select(.kind == "PodMonitor" and .metadata.name == "eso-readiness")' "$render" | python3 -c '
import sys, yaml
monitor = yaml.safe_load(sys.stdin)
assert monitor["metadata"]["labels"]["release"] == "monitoring"
spec = monitor["spec"]
assert spec["namespaceSelector"] == {"matchNames": ["external-secrets"]}
assert spec["selector"]["matchLabels"] == {
    "app.kubernetes.io/name":"external-secrets", "app.kubernetes.io/instance":"external-secrets"
}
endpoint, = spec["podMetricsEndpoints"]
assert endpoint["port"] == "metrics" and not endpoint["honorLabels"]
assert endpoint["relabelings"] == [{"action":"replace", "targetLabel":"eso_controller", "replacement":"main"}]
keep, pseudonym, labels = endpoint["metricRelabelings"]
assert keep["action"] == "keep" and keep["sourceLabels"] == ["__name__", "condition", "status"]
assert keep["regex"] == "(externalsecret|clustersecretstore)_status_condition;Ready;True"
assert pseudonym["action"] == "hashmod" and pseudonym["sourceLabels"] == ["exported_namespace", "name"]
assert pseudonym["targetLabel"] == "eso_object" and pseudonym["modulus"] == 10**12
assert labels == {"action":"labelkeep", "regex":"__name__|job|instance|eso_controller|eso_object"}
'
python3 "$root/scripts/check-first-wave-resources.py" "$render"
for kind in Issuer Certificate; do
  yq -e "select(.kind == \"$kind\")" "$render" >/dev/null
done
test "$(yq -r 'select(.kind == "Certificate") | .spec.secretName' "$render")" = monitoring-ingress-tls
test "$(yq -r 'select(.kind == "ConfigMap" and .metadata.name == "grafana-alerting") | .data["buzz-rules.yaml"]' "$render" | yq -r '.deleteRules | length')" = 4
! yq -e 'select(.kind == "PrometheusRule") | .spec.groups[].rules[]? | select(.alert == "PrometheusNotConnectedToAlertmanagers")' "$render" >/dev/null 2>&1
yq -e 'select(.kind == "PrometheusRule") | .spec.groups[].rules[]? | select(.alert == "KubeletDown")' "$render" >/dev/null
test "$(yq -r 'select(.kind == "ServiceMonitor" and .metadata.name == "monitoring-kube-prometheus-kubelet") | .spec.endpoints[] | select(.path == null) | .relabelings[] | select(.targetLabel == "cluster") | .replacement' "$render")" = homelab
test "$(yq -r 'select(.kind == "ServiceMonitor" and .metadata.name == "monitoring-kube-prometheus-kubelet") | .spec.endpoints[] | select(.path == null) | .relabelings[] | select(.targetLabel == "cluster") | .action' "$render")" = replace
test "$(yq -r 'select(.kind == "ServiceMonitor" and .metadata.name == "monitoring-kube-prometheus-kubelet") | .spec.endpoints[] | select(.path == null) | .relabelings[] | select(.targetLabel == "metrics_path" and .action == "replace") | .sourceLabels[]' "$render")" = __metrics_path__

for app in scrutiny; do
  kubectl kustomize "$root/platform/$app" >"$render"
  yq -e 'select(.kind == "Deployment") | .spec.template.spec.containers[0].image | contains("@sha256:")' "$render" >/dev/null
  yq -e 'select(.kind == "Deployment") | .spec.template.spec.containers[0].readinessProbe and .spec.template.spec.containers[0].livenessProbe' "$render" >/dev/null
  yq -e 'select(.kind == "PersistentVolumeClaim") | .spec.storageClassName and .spec.resources.requests.storage' "$render" >/dev/null
  yq -e 'select(.kind == "Ingress") | .spec.rules[0].host' "$render" >/dev/null
  python3 "$root/scripts/check-first-wave-resources.py" "$render"
done

grep -Fq 'vault-platform' "$root/platform/monitoring/templates/externalsecret.yaml"
test "$(yq -r 'select(.metadata.name == "default-deny") | .spec.policyTypes | join(",")' "$root/platform/monitoring/templates/networkpolicy.yaml")" = Ingress,Egress
test "$(yq -r '.kube-prometheus-stack.grafana.sidecar.alerts.enabled' "$root/platform/monitoring/values.yaml")" = true
for file in contactpoints policies rules storage-rules templates; do
  test -s "$root/platform/monitoring/files/alerting/$file.yaml"
done
grep -Fq 'grafana_alert: "1"' "$root/platform/monitoring/templates/grafana-alerting.yaml"
test -x "$root/scripts/bootstrap-monitoring-dns01-token.sh"
grep -Fq 'IFS= read -r api_token' "$root/scripts/bootstrap-monitoring-dns01-token.sh"
! grep -Fq 'http://hermes-argus:8644' "$root/platform/monitoring/files/alerting/contactpoints.yaml"
for uid in argus-webhook-incidents argus-webhook-deploys; do
  yq -e ".deleteContactPoints[] | select(.orgId == 1 and .uid == \"$uid\")" "$root/platform/monitoring/files/alerting/contactpoints.yaml" >/dev/null
done
container_expr=$(yq -r '.groups[].rules[] | select(.uid == "container-critical-down") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'and on() (max(up{instance="kepler",job="integrations/unix"}) == 1)' <<<"$container_expr"
test "$(yq -r '.groups[].rules[] | select(.uid == "k8s-statefulset-replicas-mismatch") | .for' "$root/platform/monitoring/files/alerting/rules.yaml")" = 15m
statefulset_expr=$(yq -r '.groups[].rules[] | select(.uid == "k8s-statefulset-replicas-mismatch") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'kube_statefulset_status_replicas_ready' <<<"$statefulset_expr"
grep -Fq 'kube_statefulset_replicas' <<<"$statefulset_expr"

host_absence_expr=$(yq -r '.groups[].rules[] | select(.uid == "host-metrics-absent") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'instance="apollo"' <<<"$host_absence_expr"
test "$(grep -c 'uid: host-systemd-unit-failed$' "$root/platform/monitoring/files/alerting/rules.yaml")" -eq 1
test "$(grep -c 'uid: host-systemd-unit-failed-maintenance$' "$root/platform/monitoring/files/alerting/rules.yaml")" -eq 1
maintenance_severity=$(yq -r '.groups[].rules[] | select(.uid == "host-systemd-unit-failed-maintenance") | .labels.severity' "$root/platform/monitoring/files/alerting/rules.yaml")
test "$maintenance_severity" = info
systemd_warning_expr=$(yq -r '.groups[].rules[] | select(.uid == "host-systemd-unit-failed") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'name!="nix-cache-builder.service"' <<<"$systemd_warning_expr"
grep -Fq 'name!="kindle-release-agent.service"' <<<"$systemd_warning_expr"
systemd_maintenance_expr=$(yq -r '.groups[].rules[] | select(.uid == "host-systemd-unit-failed-maintenance") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'name="nix-cache-builder.service"' <<<"$systemd_maintenance_expr"
grep -Fq 'name="kindle-release-agent.service"' <<<"$systemd_maintenance_expr"

alert_files=(
  "$root/platform/monitoring/files/alerting/rules.yaml"
  "$root/platform/monitoring/files/alerting/buzz-rules.yaml"
  "$root/platform/monitoring/files/alerting/recovery-rules.yaml"
  "$root/platform/monitoring/files/alerting/storage-rules.yaml"
  "$root/platform/monitoring/files/alerting/wazuh-rules.yaml"
  "$root/platform/monitoring/files/alerting/observation-rules.yaml"
)
unexpected_error_rules=$(yq -r '.groups[].rules[] | select(.uid != "datasource-prometheus-health" and .uid != "datasource-loki-health" and .execErrState != "KeepLast") | .uid' "${alert_files[@]}")
test -z "$unexpected_error_rules"
for spec in datasource-prometheus-health:prometheus datasource-loki-health:loki; do
  uid=${spec%%:*}
  datasource=${spec#*:}
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .execErrState" "${alert_files[@]}")" = Error
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .for" "${alert_files[@]}")" = 2m
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .data[] | select(.refId == \"A\") | .datasourceUid" "${alert_files[@]}")" = "$datasource"
done
test "$(yq -r '.policies[0].group_by | join(",")' "$root/platform/monitoring/files/alerting/policies.yaml")" = grafana_folder,alertname,datasource_uid
grep -Fq 'Additional instances omitted ({{ len .Alerts.Firing }} firing, {{ len .Alerts.Resolved }} resolved)' "$root/platform/monitoring/files/alerting/templates.yaml"

unhealthy_expr=$(yq -r '.groups[].rules[] | select(.uid == "container-unhealthy") | .data[] | select(.refId == "A") | .model.expr' "$root/platform/monitoring/files/alerting/rules.yaml")
grep -Fq 'container_health_unhealthy{host="discovery"}' <<<"$unhealthy_expr"
grep -Fq 'max by (host, name, project)' <<<"$unhealthy_expr"
test "$(yq -r '.groups[].rules[] | select(.uid == "container-unhealthy") | .for' "$root/platform/monitoring/files/alerting/rules.yaml")" = 5m
test "$(yq -r '.groups[].rules[] | select(.uid == "container-unhealthy") | .labels.severity' "$root/platform/monitoring/files/alerting/rules.yaml")" = warning

# Consumer-owned expectations must be loaded by the existing operator selector.
python3 - "$root" <<'PY'
import pathlib, subprocess, sys, tempfile, yaml
root = pathlib.Path(sys.argv[1])
chart = root / 'platform/monitoring'
def render(pairs):
    with tempfile.NamedTemporaryFile(mode='w', suffix='.yaml') as values:
        yaml.safe_dump({'hostIntegrity': {'expectedChecks': pairs}}, values)
        values.flush()
        return subprocess.run(['helm', 'template', 'monitoring', str(chart), '-f', values.name], text=True, capture_output=True)
pilot = [{'instance': 'endeavour', 'check': check} for check in ['signatures', 'store', 'av']]
assert yaml.safe_load((chart / 'values.yaml').read_text()).get('hostIntegrity', {}).get('expectedChecks') == pilot, 'pilot enrollment must contain only the three Endeavour checks'
for pairs in [[], pilot, [{'instance': 'orion', 'check': 'store'}, {'instance': 'orion', 'check': 'av'}]]:
    result = render(pairs)
    assert result.returncode == 0, result.stderr
    docs = [d for d in yaml.safe_load_all(result.stdout) if d]
    expectation = next(d for d in docs if d.get('kind') == 'PrometheusRule' and d['metadata']['name'] == 'monitoring-host-integrity-expectations')
    prometheus = next(d for d in docs if d.get('kind') == 'Prometheus')
    selector = prometheus['spec']['ruleSelector']['matchLabels']
    assert all(expectation['metadata']['labels'].get(k) == v for k, v in selector.items())
    assert prometheus['spec']['ruleNamespaceSelector'] == {}
    rules = expectation['spec']['groups'][0]['rules']
    assert all(r['record'] == 'host_integrity_expected' for r in rules)
    assert [(r.get('labels', {}).get('instance'), r.get('labels', {}).get('check')) for r in rules] == ([(p['instance'], p['check']) for p in pairs] or [(None, None)])
    # Evaluate actual generated recording rules, including the empty default.
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp)
        (path / 'rules.yaml').write_text(yaml.safe_dump(expectation['spec']))
        samples = [{'labels': f'host_integrity_expected{{instance="{p["instance"]}",check="{p["check"]}"}}', 'value': 1} for p in pairs]
        (path / 'tests.yaml').write_text(yaml.safe_dump({'rule_files': [str(path / 'rules.yaml')], 'tests': [{'interval': '1m', 'promql_expr_test': [{'expr': 'host_integrity_expected', 'eval_time': '1m', 'exp_samples': samples}]}]}))
        subprocess.run(['promtool', 'test', 'rules', str(path / 'tests.yaml')], check=True)
for pairs in [[{'instance': 'orion', 'check': 'unknown'}], [{'instance': 'bad"host', 'check': 'store'}], [{'instance': 'orion', 'check': 'store'}] * 2]:
    assert render(pairs).returncode != 0, f'invalid enrollment accepted: {pairs}'
PY

# S09B owns lifecycle health only; existing IaC drift notifications remain the finding owner.
for uid in homelab-iac-drift-execution-health homelab-iac-drift-delivery-health homelab-iac-drift-stale homelab-iac-drift-missing; do
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .noDataState" "${alert_files[@]}")" = OK
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .execErrState" "${alert_files[@]}")" = KeepLast
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .for" "${alert_files[@]}")" = 5m
  test "$(yq -r ".groups[].rules[] | select(.uid == \"$uid\") | .labels.severity" "${alert_files[@]}")" = warning
done
test "$(yq -r '.groups[] | select(.name == "homelab-iac-drift-health") | .rules | length' "$root/platform/monitoring/files/alerting/rules.yaml")" = 4

python3 "$root/tests/kepler-storage.py"
