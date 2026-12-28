Feature: Cognee runtime setup is independent of registry rotation
  Scenario: Bootstrap preserves registry identities
    Given a provisioned Cognee pull configuration
    When the operator fills missing application settings twice
    Then existing values survive and only the first invocation writes lab/cognee
    And neither Harbor nor the shared mirror configuration changes

  Scenario: Missing input or concurrent changes stop provisioning
    Given missing pull credentials, a denied read or a competing writer
    When the operator runs the bootstrap
    Then it stops without replacing credentials or retrying a conflict
