# Proposal

## Why

用户已确认实施 MCP 规则作者闭环。客户端与主仓同步同名规则契约，以真实执行证据、局部修订和安全保存替代不确定的完成判定。

## What Changes

- 同步主仓 rules/mcp-rule-authoring-workflow 契约。
- 实施能力协商、哈希补丁、运行隔离、验证、预览回执与原子保存。
- MCP 更新必须提供稳定 ID 和基线哈希；传统 HTTP 兼容契约保留。

## Capabilities

### New Capabilities

- `rules/mcp-rule-authoring-workflow`：规则开发与证据闭环。

### Modified Capabilities

无。

## Impact

主仓 [完整提案](../../../../openspec/changes/improve-mcp-rule-authoring-workflow/proposal.md) 为跨端范围依据；本仓负责 Flutter 客户端与内置 Web IDE 的实现及回归。
