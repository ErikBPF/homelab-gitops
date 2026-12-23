Feature: Retire four Kepler applications without deleting stored data
  Scenario: Root reconciliation leaves recovery namespaces
    When the Kepler root is rendered
    Then Immich, Karakeep, MCP Echo and OpenWebUI have no Application
    And their namespaces remain declared
    And LiteLLM and Changedetection remain registered

  Scenario: Retained state survives shutdown
    Given the retiring Applications have no deletion finalizers
    When their controllers and routes are retired
    Then the seven existing claims keep their identities and volume bindings
    And recovery secrets keep their identities and data
