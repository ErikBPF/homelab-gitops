Feature: Private Android push distributor
  Scenario: Permit only the HTTPS ingress controller to reach ntfy
    When Argo CD renders the home-services applications
    Then ntfy has one replica and a ClusterIP behind its named TLS route
    And only Traefik pods can reach the HTTP port and pod egress is denied

  Scenario: Keep anonymous publishers and subscribers out
    When ntfy loads its configuration
    Then the home-services store supplies only the subscriber and publisher password hashes
    And conduit can only read up-prefixed topics and publisher can only write them
    And all other access is denied by default

  Scenario: Authenticate the upstream without broadening other projects
    When Traefik terminates TLS for the ntfy hostname
    Then its certificate is issued by a dedicated namespaced CA
    And Argo permissions are limited to the exact destination and workload kinds

  Scenario: Stage Argus incident links without changing the auto-synced app
    Given the current application grants only UnifiedPush access
    When the isolated preview adds the Argus ExternalSecret and access patch
    Then the phone can read argus-incidents and the dedicated Argus publisher can only write it
    And the UnifiedPush publisher cannot write incident links
    And the image, network policy and TLS settings remain unchanged
