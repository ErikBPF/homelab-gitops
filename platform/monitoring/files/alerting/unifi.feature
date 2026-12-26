Feature: Detect a silent UniFi feed
  Scenario: Other Wazuh activity cannot hide a missing feed
    Given no UniFi receipt in the last 15 minutes
    When the condition persists for five minutes
    Then the security alert is critical even if agents are active
