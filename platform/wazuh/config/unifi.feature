Feature: UniFi ingestion receipts
  Scenario: Observe the relay without archiving its data
    When Kepler sends UniFi CEF to the Wazuh worker
    Then a rate-limited receipt omits the original log
    And unrelated sources or products do not qualify

  Scenario: Count routine UniFi syslog separately
    When the Kepler relay forwards a repeated-hostname ubios-udapi-server message
    Then a separate rate-limited receipt omits the original log
    And that receipt cannot count as CEF
