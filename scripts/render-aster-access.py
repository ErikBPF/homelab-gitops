"""Render an offline Kubernetes List from a reviewed Aster policy and pinned image.

The staged deployment stays inactive. The operator supplies the verified UUID
claim and verified editor group UUID and provisions aster-backends (ASTER_ENGINES, ASTER_CATALOGS,
ASTER_CATALOG_BINDINGS and trino-ca.pem) separately. Protected Trino engines
use /etc/aster/backend/trino-ca.pem and provider-token passthrough.
PostgreSQL-backed personal helpers require the existing encryption keyring
in aster-personal-models. Model credentials come from aster-ai-tokens.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
from urllib.parse import urlsplit

import yaml

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("policy", type=Path)
parser.add_argument("sha256")
parser.add_argument("image")
parser.add_argument("uuid_claim")
parser.add_argument("editor_group_uuid")
args = parser.parse_args()
with args.policy.open("rb") as stream:
    raw = stream.read(1048577)
if len(raw) > 1048576:
    parser.error("policy exceeds 1 MiB")
if hashlib.sha256(raw).hexdigest() != args.sha256:
    parser.error("policy digest mismatch")
# Validate the full image name before copying it into the Deployment.
label = r"[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?"
registry = rf"{label}(?:\.{label})*(?::[0-9]+)?"
component = r"[a-z0-9]+(?:(?:[._]|__|-+)[a-z0-9]+)*"
repository = rf"(?:{registry}/)?{component}(?:/{component})*"
tag = r"[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}"
pin = r"@sha256:(?!0{64})[0-9a-f]{64}"
image = re.fullmatch(rf"({repository})(?::{tag})?{pin}", args.image)
if not image or len(image[1]) > 255:
    parser.error("supply an immutable Aster image")
if not args.uuid_claim.strip():
    parser.error("supply the verified OIDC UUID claim")

uuid = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
if not uuid.fullmatch(args.editor_group_uuid):
    parser.error("supply the verified Authentik editor group UUID")


def require(valid):
    if not valid:
        parser.error("invalid Terraform Aster access policy v1")


def unique_object(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs))
    return obj


def grants(items, fields):
    require(isinstance(items, list))
    seen = set()
    for item in items:
        require(isinstance(item, dict) and item.keys() == set(fields))
        pair = tuple(item[key] for key in fields)
        require(all(isinstance(value, str) for value in pair) and pair not in seen)
        seen.add(pair)
    return seen


# Reject invalid metadata before it can enter a non-secret ConfigMap.
try:
    policy = json.loads(raw.decode("utf-8"), object_pairs_hook=unique_object)
except (ValueError, RecursionError):
    parser.error("invalid policy JSON")
identifier = re.compile(r"[a-zA-Z0-9._:-]{1,128}")
require(isinstance(policy, dict) and policy.keys() == {"version", "revision", "groups", "models"})
require(type(policy["version"]) is int and policy["version"] == 1)
require(isinstance(policy["revision"], str) and identifier.fullmatch(policy["revision"]))
require(isinstance(policy["models"], dict) and isinstance(policy["groups"], dict))
tokens = set()
for key, model in policy["models"].items():
    require(re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", key))
    require(isinstance(model, dict) and model.keys() == {"base_url", "model", "token_env"})
    require(all(isinstance(value, str) for value in model.values()))
    require(re.fullmatch(r"[a-zA-Z0-9._:/-]{1,128}", model["model"]))
    require(re.fullmatch(r"ASTER_AI_TOKEN_[A-Z0-9_]+", model["token_env"]))
    url = model["base_url"]
    match = re.fullmatch(r"https://[a-z0-9-]+(?:[.][a-z0-9-]+)*(?::([1-9][0-9]{0,4}))?(?:/v1)?", url)
    require(len(url) <= 2048 and match)
    port = match.group(1)
    require(not port or (port != "443" and int(port) <= 65535))
    tokens.add(model["token_env"])

for key, group in policy["groups"].items():
    require(uuid.fullmatch(key))
    require(isinstance(group, dict) and group.keys() == {"profile", "catalogs", "compute", "ai"})
    require(group["profile"] in ("admin", "user"))
    catalogs = group["catalogs"]
    require(isinstance(catalogs, list) and all(isinstance(c, str) and identifier.fullmatch(c) for c in catalogs))
    visible = set(catalogs)
    require(len(visible) == len(catalogs))
    for catalog, engine in grants(group["compute"], ("catalog", "engine")):
        require(catalog in visible and identifier.fullmatch(engine))
    for model_id, action in grants(group["ai"], ("model", "action")):
        require(model_id in policy["models"] and action in ("chat", "generate_sql"))

base = Path(__file__).resolve().parents[1] / "apps/homelab/aster/deployment-server.yaml"
deployment = yaml.safe_load(base.read_text())
pod = deployment["spec"]["template"]["spec"]
server = next(c for c in pod["containers"] if c["name"] == "server")
server["image"] = args.image
server["readinessProbe"]["httpGet"]["path"] = "/readyz"
env = server["env"]
issuer = next(e["value"] for e in env if e["name"] == "ASTER_OIDC_ISSUER")
origin = urlsplit(issuer)
if origin.scheme != "https" or not origin.hostname or origin.username is not None:
    parser.error("expected a trusted HTTPS issuer")
if any(e["name"] in {"ASTER_GRANTS", "ASTER_DEV_LOGIN"} or e["name"].startswith("ASTER_SHARED_MODEL") for e in env):
    parser.error("legacy access settings conflict with managed policy")


def secret(name, source, key):
    env.append({"name": name, "valueFrom": {"secretKeyRef": {"name": source, "key": key}}})


env.extend([
    {"name": "ASTER_ACCESS_POLICY_FILE", "value": "/etc/aster/access/policy.json"},
    {"name": "ASTER_ACCESS_POLICY_SHA256", "value": args.sha256},
    {"name": "ASTER_AUTHENTIK_EDITOR_GROUP_UUID", "value": args.editor_group_uuid},
    {"name": "ASTER_IDP_USER_UUID_CLAIM", "value": args.uuid_claim},
    {"name": "ASTER_AUTHENTIK_API_ORIGIN", "value": f"https://{origin.netloc}/"},
])
secret("ASTER_AUTHENTIK_READ_TOKEN", "aster-authentik-reader-secret", "authentik_read_token")
secret("ASTER_PERSONAL_MODEL_KEYS", "aster-personal-models", "keys")
secret("ASTER_PERSONAL_MODEL_ACTIVE_KEY", "aster-personal-models", "active_key")
for name in sorted(tokens):
    secret(name, "aster-ai-tokens", name)
for key in ("ASTER_ENGINES", "ASTER_CATALOGS", "ASTER_CATALOG_BINDINGS"):
    secret(key, "aster-backends", key)

config = {
    "apiVersion": "v1", "kind": "ConfigMap", "immutable": True,
    "metadata": {"name": "aster-access-" + args.sha256, "namespace": deployment["metadata"]["namespace"]},
    "data": {"policy.json": raw.decode("utf-8")},
}
pod["volumes"].extend([
    {"name": "access", "configMap": {"name": config["metadata"]["name"]}},
    {"name": "backend", "secret": {"secretName": "aster-backends",
                                    "items": [{"key": "trino-ca.pem", "path": "trino-ca.pem"}]}},
])
for name in ("access", "backend"):
    server["volumeMounts"].append({"name": name, "mountPath": f"/etc/aster/{name}", "readOnly": True})
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": [config, deployment]}))
