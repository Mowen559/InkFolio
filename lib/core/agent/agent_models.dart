part 'agent_rule_tool_catalog.dart';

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
  static final List<AgentToolDescriptor> tools = [
    const AgentToolDescriptor(
      name: 'get_app_context',
      description: '读取客户端当前页面路由、活跃小程序、当前剧集、播放状态及错误日志路径元数据（只读无头）',
      category: AgentToolCategory.query,
      inputSchema: {'type': 'object', 'properties': {}},
    ),
    const AgentToolDescriptor(
      name: 'get_error_logs',
      description: '读取客户端磁盘错误日志目录路径与近期错误日志切片（只读、已脱敏），用于排查 FlutterError、播放器及未捕获异常',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'date': {'type': 'string', 'description': '可选日期 (YYYY-MM-DD)，默认当天'},
          'tailLines': {'type': 'integer', 'minimum': 1, 'maximum': 500, 'description': '返回尾部行数，默认 100，最大 500'},
          'keyword': {'type': 'string', 'description': '可选关键字过滤（不区分大小写）'},
        },
      },
    ),
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
      name: 'scroll_view',
      description: '滚动当前活跃页面（上滑、下滑、置顶、置底或翻页）',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['direction'],
        'properties': {
          'direction': {
            'type': 'string',
            'enum': ['up', 'down', 'top', 'bottom']
          },
          'ratio': {'type': 'number', 'description': '相对视口滚动比例，默认 0.8'},
        },
      },
    ),
    const AgentToolDescriptor(
      name: 'navigate',
      description: '执行页面返回上一级或回到首页',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'required': ['action'],
        'properties': {
          'action': {
            'type': 'string',
            'enum': ['back', 'home']
          },
        },
      },
    ),
    const AgentToolDescriptor(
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
    const AgentToolDescriptor(
      name: 'toggle_favorite',
      description: '收藏或取消收藏当前正在浏览/播放的内容',
      category: AgentToolCategory.action,
      inputSchema: {
        'type': 'object',
        'properties': {
          'mode': {
            'type': 'string',
            'enum': ['add', 'remove', 'toggle']
          },
        },
      },
    ),
    const AgentToolDescriptor(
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
    ...AgentRuleToolCatalog.tools,
  ];

  static AgentToolDescriptor? findByName(String name) {
    for (final tool in tools) {
      if (tool.name == name) return tool;
    }
    return null;
  }
}
