# Wazuh alerts in Loki

Date: 2026-11-28
Status: implemented; verify the shipped ingress policy has synced before testing delivery

## Outcome and why

Wazuh stays the SIEM of record and the only syslog target. Rule-matched alerts
that Wazuh already writes to `alerts.json` now also reach Loki, so Grafana can
query network events next to host and cluster logs. Raw syslog does not go to
Loki, and `logall`/`logall_json` stay `no`.

## Cross-namespace delivery

`platform/monitoring/templates/networkpolicy.yaml` ships
`allow-wazuh-alerts-to-loki-gateway` in this branch: it selects the Loki gateway
pods and admits the Wazuh manager pods (`app: wazuh-manager`) on TCP 8080.
`allow-monitoring-runtime` keeps its empty pod selector, so the new policy is
the only cross-namespace allow.

Before testing delivery, confirm the policy synced:

```bash
kubectl -n monitoring get networkpolicy allow-wazuh-alerts-to-loki-gateway -o yaml
```

## Changes

- `platform/wazuh/config/alloy-alerts.alloy`: Alloy pipeline. Tails
  `/wazuh-logs/alerts/alerts.json`, parses JSON, drops lines without
  `rule.id`, exposes `rule_id`, `level` and `agent` labels, and writes to
  `http://loki-gateway.monitoring.svc.cluster.local/loki/api/v1/push` with
  `job="wazuh-alerts"`.
- `platform/wazuh/kustomization.yaml`: `wazuh-alerts-alloy` ConfigMap from
  that file.
- `platform/wazuh/patches.yaml`: `unifi-log-ship` sidecar on
  `wazuh-manager-master` only. It binds the existing `wazuh-manager-master`
  PVC read-only at `/wazuh-logs`, mounts the config read-only, sets CPU/memory
  requests and a 256Mi memory limit, and sets pod `restartPolicy: Always`.
- `platform/wazuh/networkpolicy.yaml`: one egress rule from the Wazuh
  namespace to the Loki gateway pods in `monitoring` on TCP 8080.
- `tests/wazuh-loki-alerts.sh`: render assertions for the sidecar, read-only
  mounts, config contents, fixed job label, network rule, and `logall` state.
  Registered in `scripts/validate.sh`.

Both managers run the sidecar. The master analyses centrally, but a worker
that handles agent events writes its own `alerts.json` on its own PVC, and
cluster sync does not copy those lines to the master, so a master-only shipper
missed those agents.

## What this proves

- The rendered manager StatefulSets (`wazuh-manager-master` and
  `wazuh-manager-worker`) both carry the sidecar, a read-only PVC mount at
  `/wazuh-logs`, a read-only config mount, and an explicit memory limit.
- The Alloy config parses and references `alerts.json`, not `archives.json`.
  `alloy fmt` validates the River syntax.
- A local `alloy run` with the same stages and `loki.echo` forwarded only the
  valid sample alert. It emitted `rule_id="504"`, `level="3"`,
  `agent="orion-canary"` and the event timestamp, and dropped a non-JSON line.
- Egress is limited to the Loki gateway pod port. The existing deny-all policy
  still applies to every other destination.
- Graph construction, not delivery, is proven. Confirm
  `allow-wazuh-alerts-to-loki-gateway` has synced, then check the stream.
- Both `master.conf` and `worker.conf` keep `logall` and `logall_json` at `no`.


## What this does not prove

- Every Wazuh event reaches Loki. Only alerts that Wazuh already writes to
  `alerts.json` are shipped. Raw event archiving needs `logall_json: yes` and
  a separate storage/cost decision.
- Whether a worker ever writes alerts in this topology. The sidecar is present
  on both managers and idles when that file stays empty.
- Loki accepts the labels without creating an excessive series count. `agent`
  and `rule_id` cardinality follows the enrolled agents and rule set. Check
  Loki series counts after the first day.
- Wazuh indexer, dashboard and notification delivery are unchanged. This
  slice adds a consumer; it does not alter Wazuh routing.
- The pipeline was not run against a live `alerts.json`. Tests assert rendered
  configuration; runtime proof needs the recipe below.

## Verification recipe

1. Confirm both sidecars are ready and their logs are clean. Manager alerts
   left only in the worker's own file never reach Loki through the master:

   ```bash
   for pod in wazuh-manager-master-0 wazuh-manager-worker-0; do
     kubectl --context homelab -n wazuh get pod "$pod" \
       -o jsonpath='{range .spec.containers[*]}{.name}{"\n"}{end}'
     kubectl --context homelab -n wazuh logs "$pod" -c unifi-log-ship --tail=50
   done
   ```

2. Read the last alert each manager wrote. A worker with an empty file has
   nothing to ship, and that is expected; a worker with alerts must show them
   in Loki.

   ```bash
   for pod in wazuh-manager-master-0 wazuh-manager-worker-0; do
     echo "== $pod"
     n=$(kubectl --context homelab -n wazuh exec "$pod" -c wazuh-manager -- \
           sh -c 'wc -l < /var/ossec/logs/alerts/alerts.json')
     echo "alerts: $n"
     [ "$n" = 0 ] && { echo "no local alerts; nothing to ship"; continue; }
     kubectl --context homelab -n wazuh exec "$pod" -c wazuh-manager -- \
       tail -n 1 /var/ossec/logs/alerts/alerts.json \
       | jq '{id, timestamp, rule_id: .rule.id, level: .rule.level, manager: .manager.name, agent: .agent.name}'
   done
   ```

   `wc -l < file` keeps the count as the only output; a file operand would
   append the filename and break any parse of the same line.

3. Query Loki through the gateway:

   ```bash
   kubectl --context homelab -n monitoring port-forward svc/loki-gateway 8080:80
   curl -sG http://127.0.0.1:8080/loki/api/v1/query_range \
     --data-urlencode 'query={job="wazuh-alerts"}' \
     --data-urlencode 'limit=5' \
     | jq -r '.data.result[].stream | @json'
   ```

   Expected stream labels (at least these): `job="wazuh-alerts"`,
   `rule_id="<rule.id>"`, `level="<rule.level>"`, `agent="<agent.name>"`.
   Alloy also adds `filename="/wazuh-logs/alerts/alerts.json"` from `__path__`.

   To attribute an entry to the manager that wrote it, parse the line instead
   of relying on a pod label (the pipeline does not add one):

   Take the alert `id` and `timestamp` printed in step 2 for a **fresh**
   worker alert, then query a window that covers that timestamp and require
   the same id:

   ```bash
   ID=<id from step 2>
   TS=<timestamp from step 2>
   MGR=<manager from step 2>
   START=$(date -u -d "$TS" +%s)000000000
   END=$(date -u -d "$TS + 5 minutes" +%s)000000000
   curl -sG http://127.0.0.1:8080/loki/api/v1/query_range \
     --data-urlencode "query={job=\"wazuh-alerts\"} | json | manager_name=\"$MGR\" | id=\"$ID\"" \
     --data-urlencode "start=$START" --data-urlencode "end=$END" \
     --data-urlencode 'limit=5' \
     | jq -r '.data.result[].values[][1]'
   ```

   Using the manager name recorded from the same alert avoids a false
   "not forwarding" verdict when the worker's reported name differs from the
   pod name. Requiring the id inside a window anchored to that alert avoids
   passing on an older entry, and avoids a false failure when the local alert
   falls outside a default query range. If the worker has this alert locally and
   the query returns nothing, its shipper is not forwarding.

4. In Grafana Explore, select the Loki datasource and run:

   ```logql
   {job="wazuh-alerts"}
   {job="wazuh-alerts", rule_id="5710"}
   sum(count_over_time({job="wazuh-alerts"}[5m]))
   ```

## Decisions and limits

- The Alloy pin is `platform/alloy-metrics`'s mirrored
  `grafana/alloy:v1.21.2@sha256:89a5…b18`. `platform/monitoring/values.yaml`
  only pins the Grafana sidecar and Prometheus Operator images; it has no
  Alloy image.
- `restartPolicy: Always` is on the pod spec. Kubernetes rejects that field on
  a regular container; only native-sidecar init containers accept it there.
- Alloy positions live under `/tmp/alloy` inside the container, so a restart
  re-reads `alerts.json` from the start. The timestamp stage keeps the Wazuh
  event time, so a re-read is bounded instead of looking like fresh traffic:
  Loki suppresses only an immediately repeated line, re-ingests entries within
  roughly `max_chunk_age/2` (about one hour) and rejects older ones as
  `too_far_behind`. Expect a small duplicate window after a restart. Persisting
  positions would need a writable volume, which this slice forbids.
- The config is mounted with `subPath`, so kubelet does not refresh it. A
  pipeline change requires deleting both manager pods
  (`wazuh-manager-master-0` and `wazuh-manager-worker-0`); restarting only the
  master leaves the worker on the old pipeline. A reloader is not worth a
  second process here.
- This repository has no `docs/audits/` directory, so this one-pager follows
  the existing flat `docs/` convention.

## Rollback

Revert the change and sync the previous published revision. Removing the
sidecar returns the manager pod to its prior single-container shape. Wazuh
configuration is untouched, so no Wazuh data migration or reindex is needed.
The extra NetworkPolicy rule is inert without the sidecar and can stay or be
removed with the same revert.
