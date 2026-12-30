Feature: Detect a silent UniFi feed
  Scenario: Other Wazuh activity cannot hide a missing feed
    Given no UniFi receipt in the last 15 minutes
    When the condition persists for five minutes
    Then the security alert is critical even if agents are active

  Scenario: Routine syslog cannot clear a missing CEF feed
    Given a routine UniFi receipt but no CEF receipts for 20 minutes
    Then the critical CEF alert reports that routine syslog reached Loki
    And missing routine evidence is distinguished from a positive receipt
