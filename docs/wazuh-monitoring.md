# Wazuh endpoint monitoring

The `wazuh-orion-agent-unavailable` Grafana rule monitors the only currently
configured endpoint agent. It fires after five minutes when Orion's
`podman-wazuh-agent.service` is inactive or its active-state metric disappears.
It uses existing host telemetry and the critical Discord notification route.
An active process is not proof that the manager receives or indexes events.

When it fires:

1. Check Orion's agent and `wazuh-agent-vault` dependency with the Desktop
   repository's service diagnostics. Do not print environment files or keys.
2. Check the manager roster using `kubectl --context homelab -n wazuh exec
   wazuh-manager-master-0 -- /var/ossec/bin/agent_control -l`.
3. Repair through `desktop-nixos`, then verify a fresh host event reaches the
   manager and alert index. Verify notification delivery separately.
4. If the metric is missing, inspect Orion's Alloy collector and Prometheus
   ingestion before concluding that the agent stopped.

Do not suppress the rule just because the dashboard responds. Its TCP health
checks cannot detect absent endpoint telemetry. Other fleet nodes are not
covered by this rule; extend the expected agent roster as they are enrolled.
UniFi raw-event ingestion and decoder coverage require their own evidence.

Validate rule behavior with `tests/monitoring-promql.py` and rendering with
`tests/monitoring-contract.sh`. Publish the reviewed revision before using
`just sync <full-commit-sha> monitoring`; verify the Application and Grafana
rule state after sync. Reverting the rule requires adding its UID to
`deleteRules`, because Grafana does not prune deleted file-provisioned rules.

Enrollment trust ownership and the S06/S07 boundary are recorded in
[the Wazuh enrollment trust receipt](../platform/wazuh/ENROLLMENT-TRUST.md).

## UniFi ingestion

A level 3 Wazuh receipt (rule 100110) records that the worker recognized a
UniFi OS, Network or Protect CEF header from Kepler. The rule omits the raw
message and limits repeated matches to one per minute. The existing Alloy
shipper uses the event timestamp. The receipt does not count traffic, prove
complete delivery or classify the event.

Rule 100111 recognizes routine `ubios-udapi-server` messages from the same
relay. The gateway repeats the hostname after the syslog header. Wazuh
may strip the first hostname and timestamp or retain the priority-prefixed
header. The rule accepts either form. This diagnostic receipt
uses the same rate limit and omits the raw message. A positive count in
query D proves some routine messages arrived. Zero can also mean the
message format changed or the appliance was quiet. Only CEF receipts
can clear the alert.

Grafana checks `sum(count_over_time({job="wazuh-alerts",rule_id="100110"}[15m])) or vector(0)`
every minute. Zero for five consecutive minutes pages the incidents channel.
Allow about 20 minutes after the last event. A quiet appliance can also trigger
the alert. Check Loki health independently if evaluation errors occur.

1. Check that UniFi is sending CEF to Kepler on UDP 5514. The old nginx route
   to 30514 cannot reach the local Service. Confirm wazuh-syslog owns the socket.
2. Check the ready worker EndpointSlice, its local TCP probe on 30516 and UDP
   forwarding to 30515. TCP reachability alone cannot prove syslog ingestion.
3. Look for a fresh rule 100110 in the worker's alerts.json. If present but
   missing in Loki, inspect the worker Alloy sidecar and Loki ingestion. Keep
   raw event archiving disabled.
4. Verify a new receipt and a healthy, normal Grafana evaluation before closing.
   The alert should remain active if the new Kepler relay has not booted yet.

The ConfigMap uses a subPath mount. Roll the worker after future XML changes.
To roll back the diagnostic, revert query D, the annotation and rule 100111
together and roll the worker. Worker replacement briefly disconnects agents.

To remove UniFi monitoring entirely, retire the alert UID in `deleteRules`
and remove the mount and XML file together.
