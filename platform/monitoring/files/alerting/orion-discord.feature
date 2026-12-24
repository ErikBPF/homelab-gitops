Feature: Orion SSH incident notifications
  Scenario: Report a login group
    When an Orion SSH alert fires
    Then Discord shows the host, severity, reason, authentication method and five-minute count
    And the rule link leads to the individual login details
