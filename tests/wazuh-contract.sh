#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app=$root/platform/wazuh
render=$(mktemp)
trap 'rm -f "$render"' EXIT
kubectl kustomize "$app" >"$render"

# Slow cold starts must not be killed by steady-state liveness checks.
indexer='select(.kind == "StatefulSet" and .metadata.name == "wazuh-indexer") | .spec.template.spec.containers[] | select(.name == "wazuh-indexer")'
yq -o=json "$indexer" "$render" | jq -e '
  .startupProbe == {tcpSocket: {port: "indexer-rest"}, periodSeconds: 10, timeoutSeconds: 1, failureThreshold: 60}
  and .livenessProbe == {tcpSocket: {port: "indexer-rest"}, initialDelaySeconds: 60}
  and .readinessProbe == {tcpSocket: {port: "indexer-rest"}, initialDelaySeconds: 30}
' >/dev/null

test "$(yq -r '.spec.project' "$root/clusters/kepler/apps/wazuh.yaml")" = platform
test "$(yq -r 'select(.metadata.name == "platform") | .spec.namespaceResourceWhitelist[] | select(.group == "traefik.io" and .kind == "ServersTransport") | .kind' "$root/clusters/kepler/apps/projects.yaml")" = ServersTransport
expected_ignored_paths=$(printf '%s\n' \
  '.spec.template.spec.serviceAccount' \
  '.spec.volumeClaimTemplates[]?.apiVersion' \
  '.spec.volumeClaimTemplates[]?.kind' \
  '.spec.volumeClaimTemplates[]?.spec.volumeMode' \
  '.spec.volumeClaimTemplates[]?.status' | sort)
actual_ignored_paths=$(yq -r '.spec.ignoreDifferences[] | select(.group == "apps" and .kind == "StatefulSet" and .name == null) | .jqPathExpressions[]' "$root/clusters/kepler/apps/wazuh.yaml" | sort)
test "$actual_ignored_paths" = "$expected_ignored_paths"
grep -Fq 'wazuh.yaml' "$root/clusters/kepler/apps/kustomization.yaml"
grep -Fq 'v4.14.7' "$app/UPSTREAM.md"
grep -Fq '14f78b70ba553db2e3c0b3d1c013bde4d306a911' "$app/UPSTREAM.md"

for workload in wazuh-indexer wazuh-manager-master wazuh-manager-worker wazuh-dashboard; do
  image=$(yq -r "select((.kind == \"Deployment\" or .kind == \"StatefulSet\") and .metadata.name == \"$workload\") | .spec.template.spec.containers[] | select(.name != \"volume-mount-hack\") | .image" "$render")
  [[ $image == *@sha256:* ]]
done
if grep -En 'privileged: true|increase-the-vm-max-map-count' "$render"; then
  echo 'Wazuh rendered a privileged sysctl container' >&2
  exit 1
fi

for tuple in 'wazuh-agent-ingest TCP 1514 31514' 'wazuh-registration TCP 1515 31515' 'wazuh-syslog UDP 5514 30515' 'wazuh-syslog TCP 1514 30516'; do
  read -r service protocol port node_port <<<"$tuple"
  yq -e "select(.kind == \"Service\" and .metadata.name == \"$service\") | .spec.type == \"NodePort\" and (.spec.ports[] | select(.protocol == \"$protocol\" and .port == $port and .nodePort == $node_port))" "$render" >/dev/null
done

yq -o=json 'select(.kind == "Service")' "$render" | jq -es '
  map({key: .metadata.name, value: .spec}) | from_entries |
  .["wazuh-syslog"] as $udp |
  $udp.externalTrafficPolicy == "Local" and
  $udp.selector == {"app":"wazuh-manager","node-type":"worker"} and
  ($udp.ports | all(.port == .targetPort)) and
  ([.["wazuh-agent-ingest"], .["wazuh-registration"]] |
    all((.externalTrafficPolicy // "Cluster") == "Cluster" and (.ports | length == 1)))
' >/dev/null
yq -o=json 'select(.kind == "NetworkPolicy" and .metadata.name == "allow-runtime")' "$render" |
  jq -e '[.spec.ingress[] | select(any(.ports[]?; .protocol == "UDP" and .port == 5514)) |
    .from[]] == [{"ipBlock":{"cidr":"10.250.0.1/32"}}]' >/dev/null
yq -r 'select(.metadata.name == "wazuh-conf") | .data["worker.conf"]' "$render" |
  python3 -c 'import sys, xml.etree.ElementTree as ET
root = ET.fromstring("<root>" + sys.stdin.read() + "</root>")
assert [e.text for e in root.findall(".//remote[connection=\"syslog\"]/allowed-ips")] == ["10.250.0.1"]'

for secret in indexer-certs dashboard-certs wazuh-api-cred wazuh-authd-pass wazuh-cluster-key dashboard-cred indexer-cred; do
  test "$(yq -r "select(.kind == \"ExternalSecret\" and .spec.target.name == \"$secret\") | .spec.secretStoreRef.name" "$render")" = vault-platform
done
test "$(yq -r 'select(.kind == "Ingress") | .spec.rules[0].host' "$render")" = wazuh.homelab.pastelariadev.com
test "$(yq -r 'select(.kind == "Service" and .metadata.name == "dashboard") | .metadata.annotations."traefik.ingress.kubernetes.io/service.serverstransport"' "$render")" = wazuh-dashboard@kubernetescrd
test "$(yq -r 'select(.kind == "ServersTransport" and .metadata.name == "dashboard") | .spec.serverName' "$render")" = dashboard
test "$(yq -r 'select(.kind == "ServersTransport" and .metadata.name == "dashboard") | .spec.rootCAs[0].secret' "$render")" = dashboard-certs
test "$(yq -r 'select(.kind == "ExternalSecret" and .metadata.name == "dashboard-certs") | .spec.target.template.data."ca.crt"' "$render")" = '{{ index . "root-ca.pem" }}'
test "$(yq -r 'select(.kind == "Service" and .metadata.name == "dashboard") | .spec.type' "$render")" = ClusterIP
test "$(yq -r 'select(.kind == "NetworkPolicy" and .metadata.name == "default-deny") | .spec.policyTypes | join(",")' "$render")" = Ingress,Egress
for tuple in 'wazuh-indexer nfs-slow 30Gi' 'wazuh-manager-master nfs-fast 5Gi' 'wazuh-manager-worker nfs-fast 5Gi'; do
  read -r workload storage_class size <<<"$tuple"
  test "$(yq -r "select(.kind == \"StatefulSet\" and .metadata.name == \"$workload\") | .spec.volumeClaimTemplates[].spec | (.accessModes | join(\",\")) + \" \" + .storageClassName + \" \" + .resources.requests.storage" "$render")" = "ReadWriteOnce $storage_class $size"
done
python3 "$root/scripts/check-first-wave-resources.py" "$render"

# Orion pins the public authd certificate persisted in this master PVC. Moving
# enrollment or replacing /var/ossec/etc requires a coordinated trust-pin review.
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-master") | .spec.replicas' "$render")" = 1
test "$(yq -r 'select(.kind == "StatefulSet" and .metadata.name == "wazuh-manager-master") | .spec.template.spec.containers[] | select(.name == "wazuh-manager") | .volumeMounts[] | select(.mountPath == "/var/ossec/etc") | .name + " " + .subPath' "$render")" = 'wazuh-manager-master wazuh/var/ossec/etc'
python3 - "$render" <<'PY'
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
import yaml

resources = list(yaml.safe_load_all(Path(sys.argv[1]).read_text()))
registration = next(r for r in resources if r and r.get('kind') == 'Service' and r['metadata']['name'] == 'wazuh-registration')
master = next(r for r in resources if r and r.get('kind') == 'StatefulSet' and r['metadata']['name'] == 'wazuh-manager-master')
selector = registration['spec']['selector']
assert selector == {'app': 'wazuh-manager', 'node-type': 'master'}
assert selector.items() <= master['spec']['template']['metadata']['labels'].items()
pod = master['spec']['template']['spec']
container = next(c for c in pod['containers'] if c['name'] == 'wazuh-manager')
password = next(m for m in container['volumeMounts'] if m['name'] == 'wazuh-authd-pass')
assert password['mountPath'] == '/wazuh-config-mount/etc/authd.pass'
assert password['subPath'] == 'authd.pass' and password['readOnly'] is True
volume = next(v for v in pod['volumes'] if v['name'] == password['name'])
assert volume['secret']['secretName'] == 'wazuh-authd-pass'

config_mount = next(m for m in container['volumeMounts'] if m['mountPath'] == '/wazuh-config-mount/etc/ossec.conf')
assert config_mount['name'] == 'config' and config_mount['subPath'] == 'master.conf'
assert config_mount['readOnly'] is True
config_volume = next(v for v in pod['volumes'] if v['name'] == config_mount['name'])
assert config_volume['configMap']['name'] == 'wazuh-conf'
rendered_config = next(r for r in resources if r and r.get('kind') == 'ConfigMap' and r['metadata']['name'] == config_volume['configMap']['name'])
persistent_mount = next(m for m in container['volumeMounts'] if m['mountPath'] == '/var/ossec/etc')
assert persistent_mount['name'] in {claim['metadata']['name'] for claim in master['spec']['volumeClaimTemplates']}
root = ET.fromstring('<config>' + rendered_config['data'][config_mount['subPath']] + '</config>')
auth = root.find('ossec_config/auth')
assert auth.findtext('ssl_manager_cert') == '/var/ossec/etc/sslmanager.cert'
assert auth.findtext('ssl_manager_key') == '/var/ossec/etc/sslmanager.key'
assert auth.findtext('use_password') == 'yes'
# Enrollment breaks silently if authd is off or listens elsewhere than the
# Service forwards to.
assert auth.findtext('disabled') == 'no'
assert auth.findtext('port') == '1515'
authd = next(p for p in registration['spec']['ports'] if p['name'] == 'registration')
assert authd['port'] == 1515
assert authd['targetPort'] == 1515
PY
