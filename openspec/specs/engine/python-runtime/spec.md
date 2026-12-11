# engine/python-runtime Specification

## Purpose
This capability defines the cross-platform embedded Python engine runtime, dual-source asset resolution (bundled and on-demand cache), and the TVBox Spider lifecycle execution specification for mobile and desktop platforms.

## Requirements

### Requirement: Embedded Python Engine Lifecycle
The client MUST initialize and maintain an embedded CPython runtime environment within a background Dart Isolate, providing isolated memory space and preventing execution from blocking the UI thread.

#### Scenario: Initialize Python Engine on Startup or Rule Evaluation
- **WHEN** an imported rule calls `initChaquopy()` or `runPy()`
- **THEN** the system asynchronously initializes the embedded Python runtime without freezing the Flutter frame rate.
- **AND** sets an execution timeout threshold of 10 seconds per spider invocation.

### Requirement: Dual-Source Runtime Asset Resolution
The runtime loader MUST support resolving Python standard library and site-packages from local persistent application storage (`filesDir/python_runtime`) first, falling back to bundled application assets (`assets/python/app.zip`), with capability to receive on-demand remote CDN updates.

#### Scenario: Fallback to Bundled Assets
- **WHEN** no external runtime package is downloaded in local storage
- **THEN** the loader automatically extracts and mounts bundled assets from the app package.

#### Scenario: Prefer Local Dynamic Runtime Package
- **WHEN** an updated runtime package is present in persistent storage
- **THEN** the loader mounts the local persistent package instead of the bundled assets.

### Requirement: TVBox Spider Method Dispatch
The engine MUST conform to the standard TVBox `base.spider.Spider` protocol, supporting dynamic module loading and execution of `init`, `homeContent`, `categoryContent`, `detailContent`, `searchContent`, and `playerContent` methods.

#### Scenario: Execute TVBox Spider Home Content
- **WHEN** an imported Python spider rule invokes `homeContent(filter=True)`
- **THEN** the engine dispatches the call to the underlying Python instance and returns a normalized JSON payload containing categories and video items.
