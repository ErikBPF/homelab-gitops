# Retire Airflow from Kepler

**Status:** authorized retirement; preserve persistent data and recovery secrets.

The Kepler root no longer registers an Airflow Application. Its namespace stays
declared because deleting it would delete its PVCs. The chart, secret-capture
helper, project destination, and lane secret-store access have been removed.
The earlier executor-repair candidate was not deployed.

Before merge or any root pruning, record and validate all six bound PVC names,
UIDs, and PV bindings. Privately
hold every namespace Secret's UID and data in memory, including Helm release
records; never print values or store them in receipts. Use this same baseline
for every later comparison. Verify
every StatefulSet has `persistentVolumeClaimRetentionPolicy.whenDeleted` absent
or `Retain`. Confirm the namespace inventory contains only the retired Airflow
stack: four Deployments, three StatefulSets, and the Airflow worker scaler.

Immediately before merge, freshly verify that the live Airflow Application has
no deletion finalizers. A finalizer would make automatic root pruning delete
its managed PVCs; stop if one appeared. Merge after the required checks pass,
then sync the reviewed commit with `just sync "$SHA" root`. Confirm the Application
is absent and the namespace still exists, then compare retained PVCs and private
Secret identities/data against the pre-merge baseline. Stop on any mismatch.
Do not cascade-delete the Application: its managed resources include PVCs.

Root sync alone does not prove the secret-store restriction was applied. Run
`just sync "$SHA" external-secrets`, wait for that child to report the reviewed
revision as Synced and Healthy, and read the live `vault-homelab` ClusterSecretStore.
Its namespace conditions must exclude `airflow`; verify the actual namespace
match rather than relying only on the rendered source. Require this live gate
before declaring retirement complete.

Run the following only after those checks. The explicit context and namespace
bound every command. Removing the scaler first prevents worker recreation.

```sh
kubectl --context homelab -n airflow delete scaledobject airflow-worker --ignore-not-found --wait=true
kubectl --context homelab -n airflow delete deployments,statefulsets,cronjobs,jobs,pods,services,ingresses --all --wait=true --timeout=120s
kubectl --context homelab -n airflow delete externalsecrets --all --cascade=orphan --wait=true
```

Confirm there are no remaining pods, workload controllers, scalers, or services.
Compare the retained PVC identities and bindings with the initial inventory;
all six must match. Compare retained Secret UIDs and data with the private
pre-deletion snapshot; all must match, including Helm release records.
Do not delete the namespace, PVCs, PVs, secret values, or Helm recovery records.

Recovery requires a separately authorized redeployment of the prior chart and
the retained storage/secret configuration. Reverting only the registration is
insufficient after removing its chart. This retirement does not claim a backup
or restore drill and does not remove data from Vault.
