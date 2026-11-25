# 技术设计: 动作路由脚本边界收紧、解析器收敛与诊断增强

## 1. `isDirectInputJsUrl` 边界收紧

将 `ActionPipelineSplitter.isDirectInputJsUrl` 调整为：
1. 排除所有标准协议头 `RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.-]*://|magnet:\?)', caseSensitive: false)`，不再依赖容易漏项的协议枚举；
2. 使用标识符边界正则 `RegExp(r'(?:^|[^A-Za-z0-9_$])input(?:$|[^A-Za-z0-9_$])')` 匹配独立 `input` 变量，避免 `my_input_url` 等误伤。

## 2. `ArticleColType.input` 协议跳转保护

在 `HikerActionDispatcher._dispatchSingleAction` 中，当 `scriptAction == null && reader == null` 时：
- `HikerActionParser.isDirectInputJsUrl(rawUrl)` 已按上述规则保证不会匹配标准协议；
- `item.colType == ArticleColType.input` 仅当 `rawUrl` **不是**标准 URI Scheme（且非纯空白）时才兜底为 `eval`，从而保留 `'toast://' + input`、`var x = ...` 等内联表达式能力的同时，让 `hiker://search?...`、`https://...` 等静态 URI 走正常导航。

## 3. `PlaybackPayloadParser` 与 `ActionMediaParser` 单一事实源

为 `PlaybackPayloadParser.parseMediaNavigation`、`parsePlaybackPayload`、`extractUrlAndHeaders` 增加可选参数 `{HikerScriptAction? Function(String)? scriptActionParser}`（缺省回退 `ScriptActionParser.parseScriptAction`），随后将 `ActionMediaParser` 收敛为直接委托 `PlaybackPayloadParser` 与 `ScriptActionParser` 的轻量门面。

## 4. `JsEngineCodeExecutor` 异常摘要日志

当 QuickJS `evalRet.isError` 或捕获 `⚠️ 规则执行异常` 条目时，截取 `rawCode.trim()` 单行化后的前 100 字符（经 `HikerErrorSanitizer` 脱敏后再裁剪）通过 `debugPrint` 打印，确保不影响正常规则与密钥安全的前提下显著提升排障效率。
