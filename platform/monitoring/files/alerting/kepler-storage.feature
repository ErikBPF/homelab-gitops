Feature: Kepler storage alerts
  Scenario: Detect a lost or misdirected recovery snapshot
    Given cp-1 is the sole expected control plane
    When one snapshot is older than 15 hours, missing or on the wrong filesystem
    Then Grafana reports a recovery fault
    And a frozen collector cannot keep the check green

  Scenario: Detect sustained etcd latency and repeated elections
    Given the cp-1 etcd target
    When WAL p99 exceeds 10 ms or backend p99 exceeds 25 ms for ten minutes
    Then Grafana warns on the affected member
    And at least two leader changes within fifteen minutes trigger a cluster warning
