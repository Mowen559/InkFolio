# Hiker Sandbox Capability

## MODIFIED Requirements

### Requirement: Android Native Network Bridge
The rule sandbox MUST support synchronous `fetch()` and `request()` operations by bridging execution through pure Dart HTTP clients first, supporting full metadata envelopes (`withStatusCode`, `withHeaders`, `onlyHeaders`), and only falling back to native curl when pure Dart transport is unavailable. Timeouts MUST respect caller-provided thresholds without forced minimum inflation. All transport layers MUST enforce unified host-level circuit breaking to immediately short-circuit repeated requests to timed-out endpoints.

#### Scenario: Synchronous Rule Evaluation on Android
- **WHEN** an imported rule calls synchronous network retrieval methods in its evaluation script on an Android device
- **THEN** the system executes the query via native process execution and returns the decoded payload string to the JavaScript context without returning empty strings.

#### Scenario: Synchronous Rule Evaluation with Status Code
- **WHEN** an imported rule calls `fetch(url, { withStatusCode: true, timeout: 3000 })`
- **THEN** the bridge executes through `HikerHttpExecutor` with exact timeout limits
- **AND** returns a valid JSON envelope containing `statusCode`, `headers`, and `body` without crashing JSON.parse.

#### Scenario: Host Circuit Breaker Fast Rejection
- **WHEN** a candidate host encounters a connection timeout or network failure
- **THEN** subsequent requests to the same host within the cooldown window return immediately in 0ms without performing network I/O.

## ADDED Requirements

### Requirement: Batch Execute Progress Guard
The sandbox's `batchExecute` and `be` APIs MUST safely execute task queues, auto-advancing progress count only when the user-supplied listener callback does not increment `param.i` internally, enforcing strict maximum time budget caps on nested probe batches, and maintaining uninterrupted iteration across tasks.

#### Scenario: Rule Manages Own Progress Count
- **WHEN** a task listener executes `param.i += 1` inside its callback
- **THEN** `batchExecute` does not perform redundant secondary incrementation and accurately preserves progress state.

#### Scenario: Nested Batch Execution Time Budget Cap
- **WHEN** a nested `batchExecute` batch is executed for probe discovery across unreachable domains
- **THEN** execution terminates automatically once total batch runtime exceeds the 3500ms safety budget cap.
