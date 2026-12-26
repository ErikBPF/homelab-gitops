Feature: UniFi ingestion receipts
  Scenario: Observe the relay without archiving its data
    When Kepler sends UniFi CEF to the Wazuh worker
    Then a rate-limited receipt omits the original log
    And unrelated sources or products do not qualify
