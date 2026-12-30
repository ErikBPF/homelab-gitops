# UniFi receipt diagnosis

Seed — “do fixes on subagents. Also create a subagent to improve argus flow”

At homelab-gitops 7ff05e2 on 2026-12-30, the Kepler relay forwarded
ordinary UDM messages and Wazuh decoded events without drops. The existing
critical rule only measures CEF. Preserve that threshold and distinguish
ordinary receipts in the diagnosis. No relay restart or live deployment.

The owner checks in `bash tests/wazuh-loki-alerts.sh && echo PASS` cover
“Count routine UniFi syslog separately” beside platform/wazuh/config/unifi.xml
and “Routine syslog cannot clear a missing CEF feed” beside
platform/monitoring/files/alerting/wazuh-rules.yaml. Both scenarios live
in unifi.feature in their respective directories. Static render checks
cannot establish delivery. Test the parser separately using synthetic
headers with wazuh-logtest.

## Evidence and review

The Kepler sample counted 310 datagrams in 165 seconds with no CEF
header in the inspected prefix. The worker last wrote rule 100110 at
00:38 UTC. No raw event was retained by the sample. This leaves CEF
availability unresolved. An appliance can be quiet.

The focused check first failed on the missing ordinary receipt and
then on the missing diagnostic query. It passed after both changes.
The independent first read found no blocker and requested checks of
the shipper and summary. Wazuh 4.14.7 logtest produced 100111 for
the repeated-hostname sample and 100110 for CEF. Local Alloy emitted
the synthetic 100111 entry to loki.echo and dropped the event without
a rule ID. The Go template test rendered positive, zero and absent D.
These are direct checks, with no Gherkin runner.

Both Wazuh shell contracts, the Grafana Go template test and the
monitoring contract passed after fetching the pinned chart dependencies
and providing promtool via nixpkgs#prometheus.cli. No production
configuration was changed. Follow the rollout and rollback instructions
in [the runbook](wazuh-monitoring.md#unifi-ingestion). Verify the new
receipt in Loki after rollout and check gateway CEF output independently.

A further negative test found that retaining the syslog priority prefix
prevented pre-decoding in logtest. The optional full header now uses PCRE2
hex escapes for the brackets because Wazuh did not match XML entities.
Both pre-decoded and priority-prefixed fixtures now match in logtest.

## Review and revision

Review of draft tree `93a3e61f` confirmed that query D is diagnostic
and that rule 100110 alone drives the alert. Restored the full removal
procedure alongside the narrower rollback. The change does not establish
whether the gateway emits CEF during quiet periods or how a priority-prefixed
CEF message would be decoded. Inspect actual gateway output before
changing the existing CEF matcher.
