# Argus incident notifications, staging review

## Outcome and boundary

Operator request “continue. Also lets make those come via ntfy.” The existing
phone subscriber should see a private incident link. Only Discord decides
whether an action is allowed. No notification itself approves a restart.
Publishing this change must leave the existing auto-synced application intact.

The active deployment on GitOps `4eb5b11` accepts two bcrypt records. The
[proposed grant](../apps/home-services/ntfy/argus/patches.yaml) adds one
independent write-only publisher, grants the current phone read-only access
to `argus-incidents` and preserves the original topic rules. The publisher
password remains outside GitOps. The staged ExternalSecret requests only
the new hash record in the existing home-services lane.

## Evidence and decisions

- [Private push](../apps/home-services/ntfy/private-push.feature) is covered
  by `python3 tests/ntfy.py`. A base-only preview failed the expected additional
  ExternalSecret assertion. The final preview renders both patches in a
  disposable copy and checks separate hash sources, effective ACLs, variable
  expansion order and unchanged deployment fields. The current application
  still renders byte-for-byte like the base.
- [Bootstrap](../scripts/bootstrap-ntfy-runtime.feature) is covered by
  `python3 tests/ntfy-runtime.py`. The first valid Argus seed failed before
  the recipe was added. Both bootstrap profiles now pass with synthetic
  credentials, mocked SSH and curl, including conflict and handoff checks.
- A standalone second rendering of the same deployment counted as a new image
  consumer, triggering the 72-hour gate at 57.4 hours. Keep one existing
  workload. The unreferenced patch adds no image and preview checks reject
  any image change. No policy exemption was used.

## Next gate and recovery

Follow the [operator sequence](../apps/home-services/ntfy/README.md#future-activation)
only after separate approval. Activation requires both credential transfers,
reviewed SWAG and sender changes, readiness checks and a later GitOps change.
Revert the two activation references to restore base access. No live delivery
or credential transfer was tested.
