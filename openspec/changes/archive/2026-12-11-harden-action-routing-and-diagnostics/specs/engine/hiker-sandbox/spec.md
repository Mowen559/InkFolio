# Hiker Sandbox Capability

## ADDED Requirements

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
