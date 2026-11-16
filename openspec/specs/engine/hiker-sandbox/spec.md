# Hiker Sandbox Capability

## Purpose
This capability defines the client-side JavaScript execution environment, QuickJS micro-kernel lifecycle, cross-platform synchronous network bridges, and safe template variable injection.

## Requirements

### Requirement: Android Native Network Bridge
The rule sandbox MUST support synchronous `fetch()` and `request()` operations on Android devices by bridging execution through `/system/bin/curl`.

#### Scenario: Synchronous Rule Evaluation on Android
- **WHEN** an imported rule calls synchronous network retrieval methods in its evaluation script on an Android device
- **THEN** the system executes the query via native process execution and returns the decoded payload string to the JavaScript context without returning empty strings.

### Requirement: Sandbox Scope Isolation and Escape Safety
Dynamic code evaluation MUST prohibit raw backslash line concatenations in template strings, strictly utilizing `String.fromCharCode(10)` and `JSON.stringify()` to prevent V8 and QuickJS parser syntax crashes.

#### Scenario: Multi-level Template String Evaluation
- **WHEN** dynamic rule code containing nested string quotes and newlines is evaluated
- **THEN** the sandbox sanitizer escapes payloads correctly, preventing unexpected token exceptions.
