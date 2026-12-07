# Hiker Sandbox Capability

## Purpose
This capability defines the client-side JavaScript execution environment, QuickJS micro-kernel lifecycle, cross-platform synchronous network bridges, and safe template variable injection.

## Requirements

### Requirement: Platform-Truthful Java and Android Host Bridge
The runtime SHALL share Java capability resolution with Electron and report native Java/DEX readiness only after a connected host handshake. Android Workers SHALL access bounded public reflection and app-private, read-only DEX loading through root-isolate RPC. Native references MUST be released on Worker termination and recycling; Apple/PC and direct engines without a handler MUST report the native capability unavailable.

#### Scenario: Unknown Android class on a platform without the host
- **WHEN** a rule requests an unmapped class without a working native Java handler
- **THEN** the runtime rejects with HIKER_CAPABILITY_UNAVAILABLE and keeps supported portable Java mappings operational

#### Scenario: Apple engine coverage is distinguished from Android
- **WHEN** Java compatibility tests execute on macOS or iOS
- **THEN** runtime metadata identifies JavaScriptCore and platform capabilities do not assert a JVM, ART or DEX backend

### Requirement: Verified Shared Java I/O Assets
The client SHALL consume the verified shared shim bundle and manifest. Real QuickJS tests MUST validate IntBuffer, SequenceInputStream, binary random files and overlapping Cipher output using the same behavior fixture as Electron. Random files SHALL be sandbox-confined, limited to 32 handles per engine and 64 MiB per file with 64 KiB transfers, and closed on engine disposal.

#### Scenario: Shared Java file operations execute through the native host
- **WHEN** a rule opens a sandbox RandomAccessFile and performs offset writes, reads and truncation
- **THEN** exact binary bytes and Java cursor/EOF semantics are preserved, invalid paths and bounds fail explicitly, and engine closure releases all file handles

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

### Requirement: Hiker DOM Selector Compatibility

Compound page rules and the sandbox's `pdfh`, `pdfa` and `pd` APIs MUST support Hiker selector chains, fallback selectors and attributes, signed element indexes, list ranges, and descendant exclusions. `parseDom` MUST pass its optional base URL to `pd`.

#### Scenario: Extract rows and fields from one HTML document

- **WHEN** an imported rule selects rows from HTML and then extracts several fields from each row
- **THEN** compound page rules reuse the selected DOM nodes, and repeated sandbox calls can reuse a bounded per-engine cache of parsed HTML.
- **AND** descendant exclusions do not change the cached document for later calls.

### Requirement: Native and Desktop Rule Packages

Flutter MUST resolve native and Electron field aliases for rule entry points and embedded pages from rule columns and the original `source_json` package. The sandbox exposes the corresponding search, detail and pre-rule names on `MY_RULE`. `batchFetch` and `bf` accept native request descriptors and desktop URL lists, preserving input order and per-request options.

#### Scenario: Load a rule exported from Electron SQLite

- **WHEN** an installed rule has its native `searchfind` or `detail_find` field in the original package
- **THEN** Flutter retains those scripts and runs them through the normal search and detail entry points.

### Requirement: Page Rule Execution Isolate

Home, search, detail, and their child page and action scripts MUST execute in an Isolate. The root Isolate receives page events, owns persistent rule variables and resolves installed-rule lookups. Page cancellation and timeouts close the worker session.

#### Scenario: Update page items during an action

- **WHEN** a click script emits an incremental UI action and returns no navigation target
- **THEN** the host applies the update in the current page and the new items wait for user input.
- **AND** the page keeps its current parameters for subsequent clicks.

### Requirement: Native Crypto Module

The sandbox MUST expose the Android-compatible CryptoUtil module at `hiker://assets/crypto-java.js`.

#### Scenario: Load the native crypto helper

- **WHEN** a rule requires `hiker://assets/crypto-java.js`
- **THEN** the sandbox returns the bundled CryptoUtil module with the Android-compatible DES and data conversion APIs.

### Requirement: WebView Rule Fetch

`fetchCodeByWebView` and `fcbw` MUST synchronously return the rendered HTML or the result of `checkJs` to the rule. The root Isolate performs WebView operations using the target URL, headers, user agent, injected JavaScript, resource filters and a bounded timeout. Cancellation disposes the headless view.

#### Scenario: Resolve a protected episode through WebView

- **WHEN** the rule calls the WebView fetch with headers and checks a dynamically rendered element
- **THEN** the root Isolate uses the requested headers and returns the completed result to the rule.

### Requirement: 阅读器首次章节加载

小说和漫画阅读器 MUST 在首次打开时解析选中的章节或话数。小说阅读入口 MUST 识别 `#readTheme#` 和 `#autoReader#`。包含页内规则或脚本的章节使用该章节的 URL、规则和参数。章节切换时只有当前请求可以更新阅读内容。

#### Scenario: 从目录打开非首章

- **WHEN** 用户从目录选中某一章小说或某一话漫画
- **THEN** 阅读器立即加载选中条目的正文或图片，显示其标题并记录对应章节。
