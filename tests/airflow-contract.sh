#!/usr/bin/env bash
set -euo pipefail

rendered=$(kubectl kustomize clusters/kepler/apps)
test -z "$(yq ea -r 'select(.kind == "Application" and .metadata.name == "airflow") | .metadata.name' - <<<"$rendered")"
test "$(yq ea -r 'select(.kind == "Namespace" and .metadata.name == "airflow") | .metadata.name' - <<<"$rendered")" = airflow
test ! -e apps/homelab/airflow/Chart.yaml
test ! -e scripts/capture-airflow-runtime-to-vault.sh
test "$(yq ea -r 'select(.kind == "AppProject" and .metadata.name == "homelab") | .spec.destinations[].namespace' - <<<"$rendered" | grep -xc airflow || true)" = 0
