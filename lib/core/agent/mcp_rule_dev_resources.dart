import '../logging/error_log_mcp_reader.dart';
import '../logging/error_log_service.dart';
import '../ui_assets/ui_asset_guide.dart';
import 'dart:convert';
import '../rules/deep_app_dev_examples.dart';
import '../rules/authoring/authoring_guide.dart';
import '../rules/deep_app_dev_guide.dart';
import '../rules/hiker_rule_dev_examples.dart';
import 'host_capability_catalog.dart';

/// 端侧 MCP 规则开发文档资源目录（严格中立，复用唯一事实源示例）
class McpRuleDevResources {
  McpRuleDevResources._();

  static const String uiAssetCatalogUri = 'deepcloud://docs/ui-asset-catalog';
  static const String workflowUri = 'deepcloud://docs/rule-dev-workflow';
  static const String hikerQuickstartUri =
      'deepcloud://docs/hiker-rule-quickstart';
  static const String deepAppQuickstartUri =
      'deepcloud://docs/deep-app-dsl-quickstart';
  static const String uiComponentsKitUri = 'deepcloud://docs/ui-components-kit';
  static const String hostCapabilitiesUri =
      'deepcloud://docs/host-capabilities';
  static const String errorLogTodayUri = 'deepcloud://logs/error/today';

  static const List<Map<String, dynamic>> descriptors = [
    {
      'uri': uiAssetCatalogUri,
      'name': 'UI 资产目录与动态场景扩展',
      'description': '组件、场景、图标、配方的参数、版本和支持范围',
      'mimeType': 'text/markdown'
    },
    {
      'uri': workflowUri,
      'name': 'MCP 规则开发与调试闭环指南',
      'description': '端侧 MCP 工具链标准开发流程：抓页面 DOM -> 静态校验 -> 沙箱试跑 -> 热预览 -> 入库',
      'mimeType': 'text/markdown',
    },
    {
      'uri': hikerQuickstartUri,
      'name': '扩展兼容规则快速上手与中立示例',
      'description': '包含完整 HTML/JSON 规则示例、pdfa/pdfh/pd 选择器语法与 @lazyRule 写法',
      'mimeType': 'text/markdown',
    },
    {
      'uri': deepAppQuickstartUri,
      'name': '墨海原生 DeepPage DSL (v1/v2/v3) 快速上手与示例',
      'description': '包含 kind="DeepApp" 完整示例、v2 强契约、v3 自由布局与纯声明式 6 算子说明',
      'mimeType': 'text/markdown',
    },
    {
      'uri': uiComponentsKitUri,
      'name': '墨海通用组件库与场景积木手册',
      'description': '海报网格、分类筛选栏、渲染列表、详情页与提交表单标准组件 JSON 积木模板',
      'mimeType': 'text/markdown',
    },
    {
      'uri': hostCapabilitiesUri,
      'name': '墨海宿主基本能力函数与生态角色字典',
      'description':
          '汇总扩展宿主 JS API、DeepPage DSL 新原语（localVault/callRole/QrCode 等）及本机已装生态服务',
      'mimeType': 'text/markdown',
    },
    {
      'uri': errorLogTodayUri,
      'name': '客户端当日错误日志（只读脱敏）',
      'description': '提供客户端磁盘错误日志目录、当日路径与最近 100 行脱敏错误切片',
      'mimeType': 'text/markdown',
    },
  ];

  static String? readMarkdown(String uri, {ErrorLogService? errorLogService}) {
    switch (uri.trim()) {
      case uiAssetCatalogUri:
        return UiAssetGuide.markdown;
      case workflowUri:
        return _buildWorkflowMarkdown();
      case hikerQuickstartUri:
        return _buildHikerMarkdown();
      case deepAppQuickstartUri:
        return _buildDeepAppMarkdown();
      case uiComponentsKitUri:
        return HostCapabilityCatalog.buildMarkdownForUiKit();
      case hostCapabilitiesUri:
        return HostCapabilityCatalog.buildMarkdownForHostCapabilities();
      case errorLogTodayUri:
        return ErrorLogMcpReader.buildTodayMarkdown(errorLogService ?? ErrorLogService.instance);
      default:
        return null;
    }
  }

  static String _prettyJson(Object data) =>
      const JsonEncoder.withIndent('  ').convert(data);

  static String _buildWorkflowMarkdown() {
    final buf = StringBuffer()
      ..writeln('# 墨海端侧 MCP 规则开发与调试闭环指南')
      ..writeln()
      ..writeln('> 本手册严格中立，所有示例仅使用 `https://example.invalid` 占位域名。')
      ..writeln()
      ..writeln('## 标准 5 步开发闭环')
      ..writeln();
    for (final step in HikerRuleDevExamples.mcpWorkflow) {
      buf.writeln('- **${step['step']}** (`${step['tool']}`): ${step['desc']}');
    }
    buf
      ..writeln()
      ..writeln('## 常用辅助工具')
      ..writeln('- `get_rule_dev_guide(topic="examples")`: 一次性获取双引擎完整示例与字段速查')
      ..writeln('- `get_rule_debug_logs(ruleTitle=...)`: 查看沙箱 `log(...)` 与异常堆栈')
      ..writeln('- `preview_deep_app` / `preview_rule_draft`: 零写库推送至客户端真机预览');
    return buf.toString() + AuthoringGuide.markdown;
  }

  static String _buildHikerMarkdown() {
    final buf = StringBuffer()
      ..writeln('# 扩展兼容规则快速上手与中立示例')
      ..writeln()
      ..writeln('## 1. 完整 HTML 站点最小规则（首页 + 分类 + 搜索 + 二级选集 + lazyRule）')
      ..writeln('```json')
      ..writeln(_prettyJson(HikerRuleDevExamples.minimalHtmlRule))
      ..writeln('```')
      ..writeln()
      ..writeln('## 2. 完整 JSON 接口最小规则')
      ..writeln('```json')
      ..writeln(_prettyJson(HikerRuleDevExamples.minimalJsonApiRule))
      ..writeln('```')
      ..writeln()
      ..writeln('## 3. 选择器语法速查')
      ..writeln();
    HikerRuleDevExamples.selectorSyntax.forEach((k, v) {
      buf.writeln('- `$k`: $v');
    });
    buf
      ..writeln()
      ..writeln('## 4. 常见避坑清单')
      ..writeln();
    for (final tip in HikerRuleDevExamples.commonPitfalls) {
      buf.writeln('- $tip');
    }
    return buf.toString();
  }

  static String _buildDeepAppMarkdown() {
    final buf = StringBuffer()
      ..writeln('# 墨海原生 DeepPage DSL (v1/v2/v3) 快速上手与示例')
      ..writeln()
      ..writeln('## 1. v1 完整 HTML 门户应用示例（pages + pipelines + Grid/MediaCard/EpisodeMatrix）')
      ..writeln('```json')
      ..writeln(_prettyJson(DeepAppDevExamples.minimalHtmlPortalApp))
      ..writeln('```')
      ..writeln()
      ..writeln('## 2. v2 强契约应用示例（appState + paramsSchema + route.* + SidebarShell.onChange）')
      ..writeln('```json')
      ..writeln(_prettyJson(DeepAppDevExamples.minimalV2ContractApp))
      ..writeln('```')
      ..writeln()
      ..writeln('## 3. v3 自由布局与纯声明式六算子示例（If/Repeat + emitEvent + filter/dedup/sort/slice）')
      ..writeln('```json')
      ..writeln(_prettyJson(DeepAppDevExamples.minimalV3FreeformApp))
      ..writeln('```')
      ..writeln()
      ..writeln('## 4. 内置数据连接器模板极简示例')
      ..writeln('```json')
      ..writeln(_prettyJson(DeepAppDevExamples.minimalTemplateApp))
      ..writeln('```')
      ..writeln()
      ..writeln('## 5. 常用管道算子参数格式（与 v3-style-validator.js 对齐）')
      ..writeln();
    DeepAppDevExamples.pipelineOperatorGuide.forEach((k, v) {
      buf.writeln('- **$k**: `$v`');
    });
    buf
      ..writeln()
      ..writeln('## 6. 可用组件、指令与插槽速查')
      ..writeln('- 原子组件: ${DeepAppDevGuide.atomicComponents.join(", ")}')
      ..writeln('- 核心组件: ${DeepAppDevGuide.coreComponents.join(", ")}')
      ..writeln('- 无头原语: ${DeepAppDevGuide.headlessPrimitiveComponents.join(", ")}')
      ..writeln('- 动作类型: ${DeepAppDevGuide.actionTypes.join(", ")}')
      ..writeln('- webCommand: ${DeepAppDevGuide.webCommands.join(", ")}')
      ..writeln('- contributes.slots (schema 8): ${DeepAppDevGuide.contributionSlots.join(", ")}')
      ..writeln('- 宿主完整可挂载插槽 (${DeepAppDevGuide.hostMountableSlots.length}): ${DeepAppDevGuide.hostMountableSlots.join(", ")}')
      ..writeln('- 生态角色 (${DeepAppDevGuide.ecosystemRoles.length}，含 browser-provider): ${DeepAppDevGuide.ecosystemRoles.join(", ")}')
      ..writeln()
      ..writeln('## 7. 三轨 UI 选型指南与跨规则复用（代理冻结政策）')
      ..writeln('- **轨道 A（声明式积木）**：`DeepPage DSL v3` + `BlockRef("provider:<appId>:<block|component>:<localId>")`，支持 `props.props` 覆写、`children`/`Slot` 注入、`style` 合并与事件透传；实时查询 `list_host_capabilities(category="external_ui_blocks")`。')
      ..writeln('- **轨道 B（开源库构建期直通）**：直接使用 `oss:<lib>:<Widget>`（`shadcn` / `forui` / `fluent` / `cupertino`），原厂主题域隔离；实时查询 `list_host_capabilities(category="oss_widgets")`，改清单运行 `npm run sync:oss-widgets`。')
      ..writeln('- **轨道 C（WebBundle 零代理直驱）**：自编译静态前端包（`mohai-slot.json`）+ `packages/mohai-web-bridge/` 薄桥 SDK，直连 `host.themeTokens`、`host.callRole`、`host.navigate`、`media.play`、`http.request`、`storage.*`。')
      ..writeln('- **冻结说明**：`DeepPageRenderer` 已冻结新增手写重型第三方 UI 代理胶水，新 UI 库能力一律走轨道 B 代码生成或轨道 C `WebBundle`。')
      ..writeln()
      ..writeln('## 8. 能力底座身份注册、双轨插槽与 WebBundle 安全边界')
      ..writeln('- **能力底座身份（rules-index.json + rule.json）**：索引侧声明 `category: "capability"` / `capabilityBase: true` / `roles` / `replaces`；包内声明 `capabilityBase: true`、`app.hiddenInLauncher: true` 或 `app.kind: "capability"`（声明 `sidebar.panel` 的包当前亦自动归入能力底座）。清空自定义角色后保留空覆写，不再回退复活原声明角色。')
      ..writeln('- **标准浏览器角色**：`browser-provider`（中文名：`内置浏览器服务`，默认管道 `openUrl`），`BrowserAppLauncher` 优先按角色解析并尊重停用开关。')
      ..writeln('- **双轨插槽注册**：作者轨在 `contributes.slots` 声明；用户轨可在「插槽管理」零改原规则挂载 DSL 小程序/海阔规则，或导入含 `mohai-slot.json` 的 `.zip` `WebBundle` 包。纯 `BlockRef` 小组件需包一层 `page` 指向 `entryPage`。')
      ..writeln('- **音频背景皮肤（`player.background`）**：单选互斥、透至透明顶栏后方、包裹 `IgnorePointer` + `ExcludeFocus`；`WebBundle` 通过 `client.media.onSnapshot(cb)` 零轮询接收 `lyricText` / `nextLyricText` / `lyricIndex` / `dominantColor`。')
      ..writeln('- **WebBundle 安全边界**：8 项敏感权限运行期用户显式授权（fail-closed）；`http.request` 禁自动重定向并逐跳阻断内网/回环/端口 `18100`；WebView 锁定本包同源导航；`storage.*` 键长 `1..128`、值 `≤ 64KB`；`player.captureFrame` 限频 `500ms` 且超 `1MB` 自动等比缩放。')
      ..writeln()
      ..writeln('## 9. 常见校验错误排查')
      ..writeln();
    for (final tip in DeepAppDevExamples.commonPitfalls) {
      buf.writeln('- $tip');
    }
    return buf.toString();
  }
}
