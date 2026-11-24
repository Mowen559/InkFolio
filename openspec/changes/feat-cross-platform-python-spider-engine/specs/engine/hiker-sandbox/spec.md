# Hiker Sandbox Spec Delta

## ADDED Requirements

### Requirement: PythonHiker QuickJS Shim Bridge
The sandbox MUST expose the `PythonHiker` global object adhering to the Chaquopy API contract (`initChaquopy`, `runPy`, `callFunc`, `toPyJson`, `callAttr`), transparently relaying Spider requests to the underlying Python runtime.

#### Scenario: Rule invokes Python Spider via PythonHiker
- **WHEN** an evaluation script calls `PythonHiker.runPy(pyUrl)` and `PythonHiker.callFunc(spider, "homeContent", true)`
- **THEN** the sandbox intercepts the invocation, formats an RPC payload, and delegates execution to the platform Python engine.
- **AND** returns normalized data back to the JavaScript evaluation scope.
