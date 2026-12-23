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

  Scenario: Retire Langfuse without touching the LiteLLM corpus
    Given the Discovery PostgreSQL backup contains the LiteLLM spend log
    And the Langfuse callback and public route are disabled
    When the Kepler root is rendered
    Then the Langfuse namespace remains without a Langfuse Application
    And LiteLLM remains registered
    And retirement must preserve all five Langfuse claims and recovery secrets
