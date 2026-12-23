Feature: Wazuh syslog ingress
  Scenario: Isolate local syslog routing from fleet agents
    Given a Wazuh worker is ready on one node
    When Kepler connects to the syslog service
    Then its UDP and readiness ports select only local workers
    And the agent and registration services retain cluster routing
