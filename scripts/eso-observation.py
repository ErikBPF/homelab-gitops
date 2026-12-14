"""Summarize projected hourly ExternalSecret status at observation time."""

import json
import sys
from datetime import datetime, timedelta


def timestamp(value):
    stamp = datetime.fromisoformat(value)
    if stamp.tzinfo is None:
        raise ValueError
    return stamp


def observe(item, observed):
    result = {"ready": None, "sync_error": None, "refresh": "unknown"}
    if item is None:
        return result
    if not isinstance(item, dict) or item.keys() - {"conditions", "refreshTime"}:
        raise ValueError
    conditions = item.get("conditions", [])
    if not isinstance(conditions, list):
        raise TypeError
    seen_ready = False
    for condition in conditions:
        if not isinstance(condition, dict) or condition.keys() - {
            "type",
            "status",
            "reason",
        }:
            raise ValueError
        if condition.get("type") == "Ready":
            if seen_ready or not isinstance(condition.get("reason", ""), str):
                raise ValueError
            seen_ready = True
            result["ready"] = {"True": True, "False": False}.get(
                condition.get("status")
            )
            result["sync_error"] = {
                "SecretSyncedError": True,
                "SecretSynced": False,
            }.get(condition.get("reason"))
    if item.get("refreshTime"):
        age = observed - timestamp(item["refreshTime"])
        if age >= timedelta():
            result["refresh"] = "overdue" if age > timedelta(minutes=135) else "current"
    return result


try:
    data = json.load(sys.stdin)
    if not isinstance(data, dict) or data.keys() - {"items", "observed", "scrape"}:
        raise ValueError
    items = data["items"]
    if not isinstance(items, list) or not items:
        raise ValueError
    scrape = data.get("scrape")
    if scrape is not None and not isinstance(scrape, bool):
        raise ValueError
    observed = timestamp(data["observed"])
    print(
        json.dumps(
            {
                "items": [observe(item, observed) for item in items],
                "scrape": scrape,
                "adoption": "unknown",
            }
        )
    )
except (ValueError, TypeError, KeyError, OverflowError):
    sys.exit("Invalid projected ESO status")
