# Design

## Context

与主仓同名变更同步。完整设计、风险、回滚与验收矩阵见 [主仓设计](../../../../openspec/changes/improve-mcp-rule-authoring-workflow/design.md)。

## Decisions

复用现有 MCP、执行器与规则库；只增加无状态 patch_rule_draft。输入哈希与提交哈希分离，日志按运行隔离，DeepApp 两份持久态原子提交，提交后才刷新运行时。
