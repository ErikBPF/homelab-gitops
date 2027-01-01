# Private ntfy for Android UnifiedPush

Set the ntfy Android app's default server to `https://ntfy.homelab.pastelariadev.com`,
configure its `conduit` account and select ntfy in Conduit's push settings.
Keep Tailscale connected. Changing the distributor URL requires registering
the subscription again. Conduit chat works independently of push.

## Trust boundaries

[UnifiedPush with ntfy](https://unifiedpush.org/users/distributors/ntfy/)
normally permits anonymous writes to generated topics. Here a dedicated
[Hermes sender](https://github.com/cogwheel0/conduit-hermes-push) must authenticate.
Stock anonymous sends fail. Check the exact HTTPS origin and Android endpoint
path before attaching credentials, preserve `?up=1`, refuse redirects, and
suppress endpoint and header logs. The publisher can write any `up*` topic.
The subscriber can read any such topic. Use this instance for one subscriber.

Discovery's SWAG must preserve Host, Authorization and WebSocket upgrades.
The shared Kepler load balancer also listens on the LAN. A direct request
with the right Host can bypass SWAG, so ntfy itself denies unauthenticated
reads and writes. Verify this externally before enabling push. The pod accepts
only Traefik traffic and has no egress. The dedicated Argo project grants
seven namespaced kinds only in ntfy, keeping issuer permissions out of
the shared home-services project.

## Provisioning

1. In the GitOps checkout create the ignored, operator-owned file
   `ntfy-runtime.secrets.json` with mode 0600. Its only JSON keys are
   `NTFY_SUBSCRIBER_PASSWORD` and `NTFY_PUBLISHER_PASSWORD`. Use two distinct
   random 43-character base64url passwords. Keep both out of shell history.
2. Feed the OpenBao operator token on stdin to `just bootstrap-ntfy-runtime`.
   As with the other runtime recipes, verify the Discovery SSH destination
   first and use `BAO_SSH` and `BAO_SSH_PORT` if the alias differs.
   The recipe creates `secret/data/home-services/ntfy` with CAS zero and
   verifies its only property, `NTFY_AUTH_USERS`, containing two bcrypt
   records. It accepts an existing match and refuses rotation. Other
   namespaces in this ESO lane can request these hashes. Keep plaintext
   out of this path.
3. Transfer only the publisher password to the dedicated sender via its
   owner's approved handoff. Transfer only the subscriber password to the
   phone. The recipe leaves the handoff for these transfers. Remove it
   after both transfers and verification.
4. Before merging, run `BASE_SHA=origin/main just test` and
   `python3 scripts/check-image-policy.py --age --base origin/main`.
   Wait for the age gate. Version 2.41.0 fixes
   [GHSA-gmvg-72jh-7qq2](https://github.com/binwiederhier/ntfy/security/advisories/GHSA-gmvg-72jh-7qq2).
   Preview the rendered root, external-secrets and ntfy resources.
   Ensure cert-manager, its webhook and the home-services Vault store are
   Ready. Merging to main automatically reconciles and prunes these apps.
   Use `just status` after merge. Reserve `just sync <merged-sha> <app>`
   for exact-revision recovery.

## Activation and recovery

Verify both namespaced Issuers (`ntfy-bootstrap`, `ntfy-ca`) and Certificates
(`ntfy-ca`, `ntfy-ingress`) are Ready. Require a Ready ExternalSecret
`ntfy-auth`, healthy Deployment and enforced network policy. Export **only**
the public CA from the leaf Secret for SWAG using the approved context.

```bash
set -euo pipefail
ca=$(mktemp)
trap 'rm -f "$ca"' EXIT
kubectl --context "${KUBE_CONTEXT:-homelab}" -n ntfy get secret ntfy-ingress-tls \
  --allow-missing-template-keys=false -o jsonpath='{.data.ca\.crt}' | base64 -d >"$ca"
openssl x509 -in "$ca" -noout -ext basicConstraints | grep -q 'CA:TRUE'
openssl verify -check_ss_sig -CAfile "$ca" "$ca" >&2
openssl x509 -in "$ca" -noout -fingerprint -sha256 >&2
openssl x509 -in "$ca" -outform PEM
```

Pin the verified public PEM at `/config/nginx/ntfy/ca.pem` only for this
upstream. Require SNI and hostname verification against the exact ntfy
hostname. Never export private keys. For [CA rotation](https://cert-manager.io/docs/configuration/ca/),
issue a new namespaced CA before the old one expires, stage both public
roots in the route's trust bundle, then change the leaf issuer. Verify
the renewed chain from SWAG before retiring the old root. The current
configuration retains the CA key on renewal and rotates the leaf key.

Check that anonymous users, reversed roles and unrelated topics are denied.
Verify private access from the phone and sender independently. After a
credential rotation, wait for the ESO refresh and restart the pod because
it reads the environment at startup. In-memory notifications can be lost
on restart. For rollback disable the sender, withdraw SWAG access and
revoke credentials before reverting the Argo resources. Pruning can remove
the namespace and CA. Recreating them requires a fresh SWAG trust pin.

## Argus incident links (staged)

The files under `argus/` are absent from the live Kustomization. The current
subscriber and publisher keep their UnifiedPush permissions. Run
`python3 tests/ntfy.py` to render both the current app and the proposed
change in a temporary directory. Run `python3 tests/ntfy-runtime.py` to
exercise the operator recipe with synthetic credentials and mocked transport.

The proposed topic is `argus-incidents`. The phone reuses the `conduit`
account for read access. Only `svc-argus-ntfy-incident-publisher` gets write
access. A notification links to the incident in Discord. Receiving or opening
it grants no remediation permission. Keep notification text generic and leave
the decision, operator identity check and timeout in Discord.

### Future activation

1. Obtain separate authorization for provisioning and activation. Confirm
   the target with the same operator checks used for the mobile bootstrap.
2. Prepare the ignored, owner-only mode 0600 `argus-ntfy-runtime.secrets.json`
   with only `ARGUS_NTFY_PASSWORD`, an independent random 43-character
   base64url password. Feed the OpenBao operator token to
   `just bootstrap-argus-ntfy-runtime` on stdin. It creates and verifies
   a single bcrypt record under `secret/data/home-services/argus-ntfy`
   using CAS zero. Existing mobile records are never read or written.
3. Transfer the same publisher password to the dedicated sender through
   its owner's sanctioned handoff. Remove the temporary handoff after
   both transfers are verified. Do not put plaintext in the ESO lane.
4. In a separate reviewed change append `argus/auth.yaml` to `resources`
   and add `patches: [{path: argus/patches.yaml}]` in
   `apps/home-services/ntfy/kustomization.yaml`. Promote the preview
   assertions in `tests/ntfy.py` to the active render. Require no image
   change. Check both ExternalSecrets and Deployment readiness. The
   environment expands the two bcrypt lists in declaration order.
5. Coordinate the exact topic route in SWAG and sender rollout last.
   Verify denied anonymous access, reversed roles and cross-topic writes,
   plus both mobile subscriptions. Use synthetic fixtures for testing.
   A failed notification must never approve or suppress a decision.

To roll back, stop incident publishing, withdraw its SWAG access and revert
the two references in the Kustomization. Verify the base UnifiedPush route.
The deployment reads its environment at startup and may lose in-memory
notifications on restart. Revoke the dedicated credential separately.
