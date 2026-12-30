#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app=$root/platform/wazuh
render=$(mktemp)
trap 'rm -f "$render"' EXIT
kubectl kustomize "$app" >"$render"

sidecar='select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-master") | .spec.template.spec.containers[] | select(.name == "unifi-log-ship")'

# Every alert-writing manager runs the shipper. A worker handling agent events
# writes to its own alerts.json on its own PVC; cluster sync does not copy it.
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-master") | .spec.template.spec.restartPolicy' "$render")" = Always
test "$(yq -r "$sidecar | .name" "$render")" = unifi-log-ship
test "$(yq -r "$sidecar | .resources.limits.memory" "$render")" = 256Mi
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-worker") | .spec.template.spec.containers[] | select(.name == "unifi-log-ship") | .name' "$render")" = unifi-log-ship
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-worker") | .spec.template.spec.containers[] | select(.name == "unifi-log-ship") | .volumeMounts[] | select(.name == "wazuh-manager-worker") | .readOnly' "$render")" = true

# Reuse the Alloy pin already mirrored for alloy-metrics.
alloy_digest=$(yq -r '.alloy.image.digest' "$root/platform/alloy-metrics/values.yaml")
image=$(yq -r "$sidecar | .image" "$render")
[[ $image == *@$alloy_digest ]]

# No writable mounts: config read-only, alert log read-only on a distinct path.
mounts=$(yq -o=json "$sidecar | .volumeMounts" "$render")
jq -e 'length > 0 and all(.[]; .readOnly == true)' <<<"$mounts" >/dev/null
jq -e 'any(.[]; .name == "wazuh-manager-master" and .mountPath == "/wazuh-logs" and .readOnly == true)' <<<"$mounts" >/dev/null
jq -e 'any(.[]; .name == "wazuh-alerts-alloy" and .mountPath == "/etc/alloy/config.alloy" and .readOnly == true)' <<<"$mounts" >/dev/null
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-master") | .spec.template.spec.volumes[] | select(.name == "wazuh-alerts-alloy") | .configMap.name' "$render")" = wazuh-alerts-alloy

# ConfigMap carries the pipeline: alerts.json only, labels, drop, fixed job.
test "$(yq -r 'select(.kind == "ConfigMap" and .metadata.name == "wazuh-alerts-alloy") | .metadata.namespace' "$render")" = wazuh
config=$(yq -r 'select(.kind == "ConfigMap" and .metadata.name == "wazuh-alerts-alloy") | .data["config.alloy"]' "$render")
grep -Fq '/wazuh-logs/alerts/alerts.json' <<<"$config"
grep -Fq 'rule.id' <<<"$config"
grep -Fq 'rule.level' <<<"$config"
grep -Fq 'agent.name' <<<"$config"
grep -Fq 'stage.json' <<<"$config"
grep -Fq 'stage.drop' <<<"$config"
grep -Fq 'stage.match' <<<"$config"
grep -Fq 'action   = "drop"' <<<"$config"
grep -Fq 'stage.labels' <<<"$config"
grep -Fq 'stage.timestamp' <<<"$config"
grep -Eq 'source[[:space:]]*=[[:space:]]*"rule_id"' <<<"$config"
grep -Eq 'expression[[:space:]]*=[[:space:]]*"\^\$"' <<<"$config"
grep -Eq 'format[[:space:]]*=[[:space:]]*"2006-01-02T15:04:05\.000-0700"' <<<"$config"
grep -Eq 'rule_id[[:space:]]*=[[:space:]]*""' <<<"$config"
grep -Eq 'level[[:space:]]*=[[:space:]]*""' <<<"$config"
grep -Eq 'agent[[:space:]]*=[[:space:]]*""' <<<"$config"
grep -Fq 'http://loki-gateway.monitoring.svc.cluster.local/loki/api/v1/push' <<<"$config"
grep -Fq 'job = "wazuh-alerts"' <<<"$config"
if grep -Fq 'archives.json' <<<"$config"; then
  echo 'Alloy config must not tail archives.json' >&2
  exit 1
fi

# Minimal egress: the manager may reach the Loki gateway pod port, nothing new.
yq -o=json 'select(.kind == "NetworkPolicy" and .metadata.name == "allow-runtime")' "$render" | jq -e '
  any(.spec.egress[];
    any(.to[]?;
      .namespaceSelector.matchLabels."kubernetes.io/metadata.name" == "monitoring"
      and .podSelector.matchLabels."app.kubernetes.io/name" == "loki"
      and .podSelector.matchLabels."app.kubernetes.io/component" == "gateway")
    and any(.ports[]?; .port == 8080 and .protocol == "TCP"))
' >/dev/null

# Shipping alerts must not turn on the raw archive.
for conf in master.conf worker.conf; do
  content=$(yq -r "select(.kind == \"ConfigMap\" and .metadata.name == \"wazuh-conf\") | .data[\"$conf\"]" "$render")
  grep -Fq '<logall>no</logall>' <<<"$content"
  grep -Fq '<logall_json>no</logall_json>' <<<"$content"
  if grep -Fq '<logall>yes</logall>' <<<"$content" || grep -Fq '<logall_json>yes</logall_json>' <<<"$content"; then
    echo "$conf enables raw event archiving" >&2
    exit 1
  fi
done

# Cross-namespace delivery: monitoring is deny-by-default for ingress from other
# namespaces, so without this policy the sidecar runs but its pushes are dropped.
policy=$root/platform/monitoring/templates/networkpolicy.yaml
grep -Fq 'name: allow-wazuh-alerts-to-loki-gateway' "$policy"
grep -Fq 'kubernetes.io/metadata.name: wazuh' "$policy"
# The peer must be the manager pods, not the whole Wazuh namespace.
grep -Fq 'podSelector: {matchLabels: {app: wazuh-manager}}' "$policy"
grep -Fq 'port: 8080' "$policy"

# A dedicated rule ID proves receipt at the worker, independent of agent traffic.
yq -e 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-worker") |
  .spec.template.spec.containers[] | select(.name == "wazuh-manager") |
  .volumeMounts[] | select(.name == "config" and .subPath == "unifi.xml" and
    .mountPath == "/var/ossec/ruleset/rules/100110-unifi.xml" and .readOnly == true)' "$render" >/dev/null
yq -r 'select(.kind == "ConfigMap" and .metadata.name == "wazuh-conf") | .data["unifi.xml"]' "$render" |
  python3 -c 'import re, sys, xml.etree.ElementTree as ET
cef, routine = ET.parse(sys.stdin).findall("rule")
for rule, number in ((cef, "100110"), (routine, "100111")):
    assert rule.attrib == {"id":number, "level":"3", "ignore":"60"}
    assert rule.findtext("options") == "no_full_log"
    for field in ("location", "match"):
        assert rule.find(field).get("type") == "pcre2"
    assert re.fullmatch(rule.findtext("location"), "10.250.0.1")
    assert not re.search(rule.findtext("location"), "10.250.0.10")
pattern = cef.findtext("match")
for product in ("Network", "Protect", "OS"):
    for prefix in ("CEF:", ""):
        assert re.search(pattern, prefix + "0|Ubiquiti|UniFi " + product + "|1|2|test|3|")
assert not re.search(pattern, "CEF:0|Other|UniFi OS|1|2|test|3|")
pattern = routine.findtext("match")
assert re.search(pattern, "UDM ubios-udapi-server[123]: example")
assert re.search(pattern, "<14>Dec 30 14:00:22 UDM UDM ubios-udapi-server[123]: example")
assert not re.search(pattern, "UDM other[123]: example")
assert not re.search(pattern, "CEF:0|Ubiquiti|UniFi OS|1|2|test|3|")'

yq -o=json '.groups[].rules[] | select(.uid == "wazuh-unifi-ingestion-silent")' \
  "$root/platform/monitoring/files/alerting/wazuh-rules.yaml" | jq -e '
  .for == "5m" and .noDataState == "Alerting" and .labels.severity == "critical" and
  .data[0].datasourceUid == "loki" and
  .data[0].model.expr == "sum(count_over_time({job=\"wazuh-alerts\",rule_id=\"100110\"}[15m])) or vector(0)" and
  .data[2].model.conditions[0].evaluator == {"type":"lt","params":[1]} and
  .condition == "C" and .data[1].model.expression == "A" and .data[2].model.expression == "B" and
  .data[3].refId == "D" and .data[3].model.instant and
  .data[3].model.expr == "sum(count_over_time({job=\"wazuh-alerts\",rule_id=\"100111\"}[15m])) or vector(0)" and
  (.annotations.summary | contains(".Values.D"))' >/dev/null
