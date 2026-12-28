"""Evaluate Grafana's actual Kepler queries with Prometheus fixtures."""
import subprocess
import tempfile
from pathlib import Path

import yaml

source = Path(__file__).parents[1] / "platform/monitoring/files/alerting/storage-rules.yaml"
rules = {r["uid"]: r for g in yaml.safe_load(source.read_text())["groups"] for r in g["rules"]}
cases = []


def check(uid, series, fires, labels="{}"):
    assert uid in rules, uid
    rule = rules[uid]
    assert rule["for"] == {"kepler-etcd-snapshot": "5m", "kepler-etcd-leader": "0s"}.get(uid, "10m")
    models = {d["refId"]: d["model"] for d in rule["data"]}
    assert rule["condition"] == "C" and rule["noDataState"] == "Alerting"
    assert models["C"]["conditions"][0]["evaluator"] == {"type": "gt", "params": [0]}
    cases.append({
        "interval": "1m",
        "input_series": [{"series": k, "values": v} for k, v in series.items()],
        "promql_expr_test": [{"expr": models["A"]["expr"], "eval_time": "16h",
                              "exp_samples": [{"labels": labels, "value": int(fires)}]}],
    })


for fault in ("healthy", "stale", "wrong", "missing", "frozen"):
    inputs = {'kepler_storage_collection_timestamp_seconds{instance="kepler"}':
              ("55000" if fault == "frozen" else "57599") + "x960"}
    for node in ("cp-1", "cp-2", "cp-3"):
        problem = fault if node == "cp-1" else (None if fault == "missing" else "missing")
        if problem == "missing":
            continue
        labels = f'{{instance="kepler",node="{node}"}}'
        inputs["kepler_etcd_snapshot_timestamp_seconds" + labels] = "1x960" if problem == "stale" else "50000x960"
        inputs["kepler_etcd_snapshot_backing_ok" + labels] = "0x960" if problem == "wrong" else "1x960"
    check("kepler-etcd-snapshot", inputs, fault != "healthy")

for operation in ("wal_fsync", "backend_commit"):
    for latency in (0.005, 0.015, 0.1):
        buckets = {
            f'etcd_disk_{operation}_duration_seconds_bucket{{instance="cp-1",job="etcd",le="{le}"}}':
            "0+100x960" if float(le) >= latency else "0x960"
            for le in ("0.005", "0.015", "0.1", "+Inf")
        }
        threshold = 0.010 if operation == "wal_fsync" else 0.025
        check("kepler-etcd-" + operation.replace("_", "-"), buckets, latency > threshold, '{instance="cp-1"}')

for changes in (1, 2):
    check("kepler-etcd-leader", {
        f'etcd_server_leader_changes_seen_total{{job="etcd",instance="cp-1"}}':
        f"0x954 {changes}x5"
    }, changes == 2)

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "kepler.yaml"
    # The second election is visible for just one evaluation before the first ages out.
    leader = rules["kepler-etcd-leader"]
    alert = {"alert": "Elections", "expr": "(" + leader["data"][0]["model"]["expr"] + ") > 0",
             "for": leader["for"]}
    (path.parent / "rules.yaml").write_text(yaml.safe_dump(
        {"groups": [{"name": "etcd", "interval": "1m", "rules": [alert]}]}))
    cases.append({
        "interval": "1m",
        "input_series": [{"series": 'etcd_server_leader_changes_seen_total{job="etcd",instance="cp-1"}',
                          "values": "0 1x12 2x3"}],
        "alert_rule_test": [{"eval_time": "14m", "alertname": "Elections", "exp_alerts": [{}]}],
    })
    path.write_text(yaml.safe_dump({"rule_files": ["rules.yaml"], "tests": cases}))
    subprocess.run(["promtool", "test", "rules", str(path)], check=True)
