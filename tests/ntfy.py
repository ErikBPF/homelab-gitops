"""Check the private UnifiedPush workload and its access boundaries."""
from pathlib import Path
import shutil
import subprocess
import tempfile

import yaml


def render(path):
    return list(yaml.safe_load_all(subprocess.check_output(["kubectl", "kustomize", path], text=True)))


apps = render("clusters/kepler/apps")
assert any(r["kind"] == "Application" and r["metadata"]["name"] == "ntfy"
           and r["spec"]["project"] == "home-services-ntfy"
           and r["spec"]["source"]["path"] == "apps/home-services/ntfy"
           and r["spec"]["destination"]["namespace"] == "ntfy" for r in apps)
resources = render("apps/home-services/ntfy")
assert all(r["metadata"]["namespace"] == "ntfy" for r in resources)
assert sorted(r["kind"] for r in resources) == [
    "Certificate", "Certificate", "Deployment", "ExternalSecret", "Ingress",
    "Issuer", "Issuer", "NetworkPolicy", "Service"
]
project, = [r["spec"] for r in apps if r["kind"] == "AppProject"
            and r["metadata"]["name"] == "home-services-ntfy"]
assert project["destinations"] == [{"server": "https://kubernetes.default.svc", "namespace": "ntfy"}]
assert not project.get("clusterResourceWhitelist")
assert {(i["group"], i["kind"]) for i in project["namespaceResourceWhitelist"]} == {
    (r["apiVersion"].rpartition("/")[0], r["kind"]) for r in resources
}
specs = {r["kind"]: r["spec"] for r in resources}
assert specs["Deployment"]["replicas"] == 1
assert specs["Service"]["type"] == "ClusterIP"
assert not specs["Service"].get("externalIPs")
host = "ntfy.homelab.pastelariadev.com"
ingress = next(r for r in resources if r["kind"] == "Ingress")
assert ingress["metadata"]["annotations"]["traefik.ingress.kubernetes.io/router.entrypoints"] == "websecure"
assert ingress["metadata"]["annotations"]["traefik.ingress.kubernetes.io/router.tls"] == "true"
assert specs["Ingress"]["ingressClassName"] == "traefik"
assert specs["Ingress"]["tls"] == [{"hosts": [host], "secretName": "ntfy-ingress-tls"}]
issuers = {r["metadata"]["name"]: r["spec"] for r in resources if r["kind"] == "Issuer"}
certs = {r["spec"]["secretName"]: r["spec"] for r in resources if r["kind"] == "Certificate"}
assert issuers == {"ntfy-bootstrap": {"selfSigned": {}}, "ntfy-ca": {"ca": {"secretName": "ntfy-ca"}}}
assert certs["ntfy-ca"]["isCA"]
assert certs["ntfy-ca"]["issuerRef"] == {"name": "ntfy-bootstrap", "kind": "Issuer"}
assert certs["ntfy-ingress-tls"]["issuerRef"] == {"name": "ntfy-ca", "kind": "Issuer"}
assert certs["ntfy-ingress-tls"]["dnsNames"] == [host]
assert [rule["host"] for rule in specs["Ingress"]["rules"]] == [host]
policy = specs["NetworkPolicy"]
assert policy["podSelector"] == {} and set(policy["policyTypes"]) == {"Ingress", "Egress"}
assert not policy.get("egress")
assert policy["ingress"] == [{
    "from": [{
        "namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "traefik"}},
        "podSelector": {"matchLabels": {"app.kubernetes.io/name": "traefik"}},
    }],
    "ports": [{"protocol": "TCP", "port": 8080}],
}]

eso = specs["ExternalSecret"]
assert eso["secretStoreRef"] == {"kind": "ClusterSecretStore", "name": "vault-home-services"}
assert not eso.get("dataFrom")
assert eso["data"] == [{"secretKey": "NTFY_AUTH_USERS",
                        "remoteRef": {"key": "home-services/ntfy", "property": "NTFY_AUTH_USERS"}}]
pod = specs["Deployment"]["template"]["spec"]
assert not pod["automountServiceAccountToken"]
env = {e["name"]: e for e in pod["containers"][0]["env"]}
assert env["NTFY_BASE_URL"]["value"] == "https://" + host
assert env["NTFY_AUTH_FILE"]["value"]
assert env["NTFY_AUTH_DEFAULT_ACCESS"]["value"] == "deny-all"
assert env["NTFY_AUTH_USERS"]["valueFrom"]["secretKeyRef"] == {
    "name": eso["target"]["name"], "key": "NTFY_AUTH_USERS"
}
assert set(env["NTFY_AUTH_ACCESS"]["value"].split(",")) == {"conduit:up*:ro", "publisher:up*:wo"}
for option in ("ENABLE_SIGNUP", "ENABLE_LOGIN", "VISITOR_SUBSCRIBER_RATE_LIMITING"):
    assert env["NTFY_" + option]["value"] == "false"

# Exercise the staged grant without changing the auto-synced application.
with tempfile.TemporaryDirectory() as temp:
    preview = Path(temp) / "ntfy"
    shutil.copytree("apps/home-services/ntfy", preview)
    config = preview / "kustomization.yaml"
    desired = yaml.safe_load(config.read_text())
    desired["resources"].append("argus/auth.yaml")
    desired.setdefault("patches", []).append({"path": "argus/patches.yaml"})
    config.write_text(yaml.safe_dump(desired))
    staged = render(preview)
assert all(r["metadata"]["namespace"] == "ntfy" for r in staged)
assert [r for r in staged if r["kind"] not in ("Deployment", "ExternalSecret")] == [
    r for r in resources if r["kind"] not in ("Deployment", "ExternalSecret")]
stores = {r["metadata"]["name"]: r["spec"] for r in staged if r["kind"] == "ExternalSecret"}
assert set(stores) == {"ntfy-auth", "argus-ntfy-auth"}
for name, path in (("ntfy-auth", "home-services/ntfy"), ("argus-ntfy-auth", "home-services/argus-ntfy")):
    eso = stores[name]
    assert eso["secretStoreRef"] == {"kind": "ClusterSecretStore", "name": "vault-home-services"}
    assert not eso.get("dataFrom") and eso["target"] == {"name": name}
    assert eso["data"] == [{"secretKey": "NTFY_AUTH_USERS",
                            "remoteRef": {"key": path, "property": "NTFY_AUTH_USERS"}}]
deployment, = [r["spec"] for r in staged if r["kind"] == "Deployment"]
container, = deployment["template"]["spec"]["containers"]
staged_env = container.pop("env")
container["env"] = pod["containers"][0]["env"]
assert deployment == specs["Deployment"]
for item in container["env"]:
    if item["name"] not in ("NTFY_AUTH_USERS", "NTFY_AUTH_ACCESS"):
        assert item in staged_env
env = {e["name"]: e for e in staged_env}
assert len(env) == len(staged_env) == len(container["env"]) + 2
for var, name in (("MOBILE_AUTH_USERS", "ntfy-auth"), ("ARGUS_AUTH_USERS", "argus-ntfy-auth")):
    assert list(env).index(var) < list(env).index("NTFY_AUTH_USERS")
    assert env[var]["valueFrom"]["secretKeyRef"] == {"name": name, "key": "NTFY_AUTH_USERS"}
assert env["NTFY_AUTH_USERS"]["value"] == "$(MOBILE_AUTH_USERS),$(ARGUS_AUTH_USERS)"
assert set(env["NTFY_AUTH_ACCESS"]["value"].split(",")) == {
    "conduit:up*:ro", "publisher:up*:wo",
    "conduit:argus-incidents:ro", "svc-argus-ntfy-incident-publisher:argus-incidents:wo",
}
