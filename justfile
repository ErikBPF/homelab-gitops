# homelab-gitops — bootstrap + ops recipes (servarr-style)
# Uses your existing kubeconfig context for the stable homelab cluster.

set shell := ["bash", "-uc"]

ctx := "homelab"
ns  := "argocd"
argo_ctx := if env("KUBE_CONTEXT", "") == "" { ctx } else { env("KUBE_CONTEXT") }

test:
    scripts/with-validation-tools.sh scripts/validate.sh

# Disposable local QEMU test only; never uses the host Kubernetes context.
test-alloy-replica image_archive:
    bash tests/replica/run.sh {{quote(image_archive)}}

test-alloy-tls-replica image_archive:
    bash tests/replica/run.sh --tls {{quote(image_archive)}}

capacity:
    bash scripts/capacity.sh

# One-time: install Argo CD (local wrapper chart), then apply the root app-of-apps.
# Argo then reconciles everything in this repo — including its own release.
bootstrap:
    helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
    helm repo update argo
    helm dependency update ./argocd
    helm upgrade --install argocd ./argocd \
        --namespace {{ns}} --create-namespace --kube-context {{ctx}} --wait
    kubectl --context {{ctx}} apply -f clusters/kepler/apps/projects.yaml
    kubectl --context {{ctx}} apply -f bootstrap/root-app.yaml
    @echo ":: bootstrapped. 'just password' for the admin pw, 'just ui' for access."

# Sync one app at an explicitly reviewed Git revision.
sync revision app="root":
    scripts/sync.sh {{quote(revision)}} {{quote(app)}}

# Grant platform permissions without reconciling unrelated root resources.
sync-platform-project revision:
    scripts/sync.sh {{quote(revision)}} root platform-project

# What Argo sees.
status:
    kubectl --context {{quote(argo_ctx)}} -n {{ns}} get applications -o wide

# Value-free active Grafana inventory. Fails if Kubernetes or Grafana is unavailable.
grafana-alert-status:
    scripts/grafana-alert-status.sh

# Recreate first-wave workload values and Wazuh certificates in Vault.
# Reads an OpenBao operator token from stdin; preserves only shared webhooks.
bootstrap-runtime-secrets:
    scripts/bootstrap-runtime-secrets.sh

# Rotate only Grafana's admin password; preserves all other monitoring values.
# Reads an OpenBao operator token from stdin and never prints secret material.
rotate-grafana-admin-password:
    scripts/rotate-grafana-admin-password.sh

# Create-only bcrypt records. Operator token on stdin, passwords in ntfy-runtime.secrets.json.
bootstrap-ntfy-runtime:
    uv run --no-project --no-build --with bcrypt==5.0.0 python scripts/bootstrap-ntfy-runtime.py

# Create only the Argus publisher bcrypt record. No change to mobile records.
bootstrap-argus-ntfy-runtime:
    uv run --no-project --no-build --with bcrypt==5.0.0 python scripts/bootstrap-ntfy-runtime.py --argus

# Fill missing runtime settings after provisioning the Cognee pull configuration. Operator token on stdin.
bootstrap-cognee-runtime:
    scripts/bootstrap-cognee-runtime.sh

cognee-backup:
    scripts/cognee-backup.sh

cognee-restore-drill backup="":
    scripts/cognee-restore-drill.sh {{quote(backup)}}

# Install the cert-manager Cloudflare DNS-01 token without exposing its value.
# Reads the token from stdin.
bootstrap-monitoring-dns01-token:
    scripts/bootstrap-monitoring-dns01-token.sh

# Ask ESO to refresh every declared runtime secret immediately.
reconcile-runtime-secrets:
    kubectl --context {{ctx}} annotate externalsecrets.external-secrets.io --all --all-namespaces \
        force-sync="$(date +%s)" --overwrite

status-alloy:
    kubectl --context {{ctx}} -n monitoring get pods -l app.kubernetes.io/instance=alloy-metrics -o wide
    kubectl --context {{ctx}} -n monitoring describe pods -l app.kubernetes.io/instance=alloy-metrics
    kubectl --context {{ctx}} -n monitoring logs -l app.kubernetes.io/instance=alloy-metrics -c alloy --tail=100

restart-alloy:
    kubectl --context {{ctx}} -n monitoring rollout restart deployment/alloy-metrics
    kubectl --context {{ctx}} -n monitoring rollout status deployment/alloy-metrics --timeout=2m

diff app="root":
    kubectl --context {{quote(argo_ctx)}} -n {{ns}} exec statefulset/argocd-application-controller -- argocd app diff {{quote(app)}} --core

# Validate charts render before pushing (catches bad values locally).
[positional-arguments]
template component:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ ! $1 =~ ^[a-z0-9][a-z0-9-]*$ || ! -f ./platform/$1/Chart.yaml ]]; then
        echo "Expected a chart name under platform/" >&2
        exit 2
    fi
    helm dependency update "./platform/$1"
    helm template "$1" "./platform/$1"

ui:
    @echo "Argo UI (via ingress): https://argocd.k8s.pastelariadev.com"
    @echo "or: kubectl --context {{ctx}} -n {{ns}} port-forward svc/argocd-server 8080:443"

password:
    kubectl --context {{ctx}} -n {{ns}} get secret argocd-initial-admin-secret \
        -o jsonpath='{.data.password}' | base64 -d; echo

# Produce a bounded Authentik dump using the deployed CronJob.
backup-authentik:
    bash scripts/authentik-backup.sh

# Check an offsite-retrieved bundle in an isolated PostgreSQL/AuthentiK pod.
restore-drill-authentik bundle:
    bash scripts/authentik-restore-drill.sh {{quote(bundle)}}

# Explicit isolated local restore; requires a private retrieved bundle, no live API.
wazuh-restore-drill bundle:
    python3 scripts/wazuh-restore-drill.py {{quote(bundle)}}
