# Retiring Immich, Karakeep, MCP Echo and OpenWebUI on Kepler

Follow the [retirement contract](workload-retirement.feature). The root owns
all four namespaces. Keep them, the seven claims, the bound volumes, recovery
Secrets and default-deny policies. The chart sources can be recovered from
`15b2e021`. Servarr owns the public proxy. Identity and Vault records stay intact.

## Before merge

Root and child syncs are automatic. Stop if another revision is deploying,
a child Application has any deletion finalizer, the rendered root would
prune a namespace, or live inventory differs from the reviewed resources.
Do not sync an empty child or cascade-delete an Application.

Record the namespace and claim UIDs, bound PV names and UIDs. Check that the
claims have no owner references, that the Immich StatefulSet retains claims,
and that no other workload shares the namespaces. Hold Secret UIDs and data
in memory for equality checks without printing or writing their contents.

| Namespace | Claims | Workload controllers |
| --- | --- | --- |
| immich | immich-library, immich-machine-learning, immich-postgres, immich-valkey | immich-server, immich-machine-learning, immich-valkey, StatefulSet immich-postgres |
| karakeep | data-pvc, meilisearch-pvc | web, chrome, meilisearch |
| mcp-echo | none | mcp-echo |
| openwebui | openwebui | openwebui |

## After merge

Verify root reconciliation at the merged SHA and absence of the four child
Applications. Verify the new project destinations, both ClusterSecretStore
allowlists, monitoring targets and LiteLLM policy. Compare retained state
with the baseline. Stop on any unexpected change.

With the verified Kepler context, delete only previously inventoried resources
tracked by those four Applications. Remove Ingresses first, then frontends
and workers before their backing services. Allow graceful termination. Remove
the retired Services, app-specific ServiceAccounts, ConfigMaps and
`allow-runtime` policies. Delete ExternalSecrets `immich/immich`,
`karakeep/karakeep` and `openwebui/openwebui-app` with
`--cascade=orphan` so their generated Secrets survive. Never bulk-delete
namespaces or claims.

Verify all nine pods and their controllers and routes are absent, default
denies remain, and the four namespaces, seven bindings and all Secret
identities and contents still match. Check the remaining applications and
control plane. Identity checks do not prove a successful restore.

## Recovery

For an authorized recovery, restore the entire GitOps change through review.
Check retained claims, Secret adoption and store access before allowing
child sync. Restore public routes separately after application health checks.

## Langfuse

The recovery revision for this separate retirement is `bba3b32`. Keep Discovery
PostgreSQL and Kepler LiteLLM running. Verify a complete backup stream including
the LiteLLM spend log, disable the Discovery callbacks and route, then verify
that the Langfuse Application has no finalizers before root reconciliation.

Record all five bound claims, volumes and Secret identities before the change.
Require ownerless claims and Retain on StatefulSet deletion and scaling.
After root removes the child Application, remove only its ingress, web and
worker, then its Redis, SeaweedFS and PostgreSQL controllers. Orphan the
ClickHouseCluster and KeeperCluster dependents to retain operator credentials.
Remove the orphaned StatefulSets after checking claim retention again. Orphan
the five ExternalSecret targets. Keep all Secrets, PVCs, PVs, the namespace,
default-deny and Vault data. Remove retired services, service accounts,
configuration and the runtime allow policy. Stop on inventory or ownership
drift. Compare retained state with the baseline before closing recovery.
