# UniFi ingestion and Discord validation

The [request](behavior.md) follows a silent syslog failure. At 27ff04e the
worker accepted the relay address but had no UniFi-specific alert. The
[worker example](../../../platform/wazuh/config/unifi.feature) and
[monitoring example](../../../platform/monitoring/files/alerting/unifi.feature)
are drafts with separate checks in tests/wazuh-loki-alerts.sh.

The baseline failed the worker mount check and then the missing alert check.
The pinned 4.14.7 manager ran with no external network, the repository worker
config and a loopback sender in place of the bridge address. Without the rule,
the fixture produced no receipt. With the rule, repeated UniFi CEF produced two
receipts over a minute. Neither contained the raw log. The unrelated messages
did not produce receipts. Both Wazuh contracts and just test passed.

The candidate query against live Loki returned zero while other Wazuh activity
was present. See the [runbook](../../wazuh-monitoring.md#unifi-ingestion).
A live positive result still needs actual UniFi delivery. The Kepler reboot is
excluded. Roll out the rule and alert together. Expect an incident until the
relay is active and receives traffic.

## Discord drill on 2026-12-26

A synthetic Grafana rule entered firing state and routed to discord at
21:28 UTC. It was inactive by 21:31. The Discord notification counter moved
from 136 to 137 to 138. Cleanup returned HTTP 204 at 21:33 UTC and the hashes
of the original 83 rule definitions matched. Counters do not prove individual
message receipt. No production alert was changed for the drill.

## Review

Independent review found a test gap. The render check now requires PCRE2 on
both fields and covers both intact and predecoded CEF prefixes. Future changes
to the mounted XML require a worker rollout because the ConfigMap name is
stable and the mount uses subPath.
