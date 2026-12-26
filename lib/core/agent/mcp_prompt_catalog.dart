/// 端侧 MCP 协议级导航说明、标准 Prompts 模板与端内一键指令卡唯一事实源
class McpPromptCatalog {
  McpPromptCatalog._();

  static const String serverInstructions = '''
DeepCloud Client Local MCP (rule-authoring-v1 / ui-assets-v1).
1. 三轨 UI 选型：
   - 轨道 A（声明式积木）：DeepPage DSL v3 + BlockRef("provider:*")，适合跨端/TV 焦点/跨规则复用；
   - 轨道 B（开源库构建期直通）：oss:<lib>:<Widget>（shadcn/forui/fluent/cupertino，清单驱动代码生成，原厂主题隔离）；
   - 轨道 C（WebBundle 零代理直驱）：静态前端包（含 player.background 背景皮肤）+ packages/mohai-web-bridge/ 薄桥原语（含 onSnapshot 实时歌词推送），适合任意 React/Vue/Tailwind/shadcn Web 生态。
   注：DeepPageRenderer 已冻结新增手写重型 UI 代理；能力底座须声明 capabilityBase/roles（含 browser-provider）。
2. 先查能力再写代码：先调用 list_host_capabilities(category="ui_assets" | "external_ui_blocks" | "oss_widgets" | "authoring") 或读取 resources (deepcloud://docs/deep-app-dsl-quickstart、ui-components-kit、ui-asset-catalog)。
3. 标准 5 步闭环：inspect_target_page -> generate_deep_app / patch_rule_draft -> validate_rule -> test_rule_draft -> preview_rule_draft / preview_deep_app -> save_rule。
4. 预览与保存：preview_* 若返回 stages.preview.status="blocked" 或 "running"，请按响应内的 ackPoll 调用 get_rule_debug_logs(runId=...) 轮询真实首帧渲染 ACK；更新既有规则必须先 get_rule 携带 targetRuleId + expectedContentHash 与 idempotencyKey。
5. 故障排查：运行报错优先调用 get_error_logs 与 get_rule_debug_logs。
6. 严格遵守零内置业务代码原则，所有示例仅使用 https://example.invalid 占位地址。
''';

  static const List<Map<String, dynamic>> descriptors = [
    {
      'name': 'create_deep_app_v3',
      'description': '按 5 步闭环从零创建并校验一个 DeepPage DSL v3 应用',
      'arguments': [
        {'name': 'title', 'description': '应用名称', 'required': false},
        {'name': 'goal', 'description': '应用核心功能说明', 'required': false},
      ],
    },
    {
      'name': 'compose_cross_app_blocks',
      'description': '查询已安装的跨规则声明式小组件并用 BlockRef(provider:*) 组合新页面',
      'arguments': [
        {'name': 'providerId', 'description': '可选提供方包 ID（如 toolkit-ui-blocks-hub）', 'required': false},
        {'name': 'pageGoal', 'description': '目标页面场景描述', 'required': false},
      ],
    },
    {
      'name': 'debug_hiker_rule',
      'description': '定位并修复既有海阔扩展规则的语法或运行时问题',
      'arguments': [
        {'name': 'ruleTitle', 'description': '目标规则标题', 'required': true},
        {'name': 'entry', 'description': '试跑入口（home/search/detail/page）', 'required': false},
      ],
    },
    {
      'name': 'diagnose_client_errors',
      'description': '读取客户端脱敏错误日志并汇总根因与修复建议',
      'arguments': [
        {'name': 'keyword', 'description': '可选关键字过滤', 'required': false},
      ],
    },
  ];

  /// 面向人类用户在客户端 MCP 引导页展示的一键复制常用指令卡
  static const List<Map<String, String>> userQuickCards = [
    {
      'title': '新建 v3 工具应用',
      'desc': '让 AI 先查能力与组件，生成、校验、试跑并热预览一个全新 v3 页面',
      'prompt': '请先调用 list_host_capabilities(category="authoring") 和 get_rule_dev_guide(topic="deep_app", version="v3")，然后帮我创建一个名为「我的效率看板」的 DeepPage DSL v3 草稿，执行 validate_rule 与 test_rule_draft，再调用 preview_deep_app 并按 ackPoll 轮询确认渲染结果。',
    },
    {
      'title': '跨规则复用小组件',
      'desc': '自动发现客户端已安装的 provider:* 通用小组件并动态组合页面',
      'prompt': '请调用 list_host_capabilities(category="external_ui_blocks") 查看当前已安装的跨规则小组件，使用 BlockRef("provider:...")（含 props.props 覆写与 children 插槽）帮我拼装一个中立示例页，校验并热预览。',
    },
    {
      'title': '排查并修复规则',
      'desc': '读取规则源码、静态校验、沙箱试跑、查看日志后安全局部修订',
      'prompt': '请先调用 list_rules 找到目标规则，用 get_rule 读取 targetRuleId 与 contentHash，再执行 validate_rule 与 test_rule_draft，结合 get_rule_debug_logs 给出最小 patch_rule_draft 修订方案，验证通过后再让我确认保存。',
    },
    {
      'title': '分析客户端报错日志',
      'desc': '一键读取脱敏后的当日错误日志定位异常栈',
      'prompt': '请调用 get_app_context 和 get_error_logs(tailLines=100) 查看当前客户端状态与最近错误日志，总结高频异常、疑似根因与优先修复建议。',
    },
  ];

  static Map<String, dynamic>? getPrompt(String name, Map<String, dynamic> args) {
    String val(String key, String fallback) {
      final raw = args[key]?.toString().trim() ?? '';
      return raw.isEmpty ? fallback : raw;
    }

    final Map<String, dynamic>? desc = descriptors.cast<Map<String, dynamic>?>().firstWhere(
          (d) => d?['name'] == name,
          orElse: () => null,
        );
    if (desc == null) return null;

    final String text = switch (name) {
      'create_deep_app_v3' =>
        '请遵循 DeepCloud MCP 闭环新建 DeepPage DSL v3 应用「${val('title', '示例工具')}」（目标：${val('goal', '中立效率看板')}）。\n'
            '步骤：1) list_host_capabilities(category="authoring") 与 get_rule_dev_guide(topic="deep_app", version="v3")；'
            '2) generate_deep_app(version="v3", mode="blank-workbench")；'
            '3) validate_rule -> test_rule_draft -> preview_deep_app，并按 ackPoll 轮询 get_rule_debug_logs(runId=...)；'
            '4) 确认无误后带 idempotencyKey 调用 save_rule。',
      'compose_cross_app_blocks' =>
        '请先调用 list_host_capabilities(category="external_ui_blocks", query="${val('providerId', '')}") 发现已安装的跨包小组件，'
            '然后围绕目标场景「${val('pageGoal', '通用信息展示页')}」使用 BlockRef("provider:<appId>:<kind>:<localId>") 动态组合页面'
            '（优先利用 props.props 覆写与 children/Slot 插槽），执行 validate_rule 与 preview_deep_app 验证。',
      'debug_hiker_rule' =>
        '请调试规则「${val('ruleTitle', '')}」（入口：${val('entry', 'home')}）：'
            '1) get_rule 读取源码、targetRuleId 与 contentHash；'
            '2) validate_rule 与 test_rule_draft 复现问题；'
            '3) get_rule_debug_logs 查看本次 runId 日志；'
            '4) 用 patch_rule_draft 做最小修订并重跑通过，最后携带 expectedContentHash 与 idempotencyKey 调用 save_rule。',
      'diagnose_client_errors' =>
        '请调用 get_app_context 与 get_error_logs(tailLines=100, keyword="${val('keyword', '')}")，'
            '按严重度汇总客户端近期脱敏错误日志、疑似根因与可执行修复步骤。',
      _ => '',
    };
    if (text.isEmpty) return null;

    return {
      'description': desc['description'],
      'messages': [
        {
          'role': 'user',
          'content': {'type': 'text', 'text': text},
        },
      ],
    };
  }
}
