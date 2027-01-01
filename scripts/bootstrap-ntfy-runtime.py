"""Create a dedicated ntfy bcrypt record set. Never rotate an existing credential."""
import json
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys

import bcrypt


MOBILE = {"conduit": "NTFY_SUBSCRIBER_PASSWORD", "publisher": "NTFY_PUBLISHER_PASSWORD"}
ARGUS = {"svc-argus-ntfy-incident-publisher": "ARGUS_NTFY_PASSWORD"}
REMOTE = r"""
set -euo pipefail
IFS= read -r token
curl -q --silent --noproxy '*' --connect-timeout 5 --max-time 30 \
    --header @<(printf 'X-Vault-Token: %s\n' "$token") \
    --header 'Content-Type: application/json' --write-out '\n%{http_code}' \
    http://127.0.0.1:8200/v1/secret/data/home-services/
"""


def request(token, argus, payload=None):
    command = REMOTE.strip() + ("argus-ntfy" if argus else "ntfy")
    if payload is not None:
        command += " --data-binary @-"
    result = subprocess.run(
        ["ssh", "-o", "BatchMode=yes", "-p", os.getenv("BAO_SSH_PORT", "2222"),
         "--", os.getenv("BAO_SSH", "discovery"), "bash -c " + shlex.quote(command)],
        input=token + "\n" + (json.dumps(payload) if payload else ""),
        text=True, capture_output=True, check=True, timeout=50,
    )
    body, status = result.stdout.strip().rsplit("\n", 1)
    if status == "404" and payload is None and json.loads(body) == {"errors": []}:
        return None
    if status != "200":
        raise ValueError
    return json.loads(body)


def main():
    if sys.argv[1:] not in ([], ["--argus"]):
        raise ValueError
    argus = bool(sys.argv[1:])
    roles = ARGUS if argus else MOBILE
    handoff = Path("argus-ntfy-runtime.secrets.json" if argus else "ntfy-runtime.secrets.json")
    token = sys.stdin.readline().removesuffix("\n")
    if not re.fullmatch("[!-~]+", token):
        raise ValueError
    with os.fdopen(os.open(handoff, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)) as file:
        info = os.fstat(file.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1
                or stat.S_IMODE(info.st_mode) != 0o600 or info.st_size > 4096):
            raise ValueError
        data = json.load(file)
    if set(data) != set(roles.values()) or len(set(data.values())) != len(roles):
        raise ValueError
    if not all(re.fullmatch(r"[A-Za-z0-9_-]{43}", v) for v in data.values()):
        raise ValueError

    record = request(token, argus)
    if record is None:
        users = ",".join(
            f"{role}:{bcrypt.hashpw(data[key].encode(), bcrypt.gensalt(12)).decode()}:user"
            for role, key in roles.items()
        )
        request(token, argus, {"options": {"cas": 0}, "data": {"NTFY_AUTH_USERS": users}})
        record = request(token, argus)
    stored = record["data"]["data"]
    if set(stored) != {"NTFY_AUTH_USERS"}:
        raise ValueError
    for role, row in zip(roles, stored["NTFY_AUTH_USERS"].split(","), strict=True):
        name, hashed, access = row.split(":")
        if name != role or access != "user" or not hashed.startswith("$2b$12$"):
            raise ValueError
        if not bcrypt.checkpw(data[roles[role]].encode(), hashed.encode()):
            raise ValueError

    print("Verified Argus ntfy publisher in OpenBao." if argus else "Verified ntfy subscriber and publisher in OpenBao.")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("ntfy bootstrap failed. Check handoff, permissions and existing record.")
