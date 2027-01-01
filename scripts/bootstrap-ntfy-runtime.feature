Feature: Provision ntfy password hashes once
  Scenario: A dedicated, owner-only handoff matches the two mobile roles
    Given distinct subscriber and publisher passwords in a mode 0600 handoff
    When the operator supplies an OpenBao token on stdin
    Then only bcrypt records are written with create-only compare-and-set
    And verification accepts matching records without another write
    And keep the handoff until the separate sender and phone transfers are verified

  Scenario: An unsafe handoff or a conflicting record fails closed
    When the handoff permissions, passwords or stored hashes do not match
    Then keep the handoff and do not overwrite OpenBao

  Scenario: Stage the Argus publisher without rotating mobile users
    Given a separate mode 0600 handoff with only ARGUS_NTFY_PASSWORD
    When the operator selects the Argus recipe
    Then it creates only the publisher bcrypt record at home-services/argus-ntfy
    And read-back accepts exactly that role, password and non-admin access
    And conflicting records and unsafe handoffs fail without touching the mobile path
