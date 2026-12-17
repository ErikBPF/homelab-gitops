# HA history database rollout

## Scope and dependencies

This database-only change enables no recording. The dedicated namespace has
no receiver, application login or ingress. The database admits only its backup
role over TLS. A separate change must authorize and install any history schema
and client roles. Database availability does not imply consent to capture.

Before merge, finish the homelab-iac history bootstrap and verify a recovery
owner can decrypt a sample. Argo automatically reconciles main. Confirm the
root project, namespace and updated vault-home-services namespace selector
are synced. The ExternalSecret reads six selected properties from
`home-services/ha-history`. Never copy the recovery private key to Kubernetes.

## Verify

Use the verified Kepler context. Confirm the ExternalSecret is Ready,
postgres-0 passes its actual TLS login probe, the NetworkPolicies are enforced,
and UID 999 can write the NFS backup volume. Run a one-off Job from the
history-backup CronJob after rollout. Check its completion and independently
restore its encrypted output into a disposable PostgreSQL 18 instance with
pgvector. Keep the private key on the recovery system. Use shell pipefail
and discard the entire restore target on any pipeline failure.

```sh
set -o pipefail
gpg --decrypt "$dump" | pg_restore --exit-on-error --no-owner --no-acl -d "$empty_scratch_db"
```

Verify the vector extension and expected row counts. Recreate roles and
privileges from reviewed definitions. A database dump excludes cluster roles.
Never restore expired or withdrawn data to service.

The single replica uses 8 GiB of node-local storage. Daily 04:37 UTC encrypted
dumps use a separate 96 GiB nfs-slow claim with seven-day cleanup after
successful writes. NFS allocation can be shared or thinly provisioned. Verify
space for a fresh full dump and investigate failed Jobs or a last success older
than 26 hours. An outage can extend retention. There is no off-site replica or
point-in-time recovery in this change. Keep capture disabled until monitoring,
withdrawal, encryption at rest and retention have been verified separately.

## Recovery and validation

Bootstrap SQL runs on first initialization. Refreshing a Secret does not
change a PostgreSQL role. Coordinate ALTER ROLE, ESO refresh, restart and a
new recovery drill for credential changes. Recover an interrupted first boot
by inspecting the retained database before repairing missing initialization.
Never delete a PVC to retry.

### Stop or retire the database

The rendered Application lacks a cascading deletion finalizer. Removing it
can leave both workloads running. Argo self-heal also reverses manual changes.
Use separate reviewed changes and verify each sync in the Kepler context.

1. Keep the Application and namespace. Set `spec.suspend: true` on the
   `history-backup` CronJob in `apps/home-services/ha-history/resources.yaml`.
   Wait for Argo to sync and verify suspension. Wait for all active Jobs
   including manual backups to finish. Investigate any failed or stalled
   backup before proceeding.
2. Keep the CronJob suspended. Set `spec.replicas: 0` on StatefulSet
   `postgres`. Wait for sync, shutdown of `postgres-0` and removal of all
   database endpoints and backup pods. Verify both PVCs remain Bound to their
   original volumes. Stop if either claim is missing or changed.
3. For a pause, leave the stopped resources under Argo. For retirement,
   remove the child Application only after those checks. Retain the namespace,
   policies and both claims. Recheck the stopped workloads and claims after
   root sync. Inspect retained objects before separately authorized cleanup.
   Keep backup retention under operator control while the CronJob is suspended.

Run the relevant checks after each stage with the verified context selected.

```sh
kubectl -n ha-history get cronjob history-backup -o jsonpath='{.spec.suspend}'
kubectl -n ha-history get jobs,pods
kubectl -n ha-history get statefulset postgres
kubectl -n ha-history get endpointslices -l kubernetes.io/service-name=postgres
kubectl -n ha-history get pvc data-postgres-0 history-backups
```

To resume, sync one database replica first. Verify readiness and a manual
encrypted backup and restore before resuming the schedule.

### Validation

The rendered-resource test failed on the absent application. After the changes
`python tests/ha-history.py` passed. `bash tests/ha-history-restore.sh` exercised
the pinned image in isolation. It checked password drift, hostname rejection,
atomic publication and restored a vector through GPG. It uses an ephemeral
test recipient. Live secret values, NFS permissions and cluster recovery remain
unverified.
