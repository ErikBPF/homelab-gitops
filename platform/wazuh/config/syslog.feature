Feature: Syslog sender validation
  Scenario: Trust only the Kepler proxy
    Given an appliance sends syslog via Kepler
    When the worker validates the UDP source
    Then only 10.250.0.1 is allowed
