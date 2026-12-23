# UniFi syslog delivery

The [seed](behavior.md) accepts a dedicated local UDP path. At 7b9b2b5 the shared Service routes across nodes. Kepler 708043a6 distributes packets to every worker. Wazuh rejected 10.42.2.1 while Kepler received traffic from 192.168.10.1. Packet attribution is inferred.

The platform module owns platform/wazuh/syslog.feature beside exposure.yaml. The worker owns config/syslog.feature beside worker.conf. Run bash tests/wazuh-contract.sh to check the rendered ports, policy and trust boundary. Kepler owns forwarding and sender restrictions. These examples are draft Gherkin with separate executable checks.

## Implementation and review, 2026-12-23

The original render failed the new Service assertion, then failed the exact worker allowlist assertion. The revised render passes both Wazuh shell suites. Review added a NetworkPolicy check. The worker mounts worker.conf by subPath, so the pod template annotation triggers a rollout. Existing TCP paths remain on 31514 and 31515. Kepler uses UDP 30515 and probes TCP 30516 on the same Local Service. The probe checks the agent listener and endpoint placement. It cannot prove CEF decoding.

## Coordinated cutover

1. Publish and pin the reviewed GitOps revision first. Confirm both new NodePorts are still free. Prepare the matching Kepler generation before syncing Wazuh. Schedule a maintenance window. Removing 30514 interrupts old syslog forwarding and restarting the single worker temporarily disconnects agents.
2. Sync the approved Wazuh revision. Check worker rollout, the mounted allowlist and the ready node in the wazuh-syslog EndpointSlice. From Kepler, verify only that node accepts TCP 30516.
3. Activate the matching Kepler generation. Confirm nginx released UDP 5514 and wazuh-syslog owns the VIP. Confirm a known UniFi CEF event is decoded, warning 1213 stops increasing for this stream and Orion reconnects. Record the cutover time and run `just verify-wazuh-agent-canary` with the homelab context. Its log window can contain old alerts. Require an Orion SSH event timestamped after the cutover, or run `just probe-wazuh-agent-canary` when authorized. Repeat the freshness check after an authorized reschedule.
4. If delivery fails, restore the previous GitOps revision and Kepler generation together. Verify Orion and the old listener. Rollback restores the previous rejection risk. UDP datagrams lost during transition cannot be replayed by this relay.

No publication, live sync, activation or cluster failover was performed.

The full GitOps suite passed with `just test` using the repository-pinned validation tools. This checks rendered configuration and local contracts only.
