# 提案: 收紧路由 JS 兜底判定、合并重复媒体解析器并增强 QuickJS 报错摘要 (harden-action-routing-and-diagnostics)

## 1. 为什么提出此变更 (Why)

排查并修复带修饰符 JSON 播放载荷误入 QuickJS `eval` 后，端侧动作路由与沙箱诊断仍存在几项可引发同类误判或增大排障难度的隐患：
1. **`ActionPipelineSplitter.isDirectInputJsUrl` 启发式过宽**：仅列举排除 9 种协议头后直接检查 `trimmed.contains('input')`，既可能放过 `magnet:`、`ftp://`、`video://`、`music://`、`fileSelect://` 等未列入列表的标准协议，也会把含 `input` 子串的普通标识符/文件名误判为 JS 表达式。
2. **`colType == ArticleColType.input` 强行兜底覆盖合法 URI**：在 `HikerActionDispatcher` 中，只要 `item.colType == ArticleColType.input`，即便 `url` 是不带脚本前缀的普通 `hiker://` / `http(s)://` 地址，也会被强行包装为 `marker: 'eval'` 送入 QuickJS，导致静态跳转静默返回 `undefined`。
3. **媒体解析器重复实现导致修复漂移风险**：`lib/core/router/action_media_parser.dart` 与 `lib/core/router/parser/playback_payload_parser.dart` 长期维护两套高度重复的实现，容易修一漏二。
4. **QuickJS 异常缺少源码预览**：`JsEngineCodeExecutor.executeCode` 捕获 `expecting ';'` 等语法错误时仅打印错误行号和栈，缺少被求值脚本文本的脱敏首段预览，定位误路由来源成本高。

## 2. 变更内容 (What Changes)

1. 收紧 `ActionPipelineSplitter.isDirectInputJsUrl`：排除通用 URI Scheme（`^[a-zA-Z][a-zA-Z0-9+.-]*://` 与 `^magnet:\?`），并要求 `input` 作为独立标识符边界出现（`\binput\b`）。
2. 在 `HikerActionDispatcher` 中保护 `colType == ArticleColType.input` 上的标准协议 URL，不将非脚本 `http(s)://` / `hiker://` 等 URI 误送 QuickJS `eval`。
3. 将 `ActionMediaParser` 收敛为轻量门面，统一委托 `PlaybackPayloadParser` 与 `ScriptActionParser` 执行解析，彻底消除重复实现。
4. 在 `JsEngineCodeExecutor.executeCode` 返回 `⚠️ 规则执行异常` 时额外输出脱敏的单行前 100 字符脚本摘要日志，方便秒级定位误判或语法问题。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate` 校验通过；
2. 现有输入提交、多线路载荷与动作路由测试全量通过，并新增针对 `isDirectInputJsUrl` 边界、URI Scheme 防误判与 `ActionMediaParser` 委托一致性的单元测试；
3. 所有修改文件严格满足 ≤ 500 行门禁（`ActionMediaParser` 行数大幅缩减），`flutter analyze` 无新增问题。
