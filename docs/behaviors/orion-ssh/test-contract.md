# Orion SSH review

[Request](behavior.md) at 3605456. The deployed query excluded a source or a key independently. A 24-hour Loki replay matched 30 Discovery backup logins. The source alone cannot establish identity.

The monitoring owner maintains orion-ssh.feature beside rules.yaml and orion-discord.feature beside templates.yaml in platform/monitoring/files/alerting. These are draft examples. Run go test tests/grafana-alert-template_test.go for the identity, severity and message templates. Run just test for rendered monitoring contracts. Replay the candidate on read-only Loki data, including changed fields. The external sender and actual Discord delivery require separate live verification.

## Review and evidence

The baseline failed the Orion split, missing rule and notification tests. The candidate excludes Orion from the fleet rule and checks the entire identity for the backup receiver, both builders and observed operator paths. It treats a known account and key arriving from another internal address as a warning. External, root and password logins take precedence. The fleet rule remains unchanged elsewhere.

The 24-hour candidate replay returned no unexpected matches. Changing the expected backup account brought all 30 matches back. Read-only Loki line formatting also exercised root access, a moved identity, a new key, a missing fingerprint and the expected backup identity. These queries produced no new stored logs or notifications.

Independent review found a provisioning risk in the severity label. A regression check failed before switching to the template data field that avoids environment substitution. The Go test now exercises the provisioned event class, summary, severity and Discord format. Helm rendered the Orion rule successfully. See the [response guide](../../alerting.md#orion-ssh).

SSH-1 in the orion-ssh-alerts checkout at 3605456 concerns the proposed Discord exception. The existing policy keeps identifiers in Grafana. No exception was approved. No live rollout or Discord delivery was tested. For rollback restore the fleet selector and retire the dedicated UID through Grafana deleteRules in the same revision.
