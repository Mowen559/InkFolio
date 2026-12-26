import 'dart:convert';
import '../deep_app_dev_examples.dart';
import '../deep_app_dev_guide.dart';
import '../hiker_rule_dev_examples.dart';
import 'developer_manual_models.dart';

String _pretty(Object value) => const JsonEncoder.withIndent('  ').convert(value);

/// 总览、缺失项核对与 DeepPage DSL v1 / v2 / v3 全版本开发者手册章节
class DeveloperManualDslSections {
  DeveloperManualDslSections._();

  static final List<ManualSection> overviewSections = [
    const ManualSection(
      id: 'ov_positioning',
      title: '一、双引擎选型与零内置代码红线',
      badge: 'Principles',
      summary: '墨海客户端是纯中立白盒沙箱测试器。所有示例代码严禁携带任何第三方商业站点域名或爬虫脚本，统一使用 https://example.invalid。',
      rows: [
        ManualTableRow(name: '海阔兼容规则', detail: '适合快速迁移既有 HTML/JS 规则、重度脚本逆向与 @lazyRule 场景', example: 'find_rule / detail_find_rule'),
        ManualTableRow(name: 'DeepPage DSL v1', detail: '结构化跨端应用包，适合标准门户/列表/详情/CMS 模板', example: 'kind: "DeepApp", schemaVersion: "1.0"'),
        ManualTableRow(name: 'DeepPage DSL v2', detail: '在 v1 之上启用强契约校验、跨页 appState、分页与路由参数守卫', example: 'dslContract: "v2"'),
        ManualTableRow(name: 'DeepPage DSL v3', detail: '完整包含 v2，并增加自由布局、流程节点、安全 style 令牌与零 JS 六算子', example: 'dslContract: "v3"'),
      ],
    ),
    const ManualSection(
      id: 'ov_matrix',
      title: '二、DSL v1 / v2 / v3 核心能力对比矩阵',
      badge: 'v1 → v3',
      summary: '三代协议共用 schemaVersion: "1.0" 向后兼容，通过顶层 dslContract 字段渐进开启严格门禁与高级能力。',
      rows: [
        ManualTableRow(name: '顶层声明', detail: 'v1 仅 schemaVersion；v2 加 dslContract: "v2"；v3 加 dslContract: "v3"', example: '"dslContract": "v3"'),
        ManualTableRow(name: '状态与路由作用域', detail: 'v1 宽松；v2/v3 新增 appState，UI 节点禁止 \${params.*} 必须改用 \${route.*}', example: '\${route.itemId} / \${appState.tab}'),
        ManualTableRow(name: 'SidebarShell 事件', detail: 'v1 兼容历史；v2/v3 强制统一为 onChange 并使用 setState/setAppState.patch', example: '"onChange": [{type:"setAppState",patch:{...}}]'),
        ManualTableRow(name: '导航与返回', detail: 'v2/v3 支持 paramsSchema.required、navigate.mode(push/replace)、navigateBack、onResume', example: '"mode": "replace"'),
        ManualTableRow(name: '分页与缓存', detail: 'v2/v3 支持 node/page.pagination(page/cursor) 与 pipeline.cachePolicy', example: 'memory / swr-disk / network-only'),
        ManualTableRow(name: '导航外壳与流程节点', detail: 'v3 新增 TopTabs、BottomNav、BottomSheet、If、Match、Repeat', example: 'If / Match / Repeat'),
        ManualTableRow(name: '样式令牌与组件隔离', detail: 'v3 新增安全 style 令牌、brandAccent、components.events/propsSchema 与 emitEvent', example: '禁止 x/y/zIndex/裸Hex/嵌套滚动'),
        ManualTableRow(name: '数据变换管道', detail: 'v3 新增 6 个零 JS 纯声明式算子：filter / sort / mapFields / slice / dedup / merge', example: 'filter.where.{field,cmp,value}'),
        ManualTableRow(name: '内嵌浏览器与插件插槽', detail: 'v3 支持 WebEmbed + 11 条 webCommand + 8 个事件，以及 8 大 contributes.slots 与 20 个宿主可挂载插槽', example: 'toolbar.global / sidebar.panel / player.background'),
      ],
    ),
    const ManualSection(
      id: 'ov_gaps_fixed',
      title: '三、本次核对并修复的文档缺失与契约漂移',
      badge: 'Audit',
      summary: '对照 packages/deep-page-dsl 源码与海阔全景手册，已修正以下原有文档错误与盲区。',
      isWarningCallout: true,
      callout: '此前文档中 filter/slice/merge 的写法与真实校验器 v3-style-validator.js 存在冲突，现已全部按真实源码契约修正！',
      bullets: [
        '已修正 filter 契约：旧文档误写 { field, eq }，真实契约为 { field, cmp: "eq", value }（支持最多两层 all/any）。',
        '已修正 slice 契约：旧文档误写 start/end，真实契约为 offset（可选）/ limit（必填非负整数）。',
        '已修正 merge 契约：旧文档误写 sources，真实契约为 mode: "concat"|"objectMerge" + inputs: [...]；dedup 补全 keep: "first"|"last"。',
        '已补齐 23 个缺失组件：BottomSheet、PosterMarquee、FacetFilterSheet、SeasonEpisodePicker、Radio/Checkbox/Textarea/InputNumber/Rate、Alert/Empty/Skeleton/Avatar、Breadcrumb/Divider/Collapse/Steps/ThemeSandbox/OssShowcase、DatePicker/Tooltip/Popover/Dialog 及无头原语 VideoSurface/AudioSurface/WebSurface。',
        '已补齐 11 条真实 webCommand 与 8 个 WebEmbed 事件、7 个 contributes.slots、表达式根 vars/room 与 v2/v3 完整可校验示例。',
        '已融合海阔全景手册缺失项：四大解析范式、pdfl/post/fetchCodeByBrowser/getCookie/加解密/getMyVar/MY_CATE/@lazyRule 模板/@Headers 协议与渲染分发。',
      ],
    ),
    ManualSection(
      id: 'ov_mcp_workflow',
      title: '四、端侧 MCP 5 步开发调试闭环',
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
        '可通过 get_rule_dev_guide(topic="all|fields|col_type|api|examples|deep_app|ui_assets") 获取结构化契约。',
        '可通过 list_host_capabilities(category="external_ui_blocks") 动态查询已安装的跨规则声明式小组件。',
        'preview_rule_draft / preview_deep_app 响应附带 ackPoll，可直接轮询 get_rule_debug_logs(runId=...) 获取真实渲染 ACK。',
        '可通过 MCP Resources 读取 deepcloud://docs/rule-dev-workflow、hiker-rule-quickstart、deep-app-dsl-quickstart、ui-components-kit、host-capabilities、ui-asset-catalog。',
      ],
    ),
    const ManualSection(
      id: 'ov_three_track_ui',
      title: '五、三轨 UI 选型指南与手写代理冻结',
      badge: '3 Tracks',
      summary: '根据跨端一致性、原生组件质感与生态自由度在三条轨道间按需选择；DeepPageRenderer 已冻结新增手写重型 UI 代理。',
      rows: [
        ManualTableRow(
          name: '轨道 A · 声明式积木',
          detail: 'DeepPage DSL v3 + BlockRef("provider:*")，跨端/TV 焦点友好、零构建成本',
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
        '说明：macos_ui 2.2.0 需 Flutter 3.27+（Color.withValues），当前由 SDK CupertinoTheme 直通替代。',
        'WebBundle 需在 mohai-slot.json 声明最小权限集（role.invoke / host.navigate / player.control 等）。',
      ],
    ),
    ManualSection(
      id: 'ov_capability_and_slots',
      title: '六、能力底座身份注册、双轨插槽与 WebBundle 安全边界',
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

  static final List<ManualSection> dslV1Sections = [
    const ManualSection(
      id: 'v1_schema',
      title: '一、DSL v1 协议结构与顶层字段',
      badge: 'v1 Base',
      summary: '所有 DeepApp 包的兼容基座：声明 kind="DeepApp"、schemaVersion="1.0"、app 元信息、pipelines 与 pages。',
      rows: [
        ManualTableRow(name: 'kind / schemaVersion', detail: '必填固定值 "DeepApp" 与 "1.0"'),
        ManualTableRow(name: 'app', detail: 'id(2~64位小写), name, version(>=1 整数), entryPage, author?, description?'),
        ManualTableRow(name: 'styleRecipe', detail: 'preset: cinema|editorial|bento|glass-minimal|compact-geek|gallery'),
        ManualTableRow(name: 'extendsData', detail: '可选内置数据模板：maccms-json-v10 / rest-json-portal / host-media-catalog / federated-vod-matrix'),
        ManualTableRow(name: 'pipelines', detail: '命名数据管道，每步 op 需在允许集合内，steps 非空'),
        ManualTableRow(name: 'pages', detail: '页面字典，每个 root 与子节点必须含唯一 id 和有效 type'),
        ManualTableRow(name: 'expressionRoots', detail: '合法表达式首段根：state, appState, route, form, item, event, env, props, slot, index, response, params, source, vars, context, viewer, vault, room'),
      ],
    ),
    ManualSection(
      id: 'v1_components_actions',
      title: '二、原子 / 核心 / 桌面超集组件与动作集',
      badge: 'Components',
      summary: 'v1 涵盖基础布局、门户卡片、表单、动作与跨端宿主能力调用。',
      bullets: [
        '原子组件（${DeepAppDevGuide.atomicComponents.length}）：${DeepAppDevGuide.atomicComponents.join(", ")}',
        '桌面超集（${DeepAppDevGuide.desktopSupersetComponents.length}）：${DeepAppDevGuide.desktopSupersetComponents.join(", ")}',
        '常用动作类型（${DeepAppDevGuide.actionTypes.length}）：${DeepAppDevGuide.actionTypes.join(", ")}',
        '管道算子（${DeepAppDevGuide.pipelineOperators.length}）：${DeepAppDevGuide.pipelineOperators.join(", ")}',
        'hostQuery 目标：${DeepAppDevGuide.hostQueryTargets.join(", ")}',
      ],
    ),
    ManualSection(
      id: 'v1_examples',
      title: '三、DSL v1 完整中立示例',
      badge: 'Runnable',
      summary: 'HTML 门户完整三页应用与 CMS 模板极简应用示例。',
      codeBlocks: [
        ManualCodeBlock(
          label: 'v1 HTML 门户示例（home + search + detail）',
          language: 'json',
          code: _pretty(DeepAppDevExamples.minimalHtmlPortalApp),
        ),
        ManualCodeBlock(
          label: 'v1 CMS 数据连接器模板示例',
          language: 'json',
          code: _pretty(DeepAppDevExamples.minimalTemplateApp),
        ),
      ],
    ),
  ];

  static final List<ManualSection> dslV2Sections = [
    const ManualSection(
      id: 'v2_contracts',
      title: '一、DSL v2 强契约门禁与核心升级',
      badge: 'dslContract: "v2"',
      summary: '保留 schemaVersion: "1.0" 不变，顶层声明 dslContract: "v2" 后启用严格契约校验，消除运行期静默失败。',
      rows: [
        ManualTableRow(name: 'appState + setAppState', detail: '包内跨页共享状态；setState/setAppState 必须提供非空 patch 对象（禁止散写 key/value）', example: '{"type":"setAppState","patch":{"activeView":"home"}}'),
        ManualTableRow(name: 'paramsSchema.required', detail: '跳转目标页声明必填参数，静态校验 navigate.params 是否漏传', example: '"paramsSchema": {"required":["itemId"]}'),
        ManualTableRow(name: 'UI 禁用 \${params.*}', detail: 'props/bind/visibleWhen 禁止使用 \${params.*}，请统一改为 \${route.*} / \${state.*} / \${appState.*}', example: '\${route.title}'),
        ManualTableRow(name: 'navigate.mode / navigateBack / onResume', detail: '支持 push/replace、指定 delta 返回及页面恢复钩子', example: '"mode": "push", "onResume": [...]'),
        ManualTableRow(name: 'SidebarShell.onChange', detail: '严禁再使用废弃的 onSelect；包含多视图 ViewSwitch 时必须通过 onChange.setState/setAppState.patch 同步视图键'),
        ManualTableRow(name: 'pagination + cachePolicy', detail: '支持 page/cursor 分页（必须含 pipeline 与 assignTo）与 memory/swr-disk/network-only 缓存策略'),
        ManualTableRow(name: 'parallel 并行动作', detail: 'actions 数组非空，同时执行多条无依赖动作'),
      ],
    ),
    const ManualSection(
      id: 'v2_migration',
      title: '二、v1 → v2 平滑迁移检查清单',
      badge: 'Migration',
      summary: '升级旧包时按以下 5 项逐一自检，再运行 deep-dsl validate 或 MCP validate_rule。',
      bullets: [
        '1. 顶层补充 "dslContract": "v2"（保持 "schemaVersion": "1.0"）。',
        '2. 将所有 setState / setAppState 改为非空 patch 对象载荷。',
        '3. 将 UI 节点中的 \${params.xxx} 全部替换为 \${route.xxx}（pipeline 内仍可使用 params）。',
        '4. 将 SidebarShell.onSelect 改为 onChange 并同步 ViewSwitch activeKey。',
        '5. 为详情/子页补充 paramsSchema.required，为列表/管道补充 pagination 与 cachePolicy。',
      ],
    ),
    ManualSection(
      id: 'v2_example',
      title: '三、DSL v2 完整可校验示例',
      badge: 'Runnable',
      summary: '涵盖 appState、SidebarShell.onChange、ViewSwitch、pagination、cachePolicy、paramsSchema 与 \${route.*}。',
      codeBlocks: [
        ManualCodeBlock(
          label: 'minimalV2ContractApp',
          language: 'json',
          code: _pretty(DeepAppDevExamples.minimalV2ContractApp),
        ),
      ],
    ),
  ];

  static final List<ManualSection> dslV3Sections = [
    ManualSection(
      id: 'v3_components',
      title: '一、DSL v3 专属自由编排组件与无头原语',
      badge: 'dslContract: "v3"',
      summary: 'v3 完整包含 v2 全部契约，并开放无壳自由编排、受控流程节点、表单反馈控件与无头媒体原语。',
      rows: [
        const ManualTableRow(name: '导航与浮层', detail: 'TopTabs / BottomNav / BottomSheet（自由页无壳编排）'),
        const ManualTableRow(name: '受控流程节点', detail: 'If(condition + thenChild/elseChild)、Match(value + cases)、Repeat(bind + itemTemplate)'),
        const ManualTableRow(name: '增强媒体与筛选', detail: 'PosterMarquee / FacetFilterSheet / SeasonEpisodePicker'),
        const ManualTableRow(name: '表单与反馈组件', detail: 'Progress/Slider/ChipGroup/KeyValue/Radio/Checkbox/Textarea/InputNumber/Rate/Alert/Empty/Skeleton/Avatar/Breadcrumb/Divider/Collapse/Steps/DatePicker/Tooltip/Popover/Dialog/ThemeSandbox/OssShowcase'),
        ManualTableRow(name: '无头媒体原语', detail: DeepAppDevGuide.headlessPrimitiveComponents.join(' / ')),
      ],
    ),
    const ManualSection(
      id: 'v3_transforms',
      title: '二、零 JS 纯声明式数据变换六算子（真契约）',
      badge: '6 Operators',
      summary: '全部算子必须声明 dslContract: "v3"，严禁访问 __proto__ / constructor / prototype。',
      rows: [
        ManualTableRow(name: 'filter', detail: 'where 必须含 field 与枚举 cmp，最多两层 all/any 组合', example: '{"op":"filter","where":{"field":"status","cmp":"eq","value":"active"}}'),
        ManualTableRow(name: 'sort', detail: '指定字段路径 by 与可选 order ("asc"|"desc")', example: '{"op":"sort","by":"score","order":"desc"}'),
        ManualTableRow(name: 'mapFields', detail: '提供非空 fields 映射对象重组字段结构', example: '{"op":"mapFields","fields":{"id":"\${item.id}","title":"\${item.name}"}}'),
        ManualTableRow(name: 'slice', detail: 'limit 必填非负整数，offset 可选非负整数', example: '{"op":"slice","offset":0,"limit":20}'),
        ManualTableRow(name: 'dedup', detail: '按 by 去重，可选 keep ("first"|"last")', example: '{"op":"dedup","by":"id","keep":"first"}'),
        ManualTableRow(name: 'merge', detail: '必须显式指定 mode ("concat"|"objectMerge") 与非空 inputs 数组', example: '{"op":"merge","mode":"concat","inputs":["\${state.a}","\${state.b}"]}'),
      ],
    ),
    const ManualSection(
      id: 'v3_style_and_budget',
      title: '三、安全 style 令牌、组件隔离与渲染预算',
      badge: 'Guardrails',
      summary: '跨端主题一致性依赖语义化令牌，静态校验器会直接拦截像素硬编码、色值字面量与越权作用域。',
      bullets: [
        '允许 style 属性：direction, align, justify, wrap, flex(0~24), gap/padding/margin(尺度枚举或 0~64), width, maxWidth, minHeight, aspectRatio, surface, radius, border, tone, anchor, fullSpan, responsive({desktop,mobile,tv})。',
        '禁止 style 属性：x, y, left, top, right, bottom, zIndex, position, css, style, color, backgroundColor, background, borderColor, scrollable，以及任何 #hex/rgb()/hsl()/javascript:。',
        'styleRecipe.brandAccent 仅限 v3 安全色盘枚举；Stack anchor 仅限 9 宫格语义锚点。',
        'components.<name>.root 隔离作用域禁止直接读取外部 state/appState/vault（须改用 \${props.*} + events + emitEvent）。',
        '嵌套预算：自定义组件最大展开深度与页面静态展开节点总数受 V3_BUDGET_LIMITS 硬上限保护；禁止在滚动容器内嵌套 scrollable。',
      ],
    ),
    ManualSection(
      id: 'v3_web_and_slots',
      title: '四、WebEmbed 运行时指令与生态贡献插槽',
      badge: 'Runtime',
      summary: '浏览器类与插件型 DeepApp 通过标准命令集、事件和命名插槽与宿主安全协作。',
      rows: [
        ManualTableRow(name: 'webCommand (11)', detail: DeepAppDevGuide.webCommands.join(', ')),
        ManualTableRow(name: 'WebEmbed 事件 (8)', detail: DeepAppDevGuide.webEmbedEvents.join(', ')),
        ManualTableRow(name: 'contributes.slots (7)', detail: DeepAppDevGuide.contributionSlots.join(', ')),
        ManualTableRow(name: 'viewerKinds (8)', detail: DeepAppDevGuide.viewerKinds.join(', ')),
        ManualTableRow(name: 'audioMediaModes (6)', detail: DeepAppDevGuide.audioMediaModes.join(', ')),
        ManualTableRow(name: 'themeLayers (3)', detail: DeepAppDevGuide.themeContributionLayers.join(', ')),
      ],
    ),
    const ManualSection(
      id: 'v3_cross_app_blocks',
      title: '五、跨规则通用小组件导出与动态引用（BlockRef provider:*）',
      badge: 'Reuse',
      summary: '通过 contributes.uiAssets 导出纯声明式小组件，其他规则运行期直接动态引用，升级自动联动、禁用自动降级。',
      rows: [
        ManualTableRow(name: '导出规范', detail: '顶层 contributes.uiAssets 仅允许纯声明式三端原生节点（禁 runFunction/BlockRef/WebEmbed/循环），单项 ≤64KiB、单包 ≤64项/256KiB'),
        ManualTableRow(name: '引用语法', detail: 'BlockRef.props.block = "provider:<appId>:<block|component>:<localId>"，支持 props.props 覆写与 style 合并'),
        ManualTableRow(name: '插槽与事件', detail: '支持 children 注入（优先按位替换 Slot 占位节点），透传 onClick/onChange/onSubmit/onSearch/onRemove/onRefresh/onLoadMore'),
        ManualTableRow(name: '安全降级', detail: '提供方未安装或被禁用时展示「外部组件未就绪: <id>」占位提示，不白屏不崩溃'),
        ManualTableRow(name: '中立示例包', detail: 'packages/deep-page-dsl/examples/ 含 toolkit-ui-blocks-hub（12 个小组件）与 3 个 v3 成型整页样本'),
      ],
    ),
    ManualSection(
      id: 'v3_example',
      title: '六、DSL v3 完整可校验示例与常见错误',
      badge: 'Runnable',
      summary: '涵盖 TopTabs、If/Repeat、Empty、隔离组件 emitEvent 与修正后的 filter/dedup/sort/slice 管道。',
      codeBlocks: [
        ManualCodeBlock(
          label: 'minimalV3FreeformApp',
          language: 'json',
          code: _pretty(DeepAppDevExamples.minimalV3FreeformApp),
        ),
      ],
      bullets: DeepAppDevExamples.commonPitfalls,
    ),
  ];
}
