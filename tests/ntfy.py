"""Check the private UnifiedPush workload and its access boundaries."""
import subprocess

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
