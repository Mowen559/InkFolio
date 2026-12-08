# Proposal

## Why

现有 44 个声明组件、9 类积木、6 套样式配方及双端图标已经分布在 DSL、Studio 与 Flutter 中，但参数、图标别名和平台/遥控器支持信息不统一，MCP 仍容易凭名称猜写。需要把现有资产整理为可检索、可预览、可校验的目录，让作者先选择有依据的组件，再组合和验证规则。

## What Changes

- 建立版本化 UI 资产目录，首批覆盖已声明组件、9 类场景积木、6 套配方和现有公共图标映射；区分 DSL 节点、海阔图片图标 URI 与宿主基础库，不能将 React/Flutter 私有组件直接当作规则节点。
- 资产提供稳定 ID、中文名称/别名、用途、参数 schema、变体、数据槽、版本化最小示例、来源和依赖；不适用或尚无依据的字段显式标记。
- 分开记录平台实现、降级、键盘/遥控器交互与测试证据；未实测保留 unverified，不能由桌面预览推导 Android TV 通过。
- 扩展既有 list_host_capabilities 为资产列表/详情查询，支持类型、关键词、DSL 版本、平台和输入方式过滤；保留原 uiBlocks 返回。增加对应指南与 Resource，不新增一套 MCP 服务。
- Studio 增加组件资产浏览器：分类检索、真实宿主预览、参数与支持状态、复制示例/显式插入。复用现有画布与私有组件库，不自动写库或替换整份规则。
- 支持已安装提供方显式导出的声明式组合资产动态加入目录；提供方版本、依赖和安装/卸载刷新可追溯。新增原生渲染控件仍需宿主支持，不执行外部 React/Dart 代码。
- 按引用目录→获取精确详情→组合草稿→静态校验→实际试跑/预览的流程更新 MCP 指南；未知资产明确失败，不借用旧接口的默认海报模板冒充命中。

## Capabilities

### New Capabilities

- `rules/ui-asset-catalog`：规则作者可发现、理解并复用 UI 资产的统一身份、参数、兼容性证据与 MCP 查询契约。

### Modified Capabilities

无。core/theme-skin 的正交主题及首帧契约保持不变。已实施但未归档的 dsl-block-ref-and-ui-kit、p1-dsl-catalog-codegen-and-studio-mcp、improve-mcp-rule-authoring-workflow 继续拥有运行时引用、基础同步和作者验证流程，本次补充资产发现与选择。

## Impact

- 共享包：packages/deep-page-dsl 的 schema/积木/配方导出、资产清单与查询，scripts/sync-dsl-catalog.js 生成跨端元数据；不手改生成文件。
- Flutter：能力查询 schema/处理器、指南/Resources、生成目录、公共图标映射与相关测试。客户端 delta 在实施前同步。
- Studio：组件面板、目录浏览器、预览与参数面板、MCP 读取适配。沿用现有 shadcn/Base UI、Lucide 与主题。
- 无新增运行时框架或付费服务；不接入外部图片市场、不自动下载图标/字体、不全量导入第三方组件，不重写渲染器、生成器或遥控器策略。
- 本轮为规划交付，不修改业务代码；实现任务和验收矩阵见 design.md/tasks.md，界面方案见 ui-design.md。
