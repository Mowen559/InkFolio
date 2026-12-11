# Proposal

## Why

落地主仓已确认的遥控器焦点优化提案，修复方向边界跳转、负一屏焦点穿透及播放器设置不可达；主仓变更为本次整体设计来源。

## What Changes

- 浏览域采用无首尾循环的方向导航与最小局部滚动。
- 负一屏模态隔离和原位恢复；规则/页面记忆隔离；大海报真实动作和平级缩略图。
- TV 播放器双列设置、步进调节和覆盖层独占输入。

## Capabilities

### New Capabilities

无。

### Modified Capabilities

- client/adaptive-runtime：用边界停留、最小滚动和上下文恢复替代强制居中。
- media/player-core：设置遥控可达、步进调节和覆盖层输入隔离。

## Impact

范围限本客户端；无新依赖、后端接口和规则预装。主仓提案路径：../openspec/changes/optimize-tv-remote-focus-navigation/。
