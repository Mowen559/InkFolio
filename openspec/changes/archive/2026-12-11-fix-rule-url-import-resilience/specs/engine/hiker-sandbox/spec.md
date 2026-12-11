# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: Resilient Rule URL Import and Diagnostic Propagation
The rule import text resolver and `AppHttpClient` MUST support resilient retrieval for `rule://` Base64 payloads, `￥home_rule_url￥` links, and remote HTTP(S) rule URLs by continuing fallback across client tracks on empty responses, falling back to `ResilientHttpConnector` (DoH IPv4 resolution with TLS SNI racing) when primary `Dio` clients fail or return empty payloads, and propagating actionable failure diagnostics (HTTP status code or classified network error) when all retrieval tracks fail.

#### Scenario: Empty Response on Primary Direct Client Falls Back to Proxy and Resilient Connector
- **WHEN** `AppHttpClient.fetchTextDetailed` queries a remote rule URL and the primary direct `Dio` client fails or returns an empty response body
- **THEN** the client continues to the secondary `Dio` client and, if still empty or failed, falls back to `ResilientHttpConnector.send` with DoH IPv4 SNI racing
- **AND** returns the decoded rule payload once any track succeeds.

#### Scenario: Track 1 Failure on IPv6 or Proxy Does Not Preemptively Blacklist Valid DoH IPv4 Candidates
- **WHEN** `ResilientHttpConnector.send` fails on Track 1 (default system network) and DoH returns the same public IPv4 addresses that were not yet individually tested
- **THEN** Track 3 still races those non-dead DoH IPv4 addresses via TLS SNI instead of discarding all candidates.

#### Scenario: Unreachable Rule URL Surfaces Actionable Failure Reason
- **WHEN** `RuleTextResolver` resolves a `￥home_rule_url￥` or `rule://<Base64>` link whose remote endpoint fails on all transport tracks
- **THEN** the thrown exception includes the diagnostic error summary or HTTP status code alongside the target URL.
