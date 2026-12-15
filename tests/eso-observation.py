"""Exercise only synthetic, projected status evidence."""

import json
import subprocess
import sys
from pathlib import Path

script = Path(__file__).resolve().parents[1] / "scripts/eso-observation.py"


def report(data, valid=True):
    result = subprocess.run(
        [sys.executable, script],
        check=False,
        input=json.dumps(data),
        capture_output=True,
        text=True,
    )
    assert "private" not in result.stdout + result.stderr
    if not valid:
        assert result.returncode != 0
        return
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


now = "2026-12-14T12:00:00Z"
ready = {"type": "Ready", "status": "True"}
data = {
    "observed": now,
    "scrape": False,
    "items": [
        {"conditions": [ready], "refreshTime": "2026-12-14T09:44:00Z"},
        {"conditions": [ready], "refreshTime": "2026-12-14T09:45:00Z"},
        {
            "conditions": [
                {"type": "Ready", "status": "False", "reason": "SecretSyncedError"}
            ]
        },
        None,
    ],
}
output = report(data)
assert output["items"][0]["refresh"] == "overdue", output
assert output["items"][1]["refresh"] == "current"
assert output["items"][2]["ready"] is False
assert output["items"][2]["sync_error"] is True
assert (
    output["items"][3]["ready"] is None and output["items"][3]["refresh"] == "unknown"
)
assert output["scrape"] is False
assert output["adoption"] == "unknown"
data["items"] = [{"refreshTime": "2026-12-14T12:01:00Z", "conditions": [ready]}]
del data["scrape"]
output = report(data)
assert output["items"][0]["refresh"] == "unknown"
assert output["items"][0]["ready"] is True and output["scrape"] is None
report(dict(data, observed="private"), False)
report(dict(data, items=[{"message": "private"}]), False)
report(dict(data, items=[]), False)

pending = {"type": "Ready", "status": "Unknown", "reason": "Pending"}
healthy = dict(ready, reason="SecretSynced")
output = report(
    dict(data, scrape=True, items=[{"conditions": [c]} for c in (pending, healthy)])
)
assert output["items"][0]["sync_error"] is None
assert output["items"][1]["sync_error"] is False and output["scrape"] is True
for invalid in [[pending, healthy], [dict(ready, reason=[])]]:
    report(dict(data, items=[{"conditions": invalid}]), False)
