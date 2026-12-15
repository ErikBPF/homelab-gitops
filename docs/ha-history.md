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
Never delete a PVC to retry. Revert the Application to halt jobs and service.
Namespace and backup claim resist automatic deletion. StatefulSet claims
use the default retain behavior. Inspect data before any manual retirement.

The rendered-resource test failed on the absent application. After the changes
`python tests/ha-history.py` passed. `bash tests/ha-history-restore.sh` exercised
the pinned image in isolation. It checked password drift, hostname rejection,
atomic publication and restored a vector through GPG. It uses an ephemeral
test recipient. Live secret values, NFS permissions and cluster recovery remain
unverified.
