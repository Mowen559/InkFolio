import 'dart:convert';
import '../deep_app_dev_examples.dart';
import '../deep_app_dev_guide.dart';
import '../hiker_rule_dev_examples.dart';
import 'developer_manual_models.dart';

String _pretty(Object value) => const JsonEncoder.withIndent('  ').convert(value);

/// 总览与统一 DeepPage DSL 开发者手册章节（单一版本逻辑，Electron 与 Flutter 全端通用）
class DeveloperManualDslSections {
  DeveloperManualDslSections._();

  static final List<ManualSection> overviewSections = [
    const ManualSection(
      id: 'ov_positioning',
      title: '一、双引擎选型与零内置代码红线',
      badge: 'Principles',
      summary: '墨海客户端是纯中立白盒沙箱测试器。DeepPage DSL 已收敛为单一统一协议（不再区分 v1/v2/v3），Electron 与 Flutter 共用同一套解释器与校验标准；所有示例统一使用 https://example.invalid。',
      rows: [
        ManualTableRow(
          name: 'DeepPage DSL（统一标准）',
          detail: '单一跨端声明式应用协议：内置 AST 表达式与 35+ 管道、零 JS 声明式变换与控制流、自由布局、computed 派生状态、setState.ops 及高交互插件插槽',
          example: 'kind: "DeepApp", schemaVersion: "1.0", dslContract: "v4"',
        ),
        ManualTableRow(
          name: '海阔兼容规则',
          detail: '适合快速迁移既有 HTML/JS 规则、重度脚本逆向与 @lazyRule 场景',
          example: 'find_rule / detail_find_rule',
        ),
      ],
      bullets: [
        '历史规则包中的 dslContract（省略或 v1/v2/v3）会自动按统一解释器无缝运行，无需版本迁移割裂；新规则统一写 "dslContract": "v4"。',
        '高系统交互能力（如复杂音频可视化、自定义弹幕引擎、原生外设交互）通过 ExtensionSlot + slotInvoke 双向引用外部插槽插件对齐实现。',
      ],
    ),
    const ManualSection(
      id: 'ov_unified_capabilities',
      title: '二、统一 DeepPage DSL 核心能力全景',
      badge: 'Unified DSL',
      summary: '一套契约同时覆盖轻量看板、工具箱、内嵌浏览器与多源媒体应用，提供不亚于手写源代码的表达力。',
      rows: [
        ManualTableRow(name: 'AST 表达式与 35+ 管道', detail: '零 eval 递归下降求值，支持算术/三元/比较/??/&&/||、平衡 \${...} 扫描（兼容 \\d{4} 与 regex("a|b")）及 35+ 字符串/数组/数学管道', example: r'${state.items.length > 0 ? "共 " + state.items.length + " 项" : "空"}'),
        ManualTableRow(name: '多源提取与纯声明式变换', detail: 'jsonExtract（支持 \$..key 深度查找与 objectToEntries）、htmlExtract（支持 [] 数组与 children 嵌套）、regexExtract（all/fields/parseJson）与 6 变换算子', example: 'filter / sort / mapFields / slice / dedup / merge'),
        ManualTableRow(name: '结构化管道控制流', detail: '内置 branch（thenSteps/elseSteps）、tryCatch（retries + vars.\$error + fallback）与 forEach/mapSteps（有界并发 + flatten）', example: 'branch / tryCatch / forEach'),
        ManualTableRow(name: 'UI 派生状态与集合算子', detail: '支持 page.computed 链式派生、setState/setAppState.ops 6 类不可变集合更新、If/Match/Repeat 流程节点与 custom: 具名多插槽', example: 'append / upsertByKey / removeByKey / toggleInList / increment'),
        ManualTableRow(name: '安全防线与双端密码学', detail: 'ReDoS 长度与回溯拦截、__proto__/prototype/constructor 原型链阻断、无 Node 环境下纯 JS 同步加密（MD5/SHA256/HMAC/AES/Base64）', example: 'compileSafeRegex / 零 new Function'),
        ManualTableRow(name: '高交互插件插槽对齐', detail: 'ExtensionSlot 声明式挂载 + slotEmit 上报 + slotInvoke 双向 RPC（带超时与 fallback），与 WebBundle / 宿主原生能力无损打通', example: '{"type":"slotInvoke","slotId":"player.overlay","method":"getState"}'),
      ],
    ),
    ManualSection(
      id: 'ov_mcp_workflow',
      title: '三、端侧 MCP 5 步开发调试闭环',
      badge: 'MCP',
      summary: '配合本机 MCP 服务（默认 18100 端口）与 AI 工具，按以下标准流程完成零污染开发。',
      rows: [
        for (final step in HikerRuleDevExamples.mcpWorkflow)
          ManualTableRow(
            name: step['step'] ?? '',
            detail: step['desc'] ?? '',
            example: step['tool'],
          ),
      ],
      bullets: const [
        '可通过 get_rule_dev_guide(topic="all|fields|col_type|api|examples|deep_app|ui_assets") 获取统一结构化契约。',
        '可通过 list_host_capabilities(category="external_ui_blocks") 动态查询已安装的跨规则声明式小组件。',
        'preview_rule_draft / preview_deep_app 响应附带 ackPoll，可直接轮询 get_rule_debug_logs(runId=...) 获取真实渲染 ACK。',
        '可通过 MCP Resources 读取 deepcloud://docs/rule-dev-workflow、hiker-rule-quickstart、deep-app-dsl-quickstart、ui-components-kit、host-capabilities、ui-asset-catalog。',
      ],
    ),
    const ManualSection(
      id: 'ov_three_track_ui',
      title: '四、三轨 UI 选型指南与手写代理冻结',
      badge: '3 Tracks',
      summary: '根据跨端一致性、原生组件质感与生态自由度在三条轨道间按需选择；DeepPageRenderer 已冻结新增手写重型 UI 代理。',
      rows: [
        ManualTableRow(
          name: '轨道 A · 声明式积木',
          detail: '统一 DeepPage DSL + BlockRef("provider:*")，跨端/TV 焦点友好、零构建成本',
          example: 'external_ui_blocks',
        ),
        ManualTableRow(
          name: '轨道 B · 开源库直通',
          detail: '构建期代码生成 oss:<lib>:<Widget>（shadcn / forui / fluent / cupertino），原厂主题隔离',
          example: 'oss_widgets / sync:oss-widgets',
        ),
        ManualTableRow(
          name: '轨道 C · WebBundle 直驱',
          detail: '静态前端包 + mohai-web-bridge 薄桥 SDK，直跑 React/Vue/Tailwind/shadcn Web 生态',
          example: 'host.themeTokens / host.callRole / host.navigate',
        ),
      ],
      bullets: [
        '新增 Flutter 开源 UI 库控件统一走 oss-widgets-manifest.json + scripts/sync-oss-widgets.js，严禁在 DeepPageRenderer 手写单组件代理。',
        '高交互原生能力或自定义前端组件可通过 ExtensionSlot + slotInvoke 挂载调用，无需修改宿主核心代码。',
        'WebBundle 需在 mohai-slot.json 声明最小权限集（role.invoke / host.navigate / player.control 等）。',
      ],
    ),
    ManualSection(
      id: 'ov_capability_and_slots',
      title: '五、能力底座身份注册、双轨插槽与 WebBundle 安全边界',
      badge: 'Kernel',
      summary: '区分「宿主容器」「能力底座」「前台小程序」三层定位，支持作者声明轨、用户零改原规则挂载轨与 WebBundle 静态包轨。',
      rows: const [
        ManualTableRow(
          name: '能力底座索引身份',
          detail: 'rules-index.json 声明 category: "capability" / capabilityBase: true / roles / replaces（可选 removeReplaced）',
          example: '"capabilityBase": true',
        ),
        ManualTableRow(
          name: '规则包底座标记',
          detail: 'rule.json 声明 capabilityBase: true、app.hiddenInLauncher: true 或 app.kind: "capability"；声明 sidebar.panel 的包当前也会自动归入能力底座',
          example: '"roles": ["system-utility"]',
        ),
        ManualTableRow(
          name: '标准角色 browser-provider',
          detail: '内置浏览器服务角色（默认管道 openUrl）；BrowserAppLauncher 优先按角色解析，停用开关对回退路径同样生效',
          example: '"roles": ["browser-provider"]',
        ),
        ManualTableRow(
          name: '双轨插槽注册',
          detail: '作者轨写 contributes.slots；用户轨在「插槽管理」零改原规则挂载 DSL/海阔规则或导入含 mohai-slot.json 的 .zip WebBundle',
          example: 'player.background / home.surface',
        ),
        ManualTableRow(
          name: '音频背景皮肤 (player.background)',
          detail: '单选互斥、透至透明顶栏后方、默认 IgnorePointer/ExcludeFocus；通过 client.media.onSnapshot(cb) 零轮询接收曲目与 lyricText/nextLyricText/lyricIndex/dominantColor',
          example: 'client.media.onSnapshot(fn)',
        ),
        ManualTableRow(
          name: 'WebBundle 安全边界',
          detail: '敏感权限运行期显式授权（fail-closed）、HTTP 代理禁自动重定向并逐跳阻断内网与 18100 端口、WebView 同源导航锁、storage.* 键长 1..128 / 值 ≤ 64KB、captureFrame 500ms 限频与 1MB 自动缩放',
          example: 'mohai-slot.json permissions',
        ),
      ],
      bullets: [
        'schema.js CONTRIBUTION_SLOTS（${DeepAppDevGuide.contributionSlots.length}）：${DeepAppDevGuide.contributionSlots.join(", ")}',
        '宿主可挂载插槽（${DeepAppDevGuide.hostMountableSlots.length}）：${DeepAppDevGuide.hostMountableSlots.join(", ")}',
        '纯 BlockRef 小组件需包一层 DeepApp page 并在 contributes.slots 指定 entryPage，或通过 component 字段内联节点。',
      ],
    ),
  ];

  static final List<ManualSection> dslSections = [
    const ManualSection(
      id: 'dsl_schema_and_expr',
      title: '一、统一协议结构、AST 表达式与 35+ 管道',
      badge: 'Core Spec',
      summary: '所有 DeepApp 包共用一套顶层契约与安全表达式引擎：不再划分 v1/v2/v3 功能边界，Electron 与 Flutter 执行结果完全一致。',
      rows: [
        ManualTableRow(name: '顶层必填字段', detail: 'kind: "DeepApp"、schemaVersion: "1.0"、dslContract: "v4"（兼容读取旧包 v1/v2/v3）、app、pages'),
        ManualTableRow(name: '状态与路由域', detail: 'appState（包内跨页共享）、page.state（页内状态）、page.computed（链式派生）；UI 绑定统一用 \${route.*} / \${state.*} / \${computed.*} / \${appState.*}（禁用 \${params.*}）'),
        ManualTableRow(name: 'AST 安全求值', detail: '支持 + - * / %、== != > >= < <=、&& || ?? !、三元 a ? b : c、属性与索引访问、.length；零 eval 且阻断 __proto__/prototype/constructor', example: r'${(state.price * 2) - 5}'),
        ManualTableRow(name: '35+ 管道滤镜', detail: 'trim/lower/upper/toString/toNumber/toBool/not/urlEncode/urlDecode/htmlDecode/resolveUrl/default/prefix/suffix/replace/regex/regexReplace/split/join/slice/length/first/last/at/keys/values/flatten/reverse/unique/jsonParse/jsonStringify/base64Encode/base64Decode/add/sub/mul/div/mod/round/floor/ceil/abs/clamp', example: r"${item.title | regex('(\d{4})', 1) | default('未知')}"),
        ManualTableRow(name: '统一条件 AST', detail: 'when / visibleWhen 支持 bool、模板字符串，以及 { all, any, not, value, eq, neq, gt, gte, lt, lte, startsWith, endsWith, in, contains, regex, notEmpty, empty }', example: '{"all":[{"value":"\${state.score}","gte":8.5}]}'),
      ],
      bullets: [
        '合法表达式根：state, appState, computed, route, form, item, event, env, props, slot, index, response, params, source, vars, context, viewer, vault, room。',
        '所有正则表达式自动经过 ReDoS 安全检查（长度 ≤ 256，拦截嵌套量词灾难性回溯）。',
      ],
    ),
    ManualSection(
      id: 'dsl_components_and_style',
      title: '二、组件体系、样式令牌、局部多插槽与跨规则复用',
      badge: 'UI & Layout',
      summary: '所有内置组件、受控流程节点与安全样式令牌开箱即用，严禁像素绝对定位与硬编码色值。',
      rows: [
        const ManualTableRow(name: '导航与布局壳', detail: 'Page / TopTabs / BottomNav / BottomSheet / SidebarShell / ViewSwitch / Row / Column / Stack / Box / Grid / SplitRow / Rail / Section'),
        const ManualTableRow(name: '受控流程节点', detail: 'If(condition + thenChild/elseChild)、Match(value + cases + defaultCase)、Repeat(bind + itemTemplate)；注意 Switch 是表单开关而非分支节点'),
        const ManualTableRow(name: '表单与反馈组件', detail: 'Form / Input / Textarea / InputNumber / DatePicker / Radio / Checkbox / Rate / Select / SelectPill / ChipGroup / Switch / Slider / SearchBar / FilterBar / Progress / KeyValue / Alert / Empty / Skeleton / Avatar / Breadcrumb / Divider / Collapse / Steps / Tooltip / Popover / Dialog'),
        ManualTableRow(name: '媒体与无头原语', detail: 'HeroBanner / DetailHeader / MediaCard / PosterMarquee / EpisodeMatrix / SeasonEpisodePicker / FacetFilterSheet / WebEmbed / ${DeepAppDevGuide.headlessPrimitiveComponents.join(" / ")}'),
        const ManualTableRow(name: '局部组件与具名多插槽', detail: 'components.<Name> 支持 propsSchema、events(emitEvent) 与多插槽：调用方写 slots: { header: [...], default: [...] }，定义内写 Slot(name="header") 或 \${slot.header}；隔离域禁读外部 state/appState/vault'),
        const ManualTableRow(name: '跨规则动态复用', detail: 'BlockRef.props.block = "provider:<appId>:<block|component>:<localId>"，支持 props.props 覆写、children/Slot 注入与缺失自动降级'),
      ],
      bullets: [
        '允许 style 令牌：direction, align, justify, wrap, flex(0~24), gap/padding/margin(尺度枚举或 0~64), width, maxWidth, minHeight, aspectRatio, surface, radius, border, tone, anchor, fullSpan, responsive({desktop,mobile,tv})。',
        '禁止 style 属性：x, y, left, top, right, bottom, zIndex, position, css, style, color, backgroundColor, background, borderColor, scrollable 及 #hex/rgb()/hsl()/javascript:。',
        '嵌套与渲染预算：局部组件深度 ≤ 6、静态展开节点 ≤ 2000、Repeat 上限 500 项，禁止嵌套 scrollable。',
      ],
    ),
    const ManualSection(
      id: 'dsl_pipelines_and_flow',
      title: '三、数据提取器、纯声明式六算子与管道控制流',
      badge: 'Pipelines',
      summary: '所有管道算子双端离线同构执行（含无 Node 环境下的纯 JS 同步加密），覆盖抓取、清洗、分支、容错重试与并发映射。',
      rows: [
        ManualTableRow(name: 'jsonExtract', detail: '支持 \$..key 深度递归查找、objectToEntries（将键值对象转为 [{key,value}]）与多候选 || + 管道映射', example: '{"op":"jsonExtract","root":"\$..items","fields":{"id":"id","title":"title | trim"}}'),
        ManualTableRow(name: 'htmlExtract', detail: '支持 [] 数组后缀（如 .tag@text[]）与 children 递归子列表提取，一次 DOM 扫描产出多级结构', example: '{"op":"htmlExtract","list":".line","fields":{"tags":".tag@text[]"},"children":{"eps":{"list":"a","fields":{"url":"@href | resolveUrl"}}}}'),
        ManualTableRow(name: 'regexExtract', detail: '安全正则提取，支持 all: true、命名/序号分组 fields 与 parseJson: true 直接解析内联 JSON', example: '{"op":"regexExtract","pattern":"__DATA__=(\\\\{.*?\\\\});","group":1,"parseJson":true}'),
        ManualTableRow(name: '纯声明式 6 变换', detail: 'filter(where.{field,cmp,value}) / sort(by,order) / mapFields(fields) / slice(offset?,limit) / dedup(by,keep?) / merge(mode:"concat"|"objectMerge",inputs)', example: '{"op":"filter","where":{"field":"status","cmp":"eq","value":"active"}}'),
        ManualTableRow(name: 'branch / tryCatch / forEach', detail: 'branch(when/thenSteps/elseSteps)；tryCatch(retries<=5/retryDelayMs/trySteps/catchSteps 读取 vars.\$error/fallback)；forEach/mapSteps(maxItems<=200/concurrency<=8/flatten)', example: '{"op":"tryCatch","retries":2,"trySteps":[...],"catchSteps":[...]}'),
        ManualTableRow(name: '加密与宿主能力', detail: 'md5 / sha256 / hmac / aesEncrypt / aesDecrypt / rsaSign / base64 / mediaTransform / http / federate / hostQuery / callRole / callProvider / parsePlaylists', example: '{"op":"aesDecrypt","mode":"CBC","keyBits":128,"key":"...","iv":"..."}'),
      ],
    ),
    ManualSection(
      id: 'dsl_actions_and_slots',
      title: '四、动作系统、集合状态算子与高交互插件插槽',
      badge: 'Actions & Slots',
      summary: '通过声明式动作完成状态更新、导航、弹窗、网页控制，并通过 ExtensionSlot + slotInvoke 双向对接原生/社区高交互插件。',
      rows: [
        const ManualTableRow(name: 'setState / setAppState', detail: '支持非空 patch 浅合并，或使用 ops 执行 6 类不可变集合算子：append / prepend / removeByKey / upsertByKey / toggleInList / increment', example: '{"type":"setState","ops":[{"op":"upsertByKey","path":"items","keyField":"id","item":"\${event.item}"}]}'),
        const ManualTableRow(name: 'navigate / pagination', detail: 'paramsSchema.required 校验必填入参；支持 navigate.mode(push/replace)、navigateBack(delta/result)、onResume、parallel 与 page/cursor 分页 + cachePolicy'),
        const ManualTableRow(name: 'ExtensionSlot 嵌入插槽', detail: '声明 slotId/slot、pluginId、role、capabilities、context 与 events；监听插件通过 slotEmit / deepcloud:slot-event 推送的事件', example: '{"id":"s1","type":"ExtensionSlot","props":{"slotId":"player.overlay","pluginId":"danmaku.engine"}}'),
        const ManualTableRow(name: 'slotInvoke 双向 RPC', detail: '按 slotId 或 pluginId 调用挂载插件暴露的 method(params)，结果回写 assignTo；超时或未挂载时自动执行 fallback/onError 或写入 errorTo', example: '{"type":"slotInvoke","slotId":"player.overlay","method":"seekTo","params":{"sec":30},"assignTo":"res","fallback":[...]}'),
        ManualTableRow(name: 'WebEmbed 指令与事件', detail: 'webCommand (11): ${DeepAppDevGuide.webCommands.join(", ")}；事件 (8): ${DeepAppDevGuide.webEmbedEvents.join(", ")}'),
        const ManualTableRow(name: '其他内置动作', detail: 'fetchPipeline / pollPipeline / submitForm / setPref / openModal(form|confirm|select) / authChallenge / captureWebCredential / playMedia / openReader / openSearch / enqueueDownload / openCloudShare / openHost / openExternal / toast / emitEvent / slotEmit'),
      ],
      codeBlocks: const [
        ManualCodeBlock(
          label: 'ExtensionSlot + slotInvoke 高交互插件对齐示例',
          language: 'json',
          code: '''{
  "id": "ext_panel",
  "type": "ExtensionSlot",
  "props": {
    "slotId": "player.overlay",
    "pluginId": "danmaku.engine",
    "capabilities": ["overlay", "sync"],
    "context": { "keyword": "\${state.keyword}" }
  },
  "events": {
    "pick_item": [
      { "type": "setState", "ops": [{ "op": "upsertByKey", "path": "items", "keyField": "id", "item": "\${event.payload}" }] },
      { "type": "slotInvoke", "slotId": "player.overlay", "method": "ack", "params": { "id": "\${event.payload.id}" }, "fallback": [{ "type": "toast", "message": "插件未就绪" }] }
    ]
  }
}''',
        ),
        ManualCodeBlock(
          label: 'WebBundle 双向通信最小代码',
          language: 'javascript',
          code: '''import { createMohaiClient } from './mohai-web-bridge.js';
const client = createMohaiClient();
client.slot.onContext((ctx) => console.log('context', ctx));
await client.slot.emit('pick_item', { id: '1', note: 'hello' });
await client.host.syncTheme();''',
        ),
      ],
    ),
    ManualSection(
      id: 'dsl_examples_and_pitfalls',
      title: '五、完整可校验中立示例与常见避坑清单',
      badge: 'Runnable',
      summary: '展示统一 DeepPage DSL 标准包（含 computed、AST 表达式、控制流、集合状态算子、具名多插槽与插件插槽），以及高频校验错误排查。',
      codeBlocks: [
        ManualCodeBlock(
          label: '统一 DeepPage DSL 完整示例（可直接校验运行）',
          language: 'json',
          code: _pretty(DeepAppDevExamples.unifiedDeepAppExample),
        ),
        ManualCodeBlock(
          label: '内置数据连接器模板极简示例',
          language: 'json',
          code: _pretty(DeepAppDevExamples.minimalTemplateApp),
        ),
      ],
      bullets: DeepAppDevExamples.commonPitfalls,
    ),
  ];
}
