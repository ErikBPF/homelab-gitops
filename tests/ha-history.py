"""Check the isolated history database and its backup boundary."""

import subprocess

import yaml


def render(path):
    return list(
        yaml.safe_load_all(
            subprocess.check_output(["kubectl", "kustomize", path], text=True)
        )
    )


root = render("clusters/kepler/apps")
assert any(
    r["kind"] == "Application"
    and r["metadata"]["name"] == "ha-history"
    and r["spec"]["project"] == "home-services"
    for r in root
)
resources = render("apps/home-services/ha-history")
assert all(r["metadata"]["namespace"] == "ha-history" for r in resources)


def one(kind):
    (obj,) = [r for r in resources if r["kind"] == kind]
    return obj["spec"]


assert one("Service").get("type", "ClusterIP") == "ClusterIP"
assert one("ExternalSecret")["secretStoreRef"]["name"] == "vault-home-services"
assert (
    one("StatefulSet")["volumeClaimTemplates"][0]["spec"]["storageClassName"]
    == "local-path"
)
assert one("PersistentVolumeClaim")["storageClassName"] == "nfs-slow"
assert one("CronJob")["concurrencyPolicy"] == "Forbid"
backup = one("CronJob")["jobTemplate"]["spec"]["template"]["spec"]
db = one("StatefulSet")["template"]["spec"]
for pod in (backup, db):
    assert pod["automountServiceAccountToken"] is False
    assert pod["securityContext"]["runAsNonRoot"]
    assert "@sha256:" in pod["containers"][0]["image"]
assert "POSTGRES_PASSWORD" not in str(backup) and "tls.key" not in str(backup)
assert "verify-full" in str(backup) and "recipient.asc" in str(backup)
assert db["containers"][0]["image"] == backup["containers"][0]["image"]
policies = [r["spec"] for r in resources if r["kind"] == "NetworkPolicy"]
assert any(
    p["podSelector"] == {} and set(p["policyTypes"]) == {"Ingress", "Egress"}
    for p in policies
)
assert not any(r["kind"] in ("Ingress", "RoleBinding") for r in resources)
for kind, docs in (("Namespace", root), ("PersistentVolumeClaim", resources)):
    (obj,) = [
        r
        for r in docs
        if r["kind"] == kind
        and (kind != "Namespace" or r["metadata"]["name"] == "ha-history")
    ]
    assert (
        obj["metadata"]["annotations"]["argocd.argoproj.io/sync-options"]
        == "Prune=false,Delete=false"
    )
assert "verify-full" in str(db["containers"][0]["readinessProbe"])
