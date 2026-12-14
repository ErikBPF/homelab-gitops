# Offline External Secrets status

Use an existing sanitized export for the deployed hourly periodic objects. The command has no cluster client. Keep a stable inventory order with a null slot for each missing object. Copy only refreshTime and Ready condition type, status and reason from each status. Omit messages, annotations, provider data and Secret contents. Supply the export time with timezone. Use scrape true or false only when the monitoring sample establishes that outcome. Omit it otherwise.

```sh
python3 -B scripts/eso-observation.py <<'JSON'
{"observed":"2026-12-14T12:00:00Z","scrape":false,"items":[{"refreshTime":"2026-12-14T09:44:00Z","conditions":[{"type":"Ready","status":"True","reason":"SecretSynced"}]},null]}
JSON
```

The first object is ready but overdue by one minute at observation time. The second has no evidence. Two hourly intervals plus 15 minutes is a local reporting threshold. A future or absent refresh stays unknown. Results describe the export, so replaying it cannot demonstrate current health. A reported sync does not establish application adoption. No refresh, restart, alert or deployment occurs.

Run `python3 -B tests/eso-observation.py` for the disposable status cases.
