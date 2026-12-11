# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: Modular Engine Architecture and Facade Integrity
The Hiker JavaScript Sandbox MUST be structured using a decoupled modular architecture where crypto, DOM parsing, storage bridge, and DSL builders are encapsulated into dedicated, high-cohesion sub-modules behind a unified, lightweight `HikerJsEngine` facade.

#### Scenario: Facade Orchestration and Sub-module Delegation
- **WHEN** upper-layer pages (`HomePage`, `DetailPage`, `SubpagePage`) interact with `HikerJsEngine`
- **THEN** all existing public method signatures (`initSandbox`, `executeHome`, `executeCode`, `getSubPage`, `updateVarMemoryCache`) MUST remain 100% backward-compatible and delegate execution to the specialized bridges without breaking any existing contracts.
- **AND** individual sub-module files MUST strictly adhere to the project limit of under 300 lines of code.

### Requirement: High-Performance Memory-First Variable Cache
The sandbox MUST maintain a dual-channel memory-first variable cache (`_globalVarCache`) synchronized across engine instances with zero disk I/O latency for interactive form inputs and lazy evaluation rules.

#### Scenario: Real-time Variable Propagation
- **WHEN** user input or script execution invokes `putMyVar` / `setGlobalVar`
- **THEN** the value is immediately updated in the memory single-instance cache and asynchronously written to persistent storage without blocking the JavaScript thread.
