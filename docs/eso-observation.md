# Offline External Secrets status

Use an existing sanitized export for the deployed hourly periodic objects. The command has no cluster client. Keep a stable inventory order with a null slot for each missing object. Copy only refreshTime and Ready condition type, status and reason from each status. Omit messages, annotations, provider data and Secret contents. Supply the export time with timezone. Use scrape true or false only when the monitoring sample establishes that outcome. Omit it otherwise.

```sh
python3 -B scripts/eso-observation.py <<'JSON'
{"observed":"2026-12-14T12:00:00Z","scrape":false,"items":[{"refreshTime":"2026-12-14T09:44:00Z","conditions":[{"type":"Ready","status":"True","reason":"SecretSynced"}]},null]}
JSON
```

The first object is ready but overdue by one minute at observation time. The second has no evidence. Two hourly intervals plus 15 minutes is a local reporting threshold. A future or absent refresh stays unknown. Results describe the export, so replaying it cannot demonstrate current health. A reported sync does not establish application adoption. No refresh, restart, alert or deployment occurs.

Run `python3 -B tests/eso-observation.py` for the disposable status cases.

## Live controller readiness

The Security observations dashboard shows controller scrape health and the
fraction of observed ExternalSecret and ClusterSecretStore objects reporting
Ready=True. The PodMonitor selects only the main controller metrics port.
The existing Prometheus service account discovers the pods. No Secret access,
new credentials, changes to refresh intervals or new Discord routing are needed.

The scrape retains only the two Ready=True gauges from the controller.
Prometheus supplies its own target health metrics. The object's namespace
and name become a deterministic numeric label before ingestion. This
pseudonym can be guessed and can collide. Restrict access to monitoring data.
Grafana counts each object once and uses the lower value when replicas disagree.

A missing target displays as down. An empty readiness series provides no
readiness evidence. A high percentage cannot prove coverage. Unknown status
may retain the previous gauge value. Compare series counts with the Kubernetes
inventory and use the offline status check above for refresh age. No refresh
timestamp was present on the observed controller metrics endpoint.

## Verification and recovery

Before provisioning, the dashboard and monitoring tests failed on missing
panels and a missing PodMonitor. The Kubernetes server accepted the rendered
monitor in dry-run mode. The observed controller reported 25 ExternalSecrets
and four ClusterSecretStores with Ready=True. The same number of distinct
pseudonyms was observed in a local simulation. After rollout check
`up{eso_controller="main"}`, compare both series counts with live inventory,
and verify that neither a name nor an exported namespace label is stored.
Revert the monitoring change to stop scraping and remove the panels.
Existing samples remain subject to Prometheus retention.
