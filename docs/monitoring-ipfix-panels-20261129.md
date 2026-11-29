# Gateway IPFIX panels and alerts

Date: 2026-11-29
Branch: `feat/gateway-ipfix-panels-20261129`
Worktree: `worktrees/gateway-ipfix-panels-20261129`
Base: `origin/main` at `795cd22`
Scope: `platform/monitoring/files/**`, its tests and this page.

## Outcome

The IPFIX dashboard now shows the missing message rate, export delay and
decoder-error rate against the metrics the gateway exports today. The gateway
dashboard shows WAN receive and transmit in bits/s, and splits storage used from
storage size. Three new `gateway-health` rules detect a stale export, a down
unpoller scrape target and decoder errors. The existing five gateway rules and
the flow-volume policy are unchanged.

Panel audit against the six requested panels:

| Panel | State |
|---|---|
| Flow records/s | existed; expression normalised to the requested one |
| IPFIX messages/s | added |
| Export delay with 120s line | added |
| Decoder errors | existed as per-router rate; changed to the requested summed increase |
| WAN receive and transmit | existed as bytes/s; converted to bits/s and labelled |
| Storage used vs size | existed as one mixed series; split into `used` and `size` targets |

## Changed files

- `platform/monitoring/files/dashboards/ipfix-flows.json`: add `IPFIX messages`
  and `Export delay` panels, fix the decoder-error expression, and mark both
  flow-volume panels as informational and not alerted.
- `platform/monitoring/files/dashboards/gateway-health.json`: WAN targets
  multiply the byte rate by 8 and use the `bps` unit; storage targets filter
  `storage_reading="used"` and `"size"` separately.
- `platform/monitoring/files/alerting/rules.yaml`: add `ipfix-export-stale`,
  `unpoller-scrape-down` and `ipfix-decoder-errors` to `gateway-health`.
- `tests/monitoring-dashboards.sh`: assert the six panel expressions and the
  three rule contracts; keep the no-flow-burst assertion.
- `tests/gateway-ipfix-alert.promtooltest.yaml`: fire, no-fire and no-data cases
  for the four IPFIX-related gateway rules.
- `docs/alerting.md`: runbook rows and sections for the three new rules.
- `docs/monitoring-ipfix-panels-20261129.md`: this page.

## Rendered expressions

IPFIX dashboard:

```
sum(rate(goflow2_flow_process_nf_flowset_records_total{type="DataFlowSet"}[$__rate_interval]))
sum(rate(goflow2_flow_process_nf_total[$__rate_interval]))
max(goflow2_flow_process_nf_delay_seconds)
sum(increase(goflow2_flow_decoder_error_total[$__rate_interval]))
```

Gateway dashboard:

```
sum by (name) (rate(unifi_device_wan_receive_bytes_total[$__rate_interval])) * 8
sum by (name) (rate(unifi_device_wan_transmit_bytes_total[$__rate_interval])) * 8
max by (name, mountpoint, storage_name) (unifi_device_storage{storage_reading="used"})
max by (name, mountpoint, storage_name) (unifi_device_storage{storage_reading="size"})
```

Rules:

```
ipfix-export-stale:    max(goflow2_flow_process_nf_delay_seconds) > 120        for 15m, critical
unpoller-scrape-down:  up{job="unpoller"} == bool 0                            for 10m, critical
ipfix-decoder-errors:  sum(increase(goflow2_flow_decoder_error_total[15m])) > 0 for 15m, warning
```

## Verification evidence

Commands, run in the worktree:

- `helm template monitoring platform/monitoring` exits 0.
- `promtool check rules` on the rendered `gateway-health` group: `SUCCESS: 8
  rules found`.
- `promtool test rules` through `tests/monitoring-dashboards.sh`: all cases
  pass, including no-series no-data for the three new rules.
- `bash tests/monitoring-dashboards.sh` prints
  `monitoring dashboards contract: ok`.
- `tests/monitoring-contract.sh` and `tests/monitoring-promql.py` pass.
- Live Grafana provisioning API: 77 rules present. `ipfix-export-stale`,
  `unpoller-scrape-down` and `ipfix-decoder-errors` are absent. The five
  existing gateway rule uids are present.

Live Prometheus values at 2026-11-29T14:55:09Z:

| Query | Value |
|---|---|
| flow records/s (5m) | 21.49 |
| IPFIX messages/s (5m) | 1.425 |
| max export delay | 17.87 s |
| decoder errors (15m increase) | no series |
| `up{job="unpoller"}` | 1 |
| WAN rx, `name="ISS"` | 29.85 Mbit/s |
| WAN tx, `name="ISS"` | 4.38 Mbit/s |
| `/persistent` used / size | 1006600192 / 2046640128 bytes |
| `/tmp` used / size | 2994176 / 1073741824 bytes |

## Decisions

- The group uses the repo's `A` query, `B` reduce, `C` threshold data shape.
  `noDataState: OK` and `execErrState: KeepLast` match the other gateway rules.
- `unpoller-scrape-down` uses `== bool 0` because a plain `== 0` returns value 0
  and would never pass a `> 0` threshold. The selector and intent are unchanged.
- Decoder errors keep no-data OK. The counter is absent while it is zero, so a
  missing series must not fire.

## Limits

The goflow2 counters are volume and decode counters. They carry no source,
destination or port, so the dashboard cannot attribute traffic. Attribution
needs record export from the collector. The delay gauge is per collector
process; it does not prove the gateway sent a record in the last interval.

## Rollback

Pre-sync (no Argo sync has run since the merge): revert the commit and let Argo
sync. The three new rules were never provisioned, so nothing lingers in Grafana.

Post-sync (Grafana already lists the rules): reverting the files alone leaves
file-provisioned rules in Grafana's database. Revert the commit, add these three
UIDs to `deleteRules` in `platform/monitoring/files/alerting/rules.yaml`, and
let Argo sync:

```yaml
deleteRules:
  - {orgId: 1, uid: ipfix-export-stale}
  - {orgId: 1, uid: unpoller-scrape-down}
  - {orgId: 1, uid: ipfix-decoder-errors}
```

Verify with the provisioning API that the three UIDs are gone, then remove the
tombstones in a later change if you want the file to match a never-provisioned
state. The five existing gateway rules and their thresholds are not edited, so
they need no rollback action.
