Feature: Orion SSH login alerts
  Scenario: Match complete login identities
    Given an Orion backup, builder or operator login
    When its source, account, method and key match the approved identity
    Then the login is quiet
    But a different source, account, method or key produces an alert

  Scenario: Prioritize unexpected access
    Given a successful Orion login
    Then root, password and external source logins are critical
    And unexpected accounts or keys are high severity
    And a known identity from another internal address is a warning
