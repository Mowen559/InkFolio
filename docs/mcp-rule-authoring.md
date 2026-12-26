# MCP 规则作者功能

客户端已接入 rule-authoring-v1：能力画像、静态诊断、无状态局部补丁、多例断言、runId 日志、预览 ACK 与安全保存。

- 使用方法、预算及旧客户端迁移：[主仓接口说明](../../docs/development/mcp-rule-authoring.md)。
- 更新已有规则必须保留 get_rule 返回的 targetRuleId/contentHash；冲突保留草稿后合并。
- 保存使用 idempotencyKey；响应丢失先 receiptOnly 查询，不盲目重建。
- DeepApp 宿主源码与包变量同事务提交；保存回执分别表达提交、回读和刷新。
- Windows 已验证 Hiker / DSL v1/v2/v3 真实执行与预览；Android、第三方站点和原生媒体解码需单独验收。
- MCP 协议兼容：无 `id` JSON-RPC 通知（如 `notifications/initialized`、`notifications/cancelled`）返回 HTTP `202 Accepted` 空体；`ping` 返回 `{}`。
- 海阔规则动态工具：`DslHikerProviderInvoker.syncHikerRules` 已接线 `mcpExecutor`（支持 `find`/`home`/`search`/`detail`/`page` 路由至 `HikerRuleDraftRunner.runDraft`，`sniff` 提示改用 `inspect_target_page(mode="webview")`）。
- 预览 ACK 轮询：`preview_rule_draft` / `preview_deep_app` 响应内附带 `ackPoll: { tool: "get_rule_debug_logs", args: { runId } }`，便于确认真实首帧渲染结果。
- 跨规则小组件发现：`list_host_capabilities(category="external_ui_blocks")` 动态返回客户端已安装启用的 `provider:<appId>:<block|component>:<localId>` 小组件清单与可复制 `BlockRef` 片段；`ui_assets` 已过滤空导出规则消除噪音诊断。
- 工具 Schema：`save_rule.ops`、`patch_rule_draft.ops`、`test_rule_draft.cases` 与 `assertions` 已按 `RuleAssertions` 与 JSON Patch 真实契约补全子字段描述。
- 协议级引导与 Prompts：`initialize` 已返回 `instructions`（含三轨 UI 选型与 5 步闭环）并声明 `capabilities.prompts`；支持 `prompts/list` 与 `prompts/get`（`create_deep_app_v3` / `compose_cross_app_blocks` / `debug_hiker_rule` / `diagnose_client_errors`），客户端「AI 与 MCP 接入」页同步内置一键复制指令卡。
- 三轨 UI 选型与代理冻结：[三轨 UI 选型指南](../../docs/development/three-track-ui-guide.md)（轨道 A `BlockRef` / 轨道 B `oss:<lib>:<Widget>` 构建期直通 `list_host_capabilities(category="oss_widgets")` / 轨道 C `WebBundle` + `packages/mohai-web-bridge/`）；`DeepPageRenderer` 已冻结新增手写重型第三方 UI 代理。
- 播放器扩展原语：`WebBundle` 薄桥已支持受控 `player.captureFrame`（需 `player.capture`，1MB 上限，脱敏 Base64）、`player.getCapabilities`（需 `player.read`）与白名单 `player.configure`（需 `player.configure`，含 `hwdec`/`audioDelayMs`/`subtitleDelayMs`/`volume`/`muted`/`playbackRate`/`audioTrack`/`subtitleTrack`，拒绝高危 `mpv` 键）。

实施证据：[OpenSpec 实施报告](../../openspec/changes/improve-mcp-rule-authoring-workflow/implementation-report.md)。
