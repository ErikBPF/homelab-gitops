#!/usr/bin/env bash
set -euo pipefail

[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Validation tools require Linux x86_64' >&2; exit 1; }
source scripts/validation-versions
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
cache=${XDG_CACHE_HOME:-$HOME/.cache}/homelab-gitops
mkdir -p "$cache"
unset PYTHONHOME PYTHONPATH VIRTUAL_ENV PIP_TARGET PIP_PREFIX PIP_USER PIP_PYTHON PIP_ROOT
export PIP_CONFIG_FILE=/dev/null
export UV_PROJECT_ENVIRONMENT="$work/ha-tts"
python3 -m venv "$work"
export PATH="$work/bin:$PATH"
export HELM_CACHE_HOME="$work/helm/cache" HELM_CONFIG_HOME="$work/helm/config" HELM_DATA_HOME="$work/helm/data"
export KUBECONFIG=/dev/null

# Cache archives only. Verify bytes before extracting, including on cache hits.
install_tool() {
  local name=$1 url=$2 digest=$3 member=${4:-}
  local file=$cache/$digest
  if [[ ! -f $file ]]; then
    curl --retry 3 -fsSL "$url" -o "$work/download"
    echo "$digest  $work/download" | sha256sum --check --status
    mv "$work/download" "$file"
  fi
  echo "$digest  $file" | sha256sum --check >&2
  if [[ -n $member ]]; then
    tar -xOzf "$file" "$member" >"$work/bin/$name"
  else
    cp "$file" "$work/bin/$name"
  fi
  chmod +x "$work/bin/$name"
}

# Helm 4.3.3 rejects the external schema reference used by bjw-s (Immich).
install_tool helm "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" \
  "$HELM_SHA256" linux-amd64/helm
helm_version=$("$work/bin/helm" version --template '{{.Version}}')
if [[ $helm_version != "$HELM_VERSION" ]]; then
  echo "Expected Helm $HELM_VERSION, got $helm_version. Check HELM_SHA256." >&2
  exit 1
fi
install_tool kubectl https://dl.k8s.io/release/v1.37.3/bin/linux/amd64/kubectl \
  9a1b55af2795b25dd288dbef62387db9b5530087ab918d28c6ad067f2e3cb07c

install_tool kubeconform "https://github.com/yannh/kubeconform/releases/download/v${KUBECONFORM_VERSION}/kubeconform-linux-amd64.tar.gz" \
  "$KUBECONFORM_SHA256" kubeconform
install_tool promtool "https://github.com/prometheus/prometheus/releases/download/v${PROMETHEUS_VERSION}/prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz" \
  "$PROMETHEUS_SHA256" "prometheus-${PROMETHEUS_VERSION}.linux-amd64/promtool"
install_tool yq https://github.com/mikefarah/yq/releases/download/v4.54.1/yq_linux_amd64 \
  8e34fc298390875de416e6a4afcb8cabeceb25d9aa8506c1a2f9353cf702ea5f
install_tool just https://github.com/casey/just/releases/download/1.59.0/just-1.59.0-x86_64-unknown-linux-musl.tar.gz \
  409044617b6f06517c1035e55ca38c8c856ff8b650e41bc2aa1ef82d5903a23e just
python -m pip install --disable-pip-version-check --only-binary=:all: "PyYAML==$PYYAML_VERSION" "uv==$UV_VERSION" >&2
"$@"
