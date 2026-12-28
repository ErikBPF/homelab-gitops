Feature: Discord receives credential review warnings
  Scenario: Expired or missing reader fires
    Given six required readers including Challenger and optional inventory
    When one required deadline is missing, unknown or within fourteen days
    Then review is required even with healthy neighbours
    And shorter windows escalate at ten, seven and three days
    And the stage label retains the value template after file provisioning

  Scenario: Independent collector failure fires
    Given the observer stops publishing
    When the timestamp disappears, is in the future or exceeds one day
    Then Discord receives a collector failure

  Scenario: Distinguish overlapping IDs from installed expiry
    Given several IDs for one required reader
    When its earliest listed deadline enters the review window
    Then the alert identifies multiple IDs without assuming which is installed
    And missing count evidence cannot silence the deadline
