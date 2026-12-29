Feature: Observe the single Kepler etcd server
  # Regression coverage in tests/monitoring-promql.py. No Gherkin runner.
  Scenario: Observe the single Kepler etcd server
    Given only homelab cp-1 is expected
    When the etcd scrape is evaluated
    Then only an up cp-1 clears the condition and missing data fires after five minutes
