# Alert response

Grafana rules, delivery and inventory belong to `homelab-gitops`. Start with
`just grafana-alert-status` here and the notification's Rule link. An unavailable
inventory is a monitoring failure, never an empty queue.

Notifications show curated conditions, severity, available host/cluster identity,
and UTC firing/end times. `since` is the firing timestamp, not the underlying
failure's beginning; each rule also has an evaluation interval and pending period.
The title counts the complete group; the body shows up to four firing and two
resolved instances. Open Rule for omitted instances, evaluated values, thresholds,
pending periods, and state history. Security-event values stay inside their
authorized diagnostic source.

Resolved means Grafana stopped firing. It does not prove that a backup succeeded,
that a workload recovered, or that telemetry is present: a missing series or rule
change can also stop an instance. Check the producer and fresh metrics before
closing. An OOM/authentication event leaving its lookback window does not undo it.

| Rule family | Impact / owner | First safe check |
|---|---|---|
| Container health, restarts, missing Docker identity | Workload or exporter failure; `servarr` for Discovery/legacy Compose, `desktop-nixos` for host exporters | Check host and exporter reachability, then the named container. Missing telemetry does not establish workload failure. |
| Host metrics, memory, OOM, load, swap, inodes, filesystem capacity/prediction; Voyager scrape/storage | Host reliability or exhausted capacity; `desktop-nixos` | Check the named host's Alloy/node exporter and recent journal; inspect memory/load or `df -h` / `df -i`. Predictions describe a trend, not a scheduled outage. Never prune or delete data directly from the alert. |
| systemd failed / security control inactive | Named job failed or control unavailable; host unit owner in `desktop-nixos` or `servarr` | On the named host inspect `systemctl status UNIT` and `journalctl -u UNIT`; inspect a user unit with `--user` when applicable. Fix the cause before restarting; `reset-failed` alone is not recovery. |
| AdGuard, cloudflared, LiteLLM scrape; Pangolin redundancy; Buzz relay | Service telemetry unavailable or redundancy reduced; `homelab-gitops` for Kubernetes, `servarr` for legacy Compose, `desktop-nixos` for host ingress | Check the Rule query's scrape target and owning workload readiness before diagnosing a user-facing outage. |
| Tofu-state / OpenBao / Kepler / Buzz backup freshness, Voyager restic check, restore drills | Recovery evidence expired; backup job owner (`servarr` for legacy jobs, `homelab-gitops` for Kubernetes, `desktop-nixos` for host jobs) | Compare each named local/offsite/B2 leg's last success and timer/job status. Inspect logs privately. A fresh local backup does not prove offsite coverage; a fresh backup does not prove restoration. Run drills only through the owning isolated procedure. |
| Sops runtime readiness | Host bootstrap dependencies unavailable; `desktop-nixos` | Inspect the affected host's Sops service status and readiness metric. Check existence/permissions only; never print `/run/secrets` contents. |
| OpenBao sealed, authenticated probe failed/stale, Vault Agent required renders missing | Runtime secrets unavailable or required renders not ready; `desktop-nixos` owns Discovery's native `openbao.service` and `vault-agent.service` | Check service health, agent status and required-render readiness. The authenticated probe requires a successful token lookup; HTTP 200 health alone does not prove auditing works. Its last-attempt timestamp must be within 10m; failure, missing metrics or stale evidence alerts after 5m. Inspect the existing `openbao-seal-probe` timer and audit ownership through `desktop-nixos` diagnostics before using the owner's unseal/restart procedure. Unchanged rendered contents retain their file mtime; old mtime alone does not establish stale credentials or failed rendering. Do not display tokens, unseal keys, rendered files, or full secret API responses. |
| Kepler offsite Restic transport | Offsite repository inaccessible; legacy backup owner `servarr` | Check backup-container connectivity to Voyager and repository health using its existing credential path. Do not prune, reinitialize, or copy credentials. |
| Kubernetes node/PVC/job/deployment/StatefulSet/HPA | Scheduling, storage or workload capacity degraded; `desktop-nixos` for substrate, workload owner for application | Use the Rule's cluster, namespace and object identity for `kubectl describe` and recent events. For HPA, inspect desired replicas and scaling conditions; being at maximum alone does not prove unsatisfied demand. |
| Argo application unhealthy/out of sync | Deployment unhealthy or desired/live drift; application's owning repo | Inspect application health/sync status and its diff. If dependencies fail, check ExternalSecret conditions and SecretStore readiness before workload changes. Never sync unexplained differences or print Secret data. |
| Kubernetes Alloy OOM/restart/readiness/backlog/retries, etcd metrics missing | Telemetry delivery or cluster observability degraded; `homelab-gitops` for monitoring, `desktop-nixos` for substrate | Check monitoring pod status/events, scrape health and queue trends. Confirm whether an OOM is a new event or retained termination reason. Keep telemetry failures distinct from workload outages. |
| Unexpected SSH login on Orion | Critical for root, password or external source. High for an unexpected account or key. Warning for a known identity from a different internal address. | Check the five-minute count and method, then inspect source, account and fingerprint privately in Grafana. Confirm key rotations against desktop-nixos before changing the expected combinations. |
| Journal delivery failures, SSH burst/non-whitelisted login | Security visibility loss or authentication event; host security owner `desktop-nixos`, legacy Discovery diagnostics `servarr` | Follow the notification's security runbook; inspect authorized journal/Loki data privately. Do not post IPs, usernames, fingerprints, log lines or credentials to Discord or audit evidence. |
| Prometheus/Loki datasource health, Grafana delivery failures | Detection or notification path degraded; `homelab-gitops` | Check datasource/pod health and notification history privately. A Discord-delivery alert uses the same path that may be broken; verify the independent Vanguard dead-man and operator inventory. |
| Cognee API/PVC/backup | API unavailable, storage pressure or expired backup evidence; `homelab-gitops` | Inspect Cognee deployment/events, volume capacity and backup CronJob/Job history. ConfigMap creation time alone does not prove restorable data. Use the existing isolated restore procedure. |

Keep truthful failures visible while the owner repairs them. Evidence records
revision, rule UID/title, class, timestamps, delivery/recovery result and owner;
omit credentials and raw security-event values. Source-render tests cannot prove
Discord receipt or operator usefulness. Those require a staffed, bounded
firing/resolved delivery check.

## Orion SSH

The [Orion login rule](../platform/monitoring/files/alerting/rules.yaml) evaluates
successful public-key and password logins every minute. Each count covers five
minutes for one source, account, method and key. Overlapping windows can include
the same login. Check the rule history for the private fields before escalating.
An external address is a reason to investigate, not proof of public exposure.

For a backup alert, check the Discovery copy and restore jobs and the forced
command on Orion. For a builder alert, check the originating build host and its
assigned key. For operator access, confirm the source and session with the
account owner. A source or a key alone cannot suppress an alert. Never add an
entire subnet to silence an individual client.

## Gateway health

`gateway-health` covers the UniFi gateway reachability and the IPFIX collector.
The management probe targets `https://192.168.10.1` with the `https_insecure`
blackbox module, because the gateway serves a device-local certificate. A probe
failure means the cluster cannot reach the management UI; it does not prove the
WAN or the LAN is down.

| Rule | First safe check |
|---|---|
| Gateway management endpoint down | Check the blackbox exporter target and reach the gateway UI from the cluster network. Do not change the probe to skip a real network failure. |
| Gateway load high for 15m | Inspect the gateway dashboard CPU/load panels and the UniFi console. A single load spike is not the signal; the rule waits 15m. |
| Gateway memory high for 15m | Inspect memory used/installed and the console's recent events. Do not reboot the gateway as a first step. |
| WAN interface down or rising errors | Check the WAN status, receive/transmit error counters and the ISP path. A failover WAN going offline still reduces redundancy. |
| IPFIX collector down | Check `up{job="goflow2"}` on kepler and the collector logs. Detection is scrape-only: a healthy collector that receives no records stays quiet until [#277](https://github.com/ErikBPF/homelab-gitops/issues/277) restores the no-flow branch. Flow-volume bursts are not alerted. |
| IPFIX export stale | Compare `max(goflow2_flow_process_nf_delay_seconds)` with the 120s threshold. Check the exporter process on kepler and its IPFIX destination. A green scrape target does not prove that export continues. |
| unpoller scrape target down | Check `up{job="unpoller"}` and the unpoller pod in the `monitoring` namespace. A missing series is no-data, not down. Fix the scrape path before trusting any `unifi_*` panel or rule. |
| IPFIX decoder errors | Read `increase(goflow2_flow_decoder_error_total[15m])` per router and name, then compare the collector log around the first error. A missing counter means no decode errors in the window. |

### IPFIX export stale

`ipfix-export-stale` fires when the maximum export delay stays above 120s for
15 minutes. It detects late messages: the gauge compares receipt time with the
gateway's export timestamp. A total export stop does not age the last value, so
this rule cannot catch it; the no-flow follow-up (#277) owns that case. First
check the exporter process on kepler, then its IPFIX destination and firewall
path. Do not silence this rule while the delay remains high; the dashboard is
refreshed from the same gauge.

### unpoller scrape target down

`unpoller-scrape-down` fires when `up{job="unpoller"}` reports zero for 10
minutes. The rule is scrape-only and uses no-data for a missing series. Start
with the unpoller pod and ServiceMonitor, then check its UniFi console
credentials. Every `unifi_*` gateway panel and the other gateway rules depend on
this scrape.

### IPFIX decoder errors

`ipfix-decoder-errors` fires when `sum(increase(goflow2_flow_decoder_error_total[15m]))`
is above zero for 15 minutes. It reports malformed IPFIX the collector received,
not missing flows. Compare the error labels with the exporter configuration and
the collector log at the first error. The counter is absent while it is zero, so
the rule treats no-data as OK.

The gateway and IPFIX dashboards mark unconfirmed metric names with a `verify`
tag. `unifi_*` depends on the unpoller Prometheus namespace. Stock goflow2
exports exporter counters, not per-flow `src_addr`, `dst_addr` or `dst_port`;
the per-flow panels stay empty until a flow-record exporter supplies them.

## Host integrity

The five `host-integrity-*` rules report findings, incomplete coverage, expired
coverage, old signature databases, and missing check evidence. `instance` names
the fleet host; `check` is `signatures`, `store`, or `av`. Host producers belong to
`desktop-nixos`; GitOps owns these queries and notification provisioning.

The S04 source change in `platform/monitoring/values.yaml` enrolls only Endeavour
for `signatures`, `store`, and `av`. Merge it only after the coordinator verifies
those producer gauges in the monitoring backend: live automated sync can activate
the main-branch change immediately. Source
enrollment alone is not deployment evidence. See the [pilot runbook](host-integrity-pilot.md). No exclusion or unenrolled host is evidence of a clean scan.
The chart creates `host_integrity_expected` recording rules through the existing
Prometheus operator's release selector. This reviewed GitOps list remains present
when a producer disappears; producer metrics never determine enrollment.

| Condition | Meaning and first check |
|---|---|
| Finding | A retained positive result needs private investigation. Inspect the owner's protected receipt; do not include paths or signatures in notifications. A later clean, partial, or failed run does not clear this metric. Only reviewed producer-side resolution clears it. |
| Incomplete | State is partial or failed. Inspect the attempt's coverage, skipped items and errors; repair the cause before rerunning. This suppresses the complete-age warning for that check. |
| Stale | Complete coverage is older than 48 hours for store/signatures or eight days for AV. Equality is tolerated; exceeding the boundary warns. Running does not renew complete coverage. Check timers and protected receipts. |
| Signature age | Actual selected signature database publication is older than 48 hours or unknown (zero). Successful updater execution and fresh publication of metrics do not establish a fresh database. |
| Missing check | An enrolled check has never run or lacks required gauges while its host's node-exporter scrape is healthy. Missing signature-database evidence is included. Inspect collector publication and enrollment before claiming coverage. |

Coverage-health rules require a current healthy `up{job="integrations/unix"}`
for the host. Existing host-loss/scrape-down rules own whole-host failures;
dedicated datasource rules own query failures. The existing always-on host-loss
inventory excludes Endeavour because the workstation may sleep or power off.
Its integrity coverage is checked while a fresh healthy scrape is present.
Sleep does not page as an always-on outage; after wake, overdue complete coverage
warns until a fresh complete run. A failed awake scrape remains owned by the
existing host scrape-down rule. These rules keep prior state on
query error and treat an empty result as OK. Findings remain visible independently
of partial/failed state and host-health gating while their samples exist.
All five rules evaluate every minute with a five-minute pending period.

A producer-latched finding is not a durable Grafana incident store: missing series,
retention expiry, disabled enrollment, or rule changes can resolve an alert without
recovery. Prometheus currently retains samples for 15 days; the recording rules
preserve expectations, not historical findings. Verify fresh producer evidence
before closing an incident. Offline tests cannot prove Grafana pending duration,
missing-series lifecycle, Discord delivery, or operator response; S04 owns those
staffed checks. Never inject live findings as part of source validation.

The expectation namespace is trusted monitoring configuration. S01 rejects
`host_integrity_*` injection through legacy textfile input, but these queries do
not authenticate a remote-write client: a writer with access to Prometheus could
forge metrics, including expectation series. Review receiver access separately;
do not grant an untrusted exporter write access based on these rules.

## IaC drift health

Discovery's daily `homelab-iac-drift.service` is the single expected lifecycle
producer. Desktop owns its timer, bootstrap and whole-service result publication;
IaC's existing notifier owns drift findings. These four Grafana rules add only
execution/delivery health. A completed drift result is healthy execution and
must not create a second infrastructure-drift finding message.

| Rule UID suffix (`homelab-iac-drift-`) | Meaning / first action |
|---|---|
| `execution-health` | Finished error, timeout or exhausted lock wait; or still running beyond 3,780 seconds. Inspect the named unit and protected lifecycle receipt. Do not retry or apply infrastructure from an alert. |
| `delivery-health` | A completed check reports failed, unconfigured or unknown required notification delivery. Investigate the existing notifier; a healthy check does not prove recipient receipt. Execution failures take priority over this class. |
| `stale` | No completed clean/drift check within 26 hours. Daily cadence plus 15-minute jitter, a 63-minute conservative lifecycle budget and 42-minute ingestion margin make this provisional threshold. Running beyond its deadline or a finished failure takes priority. A newly published old timestamp does not renew completion. |
| `missing` | Discovery has a healthy host scrape but the expected job never ran or lacks a required lifecycle gauge. Inspect the publisher/collector and unit bootstrap; another host's metrics cannot satisfy this expectation. |

The producer v1 contract uses fixed `instance="discovery"` identity and seven
`homelab_iac_drift_*` gauges: last attempt, complete and publish timestamps,
duration, outcome, notification and lock contention. Outcomes are 0 never-run,
1 running, 2 clean, 3 drift, 4 error, 5 timeout, 6 lock contention. Notification
states are 0 not required, 1 delivered, 2 failed, 3 not configured, 4 unknown.
Completed clean/drift advances completion even when notification delivery fails;
invalid/missing structured results fail execution without advancing completion.
The 3,780-second consumer threshold conservatively includes the reviewed
30-second begin reporter, 3,600-second main command, and five 30-second systemd
cleanup/reporting phases. It is a detection predicate followed by the five-minute
alert pending period, not a guaranteed exact wall-clock termination time. Change producer budgets and consumer
thresholds together at a reviewed published revision.

All rules evaluate every minute with five-minute pending periods. They require
Discovery's current healthy `up{job="integrations/unix"}`; existing host-loss and
scrape-down rules retain outage ownership. Empty results are OK and datasource
errors keep prior state, using the dedicated datasource-health rules. The generic
systemd failure rule remains intact: old healthy lifecycle gauges can survive a
publisher failure, so suppressing that fallback would conceal the current fault.
A generic unit warning may therefore coexist with a specific execution-health
warning; neither duplicates the existing drift-finding notifier.

**Hold merge until the S09 producer contract is published, deployed and observed.**
The monitoring application's live Argo policy auto-syncs main with pruning and
self-healing; merging these rules can activate them immediately. Verify all seven
Discovery gauges and the pinned budget before rollout. No automatic retry, apply,
new notifier, or live fault injection is part of this source change. Source tests
do not prove firing/resolved delivery. An authorized later health-class scenario
must retain fresh producer recovery and attributable operator receipt; missing
series, rule removal and enrollment rollback are not recovery.

Withdraw through a reviewed source revert at a published main revision, accounting
for provisioning tombstones when retiring deployed UIDs. Preserve protected
receipts, the existing finding notifier and host/datasource health rules; never
roll back remote infrastructure just to recover monitoring.

## Security observation

Enable these rules only after the host exporters publish eight Kepler and
two Discovery reports. Check the Security observation dashboard for report
age and health separately. Reports present includes stale results.

| Warning after five minutes | First checks |
| --- | --- |
| Security observation missing or unhealthy | Check Alloy textfile scrape errors and the named report. Daily scans expire after 30 hours, history after eight days, OpenBao after two hours and Harbor after eight hours. Future timestamps also fail. |
| Harbor robot expiry in the security observation warning | Check the Security observation dashboard and private Discovery inventory. Each fresh category reports the number of enabled robots due within seven days, expired or missing a reliable deadline. Verify the consumer and deadline privately before rotation. |
| Unreviewed Gitleaks matches increased or changed | Compare the private receipt with the preceding scan for the same repository and cadence. Inspect suspected matches privately. Never paste values into alerts or tickets. |

Kepler's ClamAV findings, bad definitions and collection failures need
investigation even when the unreviewed count is unchanged. Private Servarr
uses a local ref. Check its upstream freshness separately. Discovery covers
OpenBao error and policy activity and Harbor expiry. Quiet audit windows
do not prove log delivery. Never-expiring robots remain visible on the dashboard without an expiry
warning. A stale or missing Harbor report triggers the generic warning.
Discord receives counts and categories only. Robot names and credentials
stay private. The Discord template displays up to four firing instances per
group. Open the linked Grafana rule for all categories during a wider outage.

The existing count comparison covers increases above the last hour's minimum.
Kepler also reports the last increase or equal-count change from a comparable
scan. Its two-hour window covers the 110-minute batch timeout plus the
five-minute pending interval. A change anywhere in a matched blob can prompt
review. First samples and substitutions during a net decrease can escape
detection. Recovery means the comparison cleared. It does not certify remediation.
Older exporters retain the count comparison alone.

The existing warning policy routes to Discord incidents. Synthetic tests in
`tests/monitoring-promql.py` exercise each target and check the receiver.
They first failed on missing provisioning. The dashboard contract likewise
failed before the dashboard existed. Both passed after rendering and rule
testing. No synthetic Discord message was sent. A live drill needs separate
authorization.

### Retire security observation alerts

Keep both exporters running during rollback. Removing the YAML alone can
leave Grafana evaluating the missing-report rule after publication stops.

1. In a reviewed GitOps change, replace the entire contents of
   `platform/monitoring/files/alerting/observation-rules.yaml` with the
   following retirement file. Keep the tombstones across later syncs so
   database restores also retire these rules.

   ```yaml
   apiVersion: 1
   deleteRules:
     - orgId: 1
       uid: security-observation-unhealthy
     - orgId: 1
       uid: security-observation-growth
   groups: []
   ```

2. Wait for GitOps sync and successful Grafana provisioning. In organization
   1, verify both UIDs are absent from the live alert rule inventory using
   an account with access to Infra Alerts. A failed lookup or an empty
   notification history does not establish removal.
3. Only after both rules are gone, stop Discovery publication and restore
   the previous Kepler package. If either UID remains or verification fails,
   keep publishing and investigate provisioning.

## AppRole credential review

Deploy only after [the Discovery collector](https://github.com/ErikBPF/homelab-iac/pull/237)
has fresh series and all six required aliases have been confirmed. Reader
warnings go through the existing security Discord route. Stage changes alter
the alert label. Stages 1 through 4 start at 14, 10, 7 and 3 days. Stage 5
means expired or unverified. Verify the installed generation privately before
taking action. The summary gives the count and earliest listed expiry in UTC.
During rotation the earlier generation may still be valid. A successful pull
does not identify every consumer or prove an older ID is safe to revoke.
Compare the installed generation with issuer metadata privately before
following the [rotation procedure](https://github.com/ErikBPF/desktop-nixos/blob/main/docs/behaviors/security-observation/reader-rotation.md).
Kepler and Endeavour have personal readers. Discovery, Kepler, Endeavour
and Challenger each have a separate Harbor reader. Missing count or expiry
evidence never establishes a successful rotation.

The separate collector warning covers missing, future or stale poll time
(over 24 hours) and required lookup errors. Optional roles remain inventory
only. Query errors follow the shared datasource policy. Check [the scenarios](../platform/monitoring/credential-expiry.feature)
with `python3 tests/monitoring-promql.py` and Discord output with
`go test tests/grafana-alert-template_test.go`.
Retire approle-reader-expiry and approle-collector-failed with deleteRules
before withdrawing the collector.
