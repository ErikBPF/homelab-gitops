"""Exercise the bootstrap CLI with synthetic input and no network."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

script = Path("scripts/bootstrap-ntfy-runtime.py").resolve()
assert script.is_file(), "dedicated ntfy bootstrap missing"
token = "test-operator"
subscriber, publisher = "A" * 43, "B" * 43

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    handoff = root / "ntfy-runtime.secrets.json"
    mock = root / "ssh"
    mock.write_text("""#!/usr/bin/env python3
import sys, os
assert 'test-operator' not in str(sys.argv)
assert 'A'*43 not in str(sys.argv) and 'B'*43 not in str(sys.argv)
assert '/v1/secret/data/home-services/' + os.environ['EXPECTED_PATH'] in sys.argv[-1]
os.execvp('bash', ['bash','-c',sys.argv[-1]])
""")
    curl = root / "curl"
    curl.write_text("""#!/usr/bin/env python3
import json, sys, pathlib, os
state = pathlib.Path(os.environ['EXPECTED_PATH'])
assert 'test-operator' not in str(sys.argv)
assert 'A'*43 not in str(sys.argv) and 'B'*43 not in str(sys.argv)
headers = sys.argv[sys.argv.index('--header')+1]
assert open(headers[1:]).read().strip() == 'X-Vault-Token: test-operator'
if '--data-binary' in sys.argv:
    assert not state.exists()
    value = json.load(sys.stdin)
    assert value['options'] == {'cas': 0}
    assert list(value['data']) == ['NTFY_AUTH_USERS']
    assert 'A'*43 not in str(value) and 'B'*43 not in str(value)
    state.write_text(json.dumps(value['data']))
    print('{}')
    print('200')
elif state.exists():
    print(json.dumps({'data':{'data':json.loads(state.read_text())}}))
    print('200')
else:
    print('{"errors":[]}')
    print('404')
""")
    for file in (mock, curl):
        file.chmod(0o700)

    def run(ok, first=subscriber, second=publisher, mode=0o600, argus=False, extra=False):
        data = {"NTFY_SUBSCRIBER_PASSWORD": first, "NTFY_PUBLISHER_PASSWORD": second}
        if argus:
            data = {"ARGUS_NTFY_PASSWORD": first}
            if extra:
                data["NTFY_PUBLISHER_PASSWORD"] = second
        handoff.write_text(json.dumps(data))
        handoff.chmod(mode)
        result = subprocess.run(
            ["uv", "run", "--no-project", "--no-build", "--with", "bcrypt==5.0.0", "python", str(script),
             *(["--argus"] if argus else [])],
            cwd=root, input=token + "\n", text=True, capture_output=True,
            env=dict(os.environ, PATH=temp + ":" + os.environ["PATH"],
                     EXPECTED_PATH="argus-ntfy" if argus else "ntfy"),
        )
        assert all(s not in result.stdout + result.stderr for s in (subscriber, publisher, token, "$2b$"))
        assert (result.returncode == 0) == ok
        assert handoff.exists()

    backing = root / "backing"
    backing.touch(mode=0o600)
    handoff.symlink_to(backing)
    run(False)
    handoff.unlink()
    run(False, mode=0o644)
    run(False, first=publisher)
    run(False, second="x")
    state = root / "ntfy"
    assert not state.exists()
    run(True)
    before = state.read_bytes()
    run(True)
    run(False, second="C" * 43)
    assert state.read_bytes() == before
    state.write_text(json.dumps({"unrelated": "preserve"}))
    run(False)
    assert json.loads(state.read_text()) == {"unrelated": "preserve"}

    handoff = root / "argus-ntfy-runtime.secrets.json"
    incident = root / "argus-ntfy"
    run(False, argus=True, mode=0o644)
    run(False, argus=True, first="bad")
    run(False, argus=True, extra=True)
    assert not incident.exists()
    run(True, argus=True)
    before = incident.read_bytes()
    row = json.loads(before)["NTFY_AUTH_USERS"]
    assert row.startswith("svc-argus-ntfy-incident-publisher:$2b$12$") and row.endswith(":user")
    assert "," not in row
    run(True, argus=True)
    run(False, argus=True, first=publisher)
    assert incident.read_bytes() == before
    assert json.loads(state.read_text()) == {"unrelated": "preserve"}
