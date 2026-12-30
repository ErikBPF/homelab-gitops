# Reader deadline review, 30 December 2026

> adapt monitoring. Lets then do a /rv and create prs

The [reader warning](alerting.md#approle-credential-review) reports the
earliest expiry across the IDs listed for a role. It cannot tell which ID
a host uses. Three Harbor warnings remained after successful private pulls.
The summary now gives the count, earliest listed UTC expiry and a reminder
to verify the installed ID before rotation. The rule still escalates even
when several IDs exist. Missing or failed inventory is distinct from zero.

At homelab-gitops `84fb93e`, the Discord rendering check failed on the
missing count. The PromQL check failed on missing query E. After adding
the diagnostic query, both passed. Running queries D and E against live
Prometheus returned the same six readers. Discovery, Endeavour and Kepler
had 9, 7 and 4 Harbor IDs respectively, with the same earliest deadline
of 4 January 2027 at 10:50 UTC. These counts describe the observed inventory.

Independent review of tree `10cbc1c2` found that the first test omitted
both diagnostics together. The revised test also omits each separately.
The [overlap scenario](../platform/monitoring/credential-expiry.feature)
is checked directly in `tests/monitoring-promql.py` and
`TestDiscordMessage` in `tests/grafana-alert-template_test.go`.
The Go test supplies a local time conversion function. It exercises the
templates without a live notification. No Gherkin runner is involved.

After rollout check rule health and compare a rendered warning with the
collector's inventory. Revert the annotation and query E together if needed.
The alert condition, labels, receiver and collector are unchanged.
