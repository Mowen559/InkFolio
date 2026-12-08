# MCP 规则作者功能

客户端已接入 rule-authoring-v1：能力画像、静态诊断、无状态局部补丁、多例断言、runId 日志、预览 ACK 与安全保存。

- 使用方法、预算及旧客户端迁移：[主仓接口说明](../../docs/development/mcp-rule-authoring.md)。
- 更新已有规则必须保留 get_rule 返回的 targetRuleId/contentHash；冲突保留草稿后合并。
- 保存使用 idempotencyKey；响应丢失先 receiptOnly 查询，不盲目重建。
- DeepApp 宿主源码与包变量同事务提交；保存回执分别表达提交、回读和刷新。
- Windows 已验证 Hiker / DSL v1/v2 真实执行与预览；Android、第三方站点和原生媒体解码需单独验收。

实施证据：[OpenSpec 实施报告](../../openspec/changes/improve-mcp-rule-authoring-workflow/implementation-report.md)。
