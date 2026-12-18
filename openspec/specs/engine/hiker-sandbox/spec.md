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

### Requirement: Fault-Isolated and Chunked Rule Loading
`RuleDao.getAllRules` and `RuleDao.getRuleById` MUST isolate per-row deserialization or normalization failures so that one corrupted rule row NEVER hides existing healthy rules, and MUST recover rules exceeding Android SQLite `CursorWindow` size limits via metadata-first and `substr`-chunked column loading.

#### Scenario: One Corrupted Rule Row Does Not Blank Out Healthy Rules
- **WHEN** `hk_rules` contains one row whose `source_json` or field types fail parsing alongside valid rules
- **THEN** `RuleDao.getAllRules` MUST skip or isolate only the malformed row and still return all valid `HikerRule` records instead of rethrowing and emptying the UI list.

#### Scenario: Oversized Rule Row Exceeding CursorWindow Threshold Loads Intact
- **WHEN** reading `hk_rules` fails with any case-insensitive `CursorWindow`, `Cursor window allocation`, `SQLiteBlobTooBigException`, or `Row too big` error, including when a single rule row exceeds 2MB across `find_rule`, `pages`, and `source_json`
- **THEN** `RuleDao` MUST fall back to metadata-first plus `substr`-chunked large-column retrieval and reconstruct the full `HikerRule` so newly imported large rules remain visible on the Home, Sidebar, and Rules Manager pages.

### Requirement: Observable Rule Load Failure Feedback
`HomePage` and `RulesManagerPage` MUST NOT silently swallow `getAllRules` database read errors into an unannotated empty workspace when loading fails.

#### Scenario: Database Read Error Surfaces Diagnostic Hint Instead of Silent Empty Screen
- **WHEN** `AppDatabase.instance.getAllRules()` throws an unrecoverable exception during `_loadRulesAndInit` or `RulesManagerPage._loadRules`
- **THEN** the page surfaces a readable diagnostic error message instead of silently presenting a misleading empty-rule state.

### Requirement: Opt-In Featured Hero Card and Episode Hydration Gate in Search Results
The search presentation layer MUST promote the top search result to `SearchFeaturedHeroCard` and run async episode hydration only when both the rule and the top `RuleItem` satisfy opt-in media card eligibility, rendering all other search results natively via `ColTypeResolver.buildFlowTiles` from index `0`.

#### Scenario: Danmaku Box or Non-Cinema Rule Search Renders Natively Without Cinema Hero Card
- **WHEN** `SearchPage` displays search results from a danmaku/box applet (e.g., `dm盒子`), tool, netdisk, multi-source aggregator (`type == 'all'`), reading/comic/audio/music/live rule, or an item with a non-poster `col_type` (`text_*`, `icon_2..5`, `avatar`, `input`, `rich_text`, `long_text`, `flex_button`, `scroll_button`, `x5_webview_single`), missing poster cover, or UI prompt/command title
- **THEN** `SearchTopHitHydrator.tryBuildFeaturedDetail` returns `null` and `SearchTopHitHydrator.isEligibleForEpisodeHydration` returns `false`
- **AND** `SearchResultsBody` renders all returned items starting from index `0` via `ColTypeResolver.buildFlowTiles` without rendering `SearchFeaturedHeroCard` or the `"更多相关结果"` section header.

#### Scenario: Genuine Cinema Rule Search Result Retains Featured Hero and Hydration
- **WHEN** `SearchPage` displays search results from a cinema/video rule whose top result is a poster media card (`movie_*`, `pic_*`, or `card_pic_*`) with a valid cover image and actionable detail URL (or a structured media `DeepApp`)
- **THEN** `SearchTopHitHydrator.tryBuildFeaturedDetail` returns a non-null `SearchTopHitDetail` and triggers async episode hydration when applicable
- **AND** `SearchResultsBody` renders `SearchFeaturedHeroCard` for the top hit and renders remaining items under `"更多相关结果"`.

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

### Requirement: Android 通用音频权限与 MediaStore 沙箱桥接
Android 端 MUST 声明音频媒体读取权限并在首次查询本机媒体库时动态请求运行时授权；规则沙箱 MUST 提供通用的 `android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI`、`Packages.android`、`getContext()`/`context` 与 `ContentResolver.query(...)` Cursor 垫片，通过宿主 Isolate RPC 安全查询设备本地音频文件列表并返回标准列值（含 `_data`、`_size`、`_display_name` 等），且不得包含任何特定规则硬编码。

#### Scenario: 规则脚本通过 MediaStore Cursor 扫描 Android 本地音频
- **WHEN** 规则脚本在沙箱内调用 `getContext().getContentResolver().query(android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, ["_data", "_size"], null, null, null)`
- **THEN** 沙箱通过宿主原生通道确保权限并查询系统音频媒体库，返回支持 `moveToNext()`、`getString(index)`、`getLong(index)`、`getColumnIndex(name)` 与 `close()` 的 Cursor 对象；若用户拒绝权限或在非 Android 平台无数据源，安全返回空 Cursor 且不抛出未捕获异常。

### Requirement: 动作脚本边界判定与媒体解析收敛
`ActionPipelineSplitter.isDirectInputJsUrl` and `HikerActionDispatcher` MUST NOT classify arbitrary non-script URI schemes or non-word substrings containing `input` as QuickJS `eval` scripts. `ActionMediaParser` and `PlaybackPayloadParser` MUST share a single parsing implementation without divergence.

#### Scenario: 含 input 子串的 URI 协议或文件名不被误判为 JS
- **WHEN** URL 为 `magnet:?xt=urn:btih:abc&dn=input_track`、`video://cdn.example.com/input.mp4` 或 `fileSelect://picker`
- **THEN** `HikerActionParser.isDirectInputJsUrl` returns `false`
- **AND** `HikerActionParser.parseScriptAction` returns `null`.

#### Scenario: col_type == input 上的静态协议 URL 走正常导航
- **WHEN** an `ArticleColType.input` item has a static protocol `url` such as `hiker://page/search?kw=test` without inline JS
- **THEN** `HikerActionDispatcher` routes via `HikerActionParser.parseNavigation` rather than evaluating it inside QuickJS.

### Requirement: QuickJS 执行异常脚本摘要诊断
When `JsEngineCodeExecutor.executeCode` produces a script syntax/runtime error item, the host MUST emit a truncated single-line sanitized preview of the executed script in debug logs to aid root-cause diagnosis.

#### Scenario: 语法报错日志包含脱敏脚本预览
- **WHEN** `JsEngineCodeExecutor.executeCode` encounters an `EVAL ERROR` or `⚠️ 规则执行异常`
- **THEN** `debugPrint` logs a single-line sanitized preview (at most 100 characters) alongside the rule title.

### Requirement: Desktop Android Storage Path Mapping and File Stat Bridge
On desktop platforms, `EngineFileSystemBridge` and `HikerJavaChaquopyShim` MUST map Android storage prefixes (`/storage/emulated/0`, `/sdcard`, `/mnt/sdcard`) to the host user home directory across `exists()`, `isDirectory()`, `isFile()`, `length()`, and `listFiles()`, returning forward-slash paths and skipping symlink junctions.

#### Scenario: Scanning Music Directory on Windows via java.io.File
- **WHEN** a rule script executes `new java.io.File('/storage/emulated/0/Music')` and calls `exists()`, `isDirectory()`, and `listFiles()` on Windows
- **THEN** the bridge resolves the path to the user's `Music` directory, returns `true` for `exists()` and `isDirectory()`, and returns file entries with forward-slash normalized paths and accurate file sizes without failing on protected junction links.

#### Scenario: Fallback from Download and Localized Folder Names on Desktop
- **WHEN** a rule script accesses `/storage/emulated/0/Download` or `/storage/emulated/0/音乐` and the literal folder is absent while `Downloads` or `Music` exists in the user home directory
- **THEN** the bridge resolves the path to `Downloads` or `Music` consistently for both stat checks and directory listing.

### Requirement: Subpage Title Priority and Variable-Dirty Cache Invalidation
When navigating into a subpage or detail frame, `HomePage` and `ActionPageNavExecutor` MUST prefer `item.extra['pageTitle']` (and dynamic `pageTitle` updates on the frame) over `item.title`. When popping back to a parent frame or the root home frame after persistent rule variables (`setItem` / `putMyVar`) changed in child execution, the host MUST invalidate stale rule cache and silently refresh the visible parent frame.

#### Scenario: Subpage Header Prefers extra.pageTitle
- **WHEN** a user taps a home card titled `本地音乐 · 已入库 0 首` with `extra.pageTitle` set to `本地音乐`
- **THEN** the subpage header displays `本地音乐` rather than the stale home card title.

#### Scenario: Parent Frame Refreshes After Child Modifies Rule Variables
- **WHEN** a user runs local music scanning inside a subpage (updating `setItem` counts) and navigates back to the parent or home frame
- **THEN** the host detects the variable write revision change, clears the stale rule cache, and refreshes the parent frame silently.

### Requirement: 虚拟文件协议全链路对齐 (hiker://files, downloadFile, fileSelect://, editFile://@js=)
The client sandbox and action router MUST consistently resolve `hiker://files/` across JS file APIs and native file editor dialogs, provide a working `downloadFile` bridge rather than a no-op stub, and support `fileSelect://` and `editFile://<path>@js=<callback>` callbacks with `input` and `MY_PATH` injected.

#### Scenario: 解析 fileSelect:// 与 editFile://@js= 协议
- **WHEN** a rule item has `url` set to `fileSelect://js:var p=String(input||""); return "toast://"+p;` or `editFile://hiker://files/conf.json@js=log(input)`
- **THEN** `HikerActionParser.parseNavigation` classifies them as `HikerNavKind.fileSelect` and `HikerNavKind.editFile` respectively with `callbackJs` populated
- **AND** `HikerActionParser.parseScriptAction` does not misclassify them as inline `@lazyRule` eval blocks.

#### Scenario: downloadFile 未被空桩覆盖且路径解析一致
- **WHEN** the QuickJS sandbox initializes storage and UI action scripts
- **THEN** `global.downloadFile` invokes the native download bridge instead of returning an empty no-op string
- **AND** `HikerFileEditorDialog` resolves `hiker://files/` using `EngineFileSystemBridge` so edited files match `readFile` / `writeFile`.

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

### Requirement: Captcha and WAF Challenge Identification Guard
The system MUST accurately distinguish active interactive human verification challenges (such as Cloudflare Turnstile, 5-second challenge, and domestic slide captchas) from standard HTTP error pages (including 404 Not Found, 403 Forbidden without challenge widgets, and 502/521 gateway errors). Pure HTTP error pages MUST NEVER be flagged as captcha shields or trigger verification modal dialogues.

#### Scenario: 404 Error Page with CDN Footnote
- **WHEN** a network response returns a 404 Not Found page containing Cloudflare or Ray ID footnotes
- **THEN** `isCaptchaOrWafResponse` returns false and does not report captcha detection.

#### Scenario: 403 Forbidden Nginx Rejection
- **WHEN** a network response returns a plain 403 Forbidden page or redirect target without interactive verification challenge
- **THEN** `isCaptchaOrWafResponse` returns false and does not trigger captcha modal prompt.

#### Scenario: Active Interactive Challenge Recognition
- **WHEN** a network response contains active challenge tokens such as `cf-turnstile`, `challenge-platform`, or `请完成滑动验证`
- **THEN** `isCaptchaOrWafResponse` returns true and triggers captcha prompt.

### Requirement: Batch Execute Progress Guard
The sandbox's `batchExecute` and `be` APIs MUST safely execute task queues, auto-advancing progress count only when the user-supplied listener callback does not increment `param.i` internally, enforcing strict maximum time budget caps on nested probe batches, and maintaining uninterrupted iteration across tasks.

#### Scenario: Rule Manages Own Progress Count
- **WHEN** a task listener executes `param.i += 1` inside its callback
- **THEN** `batchExecute` does not perform redundant secondary incrementation and accurately preserves progress state.

#### Scenario: Nested Batch Execution Time Budget Cap
- **WHEN** a nested `batchExecute` batch is executed for probe discovery across unreachable domains
- **THEN** execution terminates automatically once total batch runtime exceeds the 3500ms safety budget cap.

### Requirement: 目录型文件实体存在性检测
文件系统桥接器的 `__native_fileExist` MUST 正确判定目录类型实体的存在性。

#### Scenario: 探测扩展目录
- **GIVEN** 小程序调用 `fileExist("hiker://files/data/chaquopy/arm64-v8a")` 探测依赖目录
- **WHEN** 该物理路径存在且为目录实体
- **THEN** 系统 MUST 返回 `true`，不得因为不是常规文件而返回 `false`。

### Requirement: PythonHiker QuickJS Shim Bridge
The sandbox MUST expose the `PythonHiker` global object adhering to the Chaquopy API contract (`initChaquopy`, `runPy`, `callFunc`, `toPyJson`, `callAttr`), transparently relaying Spider requests to the underlying Python runtime.

#### Scenario: Rule invokes Python Spider via PythonHiker
- **WHEN** an evaluation script calls `PythonHiker.runPy(pyUrl)` and `PythonHiker.callFunc(spider, "homeContent", true)`
- **THEN** the sandbox intercepts the invocation, formats an RPC payload, and delegates execution to the platform Python engine.
- **AND** returns normalized data back to the JavaScript evaluation scope.

### Requirement: 温热 Isolate 重置与基础设施求值返回值安全边界
沙箱在冷启动初始化、垫片/模块加载以及温热 Isolate 复用重置阶段执行的内部基础设施 JS 脚本，MUST 以安全原始值（`null` 或原始字符串/布尔值）作为脚本末尾求值结果，并在温热重置时先清理上一页残留全局键再重绑 Java 能力桥接，防止 QuickJS FFI 对复杂对象、代理对象或无原型对象执行隐式字符串转换而抛出 `JSValue cannot convert to string`。

#### Scenario: 上一页残留代理或无原型对象且启用 Java 兼容增强时复用温热 Isolate
- **WHEN** 规则启用 Java 兼容增强，上一页执行在 `globalThis` 上遗留了 `Proxy`、无原型对象（`Object.create(null)`）或自定义 `toString` 异常对象，随后下一页通过温热复用池接管同一 Isolate 执行温热重置与后续页面规则
- **THEN** 沙箱 MUST 先清除非基线全局属性再执行 Java 能力桥接重绑，且所有内部重置求值均返回安全原始值
- **AND** 下一页首进加载 MUST 正常完成，不得抛出 `Exception: JSValue cannot convert to string` 或触发重试兜底页面

#### Scenario: 冷启动初始化与垫片注入不返回复杂全局对象
- **WHEN** 沙箱在新建 Worker Isolate 中依次注入微内核、环境变量、通用垫片、模块加载器及核心绑定备份脚本
- **THEN** 各初始化求值脚本 MUST 以安全原始值（如 `null;`）结尾，避免 QuickJS 桥接层对 `globalThis`、`global.$` 或函数映射表调用 `jsToCString`
- **AND** 沙箱仍 MUST 保留全部既有全局绑定与 `preRule` / `executeCode` 行为契约
