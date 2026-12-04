/// 外部调用通道交互模式
enum AgentChannelMode {
  /// MCP / Android AppFunctions / iOS App Intents：遇歧义返回 candidates 供 AI 决策
  interactive,

  /// DeepLink / 系统快捷方式 / 语音直达：遇歧义选最优匹配并弹出轻提示
  direct,
}

/// 统一执行状态码
enum AgentResultStatus {
  ok,
  ambiguous,
  queued,
  error,
}

/// 标准错误码定义
class AgentErrorCode {
  static const String invalidArgs = 'INVALID_ARGS';
  static const String unknownTool = 'UNKNOWN_TOOL';
  static const String notFound = 'NOT_FOUND';
  static const String needMediaContext = 'NEED_MEDIA_CONTEXT';
  static const String cannotGoBack = 'CANNOT_GO_BACK';
  static const String cannotScroll = 'CANNOT_SCROLL';
  static const String unauthorized = 'UNAUTHORIZED';
  static const String executionFailed = 'EXECUTION_FAILED';
}

/// 工具分类（只读无头查询 vs UI 导航及操控）
enum AgentToolCategory {
  query,
  action,
}

/// 标准 MCP / AppFunctions 工具描述符
class AgentToolDescriptor {
  final String name;
  final String description;
  final AgentToolCategory category;
  final Map<String, dynamic> inputSchema;

  const AgentToolDescriptor({
    required this.name,
    required this.description,
    required this.category,
    required this.inputSchema,
  });

  Map<String, dynamic> toMcpJson() => {
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
      };
}

/// 统一动作调用请求
class AgentInvocation {
  final String tool;
  final Map<String, dynamic> args;
  final AgentChannelMode channelMode;

  const AgentInvocation({
    required this.tool,
    this.args = const {},
    this.channelMode = AgentChannelMode.interactive,
  });

  factory AgentInvocation.fromJson(Map<String, dynamic> json) {
    final modeStr = json['channelMode']?.toString() ?? 'interactive';
    final rawArgs = json['args'] ?? json['arguments'];
    return AgentInvocation(
      tool: (json['tool'] ?? json['name'] ?? '').toString().trim(),
      args: rawArgs is Map ? Map<String, dynamic>.from(rawArgs) : const {},
      channelMode: modeStr == 'direct' ? AgentChannelMode.direct : AgentChannelMode.interactive,
    );
  }
}

/// 统一动作响应信封
class AgentResult {
  final AgentResultStatus status;
  final String? errorCode;
  final String? message;
  final dynamic data;
  final List<Map<String, dynamic>>? candidates;

  const AgentResult._({
    required this.status,
    this.errorCode,
    this.message,
    this.data,
    this.candidates,
  });

  factory AgentResult.ok({dynamic data, String? message}) => AgentResult._(
        status: AgentResultStatus.ok,
        data: data,
        message: message,
      );

  factory AgentResult.queued({String? message}) => AgentResult._(
        status: AgentResultStatus.queued,
        message: message ?? '指令已入队，等待首帧就绪后自动执行',
      );

  factory AgentResult.ambiguous({
    required List<Map<String, dynamic>> candidates,
    String? message,
  }) =>
      AgentResult._(
        status: AgentResultStatus.ambiguous,
        candidates: candidates,
        message: message ?? '匹配到多个候选目标，请进一步确认',
      );

  factory AgentResult.error(String code, String message, {dynamic data}) => AgentResult._(
        status: AgentResultStatus.error,
        errorCode: code,
        message: message,
        data: data,
      );

  bool get isOk => status == AgentResultStatus.ok;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'status': status.name.toUpperCase(),
    };
    if (errorCode != null) map['errorCode'] = errorCode;
    if (message != null) map['message'] = message;
    if (data != null) map['data'] = data;
    if (candidates != null) map['candidates'] = candidates;
    return map;
  }
}

/// 内置标准工具 Schema 目录（5 个无头查询 + 7 个 UI 操控）
class AgentToolCatalog {
  static const List<AgentToolDescriptor> tools = [
    AgentToolDescriptor(
      name: 'get_app_context',
      description: '读取客户端当前页面路由、活跃小程序、当前剧集与播放状态（只读无头）',
      category: AgentToolCategory.query,
      inputSchema: {'type': 'object', 'properties': {}},
    ),
    AgentToolDescriptor(
      name: 'list_rules',
      description: '动态查询本地已导入的小程序规则列表（支持关键词与分组过滤）',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': '按名称模糊过滤'},
          'group': {'type': 'string', 'description': '按分组过滤'},
          'limit': {'type': 'integer', 'description': '最大返回条数'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'search_media',
      description: '在后台无头执行多源聚合搜索并返回结构化结果列表',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'required': ['keyword'],
        'properties': {
          'keyword': {'type': 'string', 'description': '搜索关键词'},
          'ruleTitle': {'type': 'string', 'description': '可选限定小程序名称'},
          'limit': {'type': 'integer', 'description': '最大返回条数'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'list_history',
      description: '查询本地播放足迹历史列表',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': '按剧名模糊过滤'},
          'limit': {'type': 'integer', 'description': '最大返回条数'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'list_favorites',
      description: '查询本地收藏夹列表',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': '按标题模糊过滤'},
          'limit': {'type': 'integer', 'description': '最大返回条数'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'open_search',
      description: '打开搜索页并自动发起搜索',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['keyword'],
        'properties': {
          'keyword': {'type': 'string', 'description': '搜索关键词'},
          'ruleTitle': {'type': 'string', 'description': '可选指定小程序名称'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'switch_rule',
      description: '切换到指定名称的小程序规则首页',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['name'],
        'properties': {
          'name': {'type': 'string', 'description': '小程序名称或简称'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'scroll_view',
      description: '滚动当前活跃页面（上滑、下滑、置顶、置底或翻页）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['direction'],
        'properties': {
          'direction': {'type': 'string', 'enum': ['up', 'down', 'top', 'bottom']},
          'ratio': {'type': 'number', 'description': '相对视口滚动比例，默认 0.8'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'navigate',
      description: '执行页面返回上一级或回到首页',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['action'],
        'properties': {
          'action': {'type': 'string', 'enum': ['back', 'home']},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'play_episode',
      description: '播放指定剧集（支持第N集、第五集、next、prev、latest、大结局）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['ep'],
        'properties': {
          'ep': {'type': 'string', 'description': '集数或相对偏移'},
          'detailUrl': {'type': 'string', 'description': '可选目标详情地址'},
          'ruleTitle': {'type': 'string', 'description': '可选所属小程序名'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'toggle_favorite',
      description: '收藏或取消收藏当前正在浏览/播放的内容',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'mode': {'type': 'string', 'enum': ['add', 'remove', 'toggle']},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'resume_history',
      description: '从播放足迹中恢复并断点续播最近或指定剧集',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': '可选剧名'},
          'ruleTitle': {'type': 'string', 'description': '可选小程序名'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'get_rule',
      description: '读取指定小程序规则的完整 JSON 定义与 pages 子页面列表',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'id': {'type': 'string', 'description': '规则 ID（与 title 二选一）'},
          'title': {'type': 'string', 'description': '规则标题（支持精确与模糊匹配）'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'validate_rule',
      description: '对规则 JSON 或已安装规则执行静态校验（自动兼容海阔 JS 与墨海原生 DeepPage DSL v1）',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'rule': {'type': 'object', 'description': '待校验的规则 JSON 对象（海阔或 kind="DeepApp"）'},
          'title': {'type': 'string', 'description': '未传 rule 时可按标题读取库内规则校验'},
          'id': {'type': 'string', 'description': '未传 rule 时可按 ID 读取库内规则校验'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'test_rule_draft',
      description: '在不修改数据库的前提下试跑草稿规则（支持海阔沙箱入口或 DeepApp 指定数据管道）',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'rule': {'type': 'object', 'description': '待试跑的规则草稿 JSON（可选，缺省时按 title/id 加载）'},
          'title': {'type': 'string', 'description': '可选：要加载调试的已保存规则标题'},
          'id': {'type': 'string', 'description': '可选：要加载调试的已保存规则 ID'},
          'entry': {
            'type': 'string',
            'enum': ['home', 'search', 'detail', 'page'],
            'description': '海阔规则试跑入口类型，默认 home',
          },
          'keyword': {'type': 'string', 'description': '海阔 entry=search 时的测试搜索关键词'},
          'targetUrl': {'type': 'string', 'description': '海阔可选：覆盖默认 URL'},
          'pagePath': {'type': 'string', 'description': '海阔 entry=page 时的子页面 path'},
          'page': {'type': 'integer', 'description': '海阔分页页码（fypage），默认 1'},
          'pipeline': {'type': 'string', 'description': '墨海原生 DeepApp 要试跑的管道名称（如 fetchHome / search）'},
          'state': {'type': 'object', 'description': 'DeepApp 管道试跑 state 上下文参数'},
          'env': {'type': 'object', 'description': 'DeepApp 管道试跑 env 环境变量'},
          'params': {'type': 'object', 'description': 'DeepApp 管道试跑 params 参数'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'get_rule_debug_logs',
      description: '读取客户端 HikerDebugConsole 规则运行时调试控制台近期日志',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'ruleTitle': {'type': 'string', 'description': '可选：按规则名过滤日志'},
          'limit': {'type': 'integer', 'description': '返回条数上限（默认 50，最大 200）'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'get_rule_dev_guide',
      description: '查询客户端支持的 col_type、Hiker API、DeepPage DSL v1 组件/算子及完整可运行中立示例手册',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'topic': {
            'type': 'string',
            'enum': ['all', 'fields', 'col_type', 'api', 'deep_app', 'examples', 'host_capabilities', 'ui_kit'],
            'description': '开发指南主题过滤，默认 all；传 examples / host_capabilities / ui_kit 获取完整示例与能力字典',
          },
        },
      },
    ),
    AgentToolDescriptor(
      name: 'list_host_capabilities',
      description: '查询墨海通用组件积木（海报/列表/详情/分类/表单）、宿主基本能力函数（海阔 JS API 与 DeepPage 原语）及本机已安装的生态角色服务提供方',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'category': {
            'type': 'string',
            'enum': ['all', 'ui', 'hiker_api', 'dsl_primitive', 'role_provider'],
            'description': '按能力类别过滤，默认 all',
          },
          'query': {'type': 'string', 'description': '可选关键词过滤'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'save_rule',
      description: '校验并规范化海阔或墨海原生 DeepApp 规则后保存入库并通知客户端刷新',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'required': ['rule'],
        'properties': {
          'rule': {'type': 'object', 'description': '完整海阔规则或 DeepPage DSL v1 (kind="DeepApp") JSON'},
          'group': {'type': 'string', 'description': '可选：归属规则分组名'},
          'strictWarnings': {'type': 'boolean', 'description': '是否将软告警视为阻断（默认 false）'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'open_rule_editor',
      description: '打开客户端规则编辑器（海阔规则直接进入编辑；DeepApp 弹出 DeepCloud 引导面板）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': '可选：要编辑的规则标题'},
          'id': {'type': 'string', 'description': '可选：要编辑的规则 ID'},
          'createNew': {'type': 'boolean', 'description': '是否强制打开空白新建编辑器'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'preview_deep_app',
      description: '将墨海原生 DeepApp 草稿或已安装规则推送至客户端真机沙箱热预览页（零写库污染）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'rule': {'type': 'object', 'description': '待预览的 DeepPage DSL v1 JSON（可选，缺省按 title/id 加载）'},
          'title': {'type': 'string', 'description': '可选：已安装的 DeepApp 标题'},
          'id': {'type': 'string', 'description': '可选：已安装的 DeepApp ID'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'inspect_target_page',
      description: '抓取目标 URL 网页并返回清洗后的精简 DOM 结构、列表候选与人机验证介入提示（零内置站点）',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'required': ['url'],
        'properties': {
          'url': {'type': 'string', 'description': '目标 http 或 https 页面地址'},
          'mode': {
            'type': 'string',
            'enum': ['http', 'webview'],
            'description': '抓取模式，默认 http；动态页或过盾页可传 webview',
          },
          'selector': {'type': 'string', 'description': '可选：CSS 选择器，优先提取局部子树'},
          'headers': {'type': 'object', 'description': '可选：附加 HTTP 请求头'},
          'maxLength': {'type': 'integer', 'description': '可选：返回 DOM 文本最大字符数，默认 12000'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'preview_rule_draft',
      description: '校验海阔规则草稿并推送至客户端内存预览总线，触发小窗原地热更新（不写库）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'rule': {'type': 'object', 'description': '待预览的海阔规则 JSON 草稿'},
          'title': {'type': 'string', 'description': '未传 rule 时按规则标题加载'},
          'id': {'type': 'string', 'description': '未传 rule 时按规则 ID 加载'},
          'entry': {
            'type': 'string',
            'enum': ['home', 'search', 'detail', 'page'],
            'description': '预览入口类型，默认 home',
          },
          'pagePath': {'type': 'string', 'description': 'entry=page 时的子页面 path'},
          'targetUrl': {'type': 'string', 'description': '可选：覆盖测试 URL'},
          'keyword': {'type': 'string', 'description': 'entry=search 时的测试关键词'},
          'page': {'type': 'integer', 'description': '分页页码，默认 1'},
        },
      },
    ),
  ];

  static AgentToolDescriptor? findByName(String name) {
    for (final tool in tools) {
      if (tool.name == name) return tool;
    }
    return null;
  }
}
