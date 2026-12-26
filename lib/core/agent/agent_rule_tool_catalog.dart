part of 'agent_models.dart';

class AgentRuleToolCatalog {
  static const _base = <AgentToolDescriptor>[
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
          'rule': {
            'type': 'object',
            'description': '待校验的规则 JSON 对象（海阔或 kind="DeepApp"）'
          },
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
          'rule': {
            'type': 'object',
            'description': '待试跑的规则草稿 JSON（可选，缺省时按 title/id 加载）'
          },
          'title': {'type': 'string', 'description': '可选：要加载调试的已保存规则标题'},
          'id': {'type': 'string', 'description': '可选：要加载调试的已保存规则 ID'},
          'entry': {
            'type': 'string',
            'enum': ['home', 'search', 'detail', 'page'],
            'description': '海阔规则试跑入口类型，默认 home',
          },
          'keyword': {
            'type': 'string',
            'description': '海阔 entry=search 时的测试搜索关键词'
          },
          'targetUrl': {'type': 'string', 'description': '海阔可选：覆盖默认 URL'},
          'pagePath': {
            'type': 'string',
            'description': '海阔 entry=page 时的子页面 path'
          },
          'page': {'type': 'integer', 'description': '海阔分页页码（fypage），默认 1'},
          'pipeline': {
            'type': 'string',
            'description': '墨海原生 DeepApp 要试跑的管道名称（如 fetchHome / search）'
          },
          'state': {
            'type': 'object',
            'description': 'DeepApp 管道试跑 state 上下文参数'
          },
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
      description:
          '查询客户端支持的 col_type、Hiker API、DeepPage DSL (v1/v2/v3) 组件/算子及完整可运行中立示例手册',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'topic': {
            'type': 'string',
            'enum': [
              'all',
              'fields',
              'col_type',
              'api',
              'deep_app',
              'examples',
              'host_capabilities',
              'ui_kit',
              'ui_assets'
            ],
            'description':
                '开发指南主题过滤，默认 all；传 examples / host_capabilities / ui_kit 获取完整示例与能力字典',
          },
          'version': {
            'type': 'string',
            'enum': ['all', 'v1', 'v2', 'v3'],
            'description': 'DeepPage DSL 协议版本过滤（v1 经典兼容 / v2 强契约多页 / v3 自由编排与声明式算子 / all）',
          },
        },
      },
    ),
    AgentToolDescriptor(
      name: 'generate_deep_app',
      description:
          '按 DeepPage DSL 协议版本（v1 / v2 / v3）生成合规白盒 DeepApp 规则草稿，或将海阔规则按目标版本转译为 DeepApp',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'version': {
            'type': 'string',
            'enum': ['v1', 'v2', 'v3'],
            'description': '目标 DSL 协议版本（v1 / v2 / v3），默认 v2'
          },
          'mode': {
            'type': 'string',
            'enum': ['json', 'html', 'bento', 'blank', 'top-tabs', 'bottom-nav', 'blank-workbench'],
            'description': '生成骨架模式（含 v3 的 top-tabs / bottom-nav / blank-workbench），默认 json'
          },
          'title': {'type': 'string', 'description': '应用名称'},
          'url': {'type': 'string', 'description': '目标接口或网页地址'},
          'listPath': {
            'type': 'string',
            'description': 'JSON 列表字段路径（如 list / data.items）'
          },
          'itemSelector': {'type': 'string', 'description': 'HTML 列表选择器'},
          'styleRecipe': {
            'type': 'string',
            'description':
                '风格配方（editorial / cinema / bento / glass-minimal / compact-geek / gallery）'
          },
          'hikerRule': {'type': 'object', 'description': '可选：待转译的海阔规则 JSON'},
          'save': {'type': 'boolean', 'description': '是否同时校验并保存入库（默认 false）'},
        },
      },
    ),
    AgentToolDescriptor(
      name: 'list_host_capabilities',
      description:
          '查询墨海通用组件积木（海报/列表/详情/分类/表单）、宿主基本能力函数（海阔 JS API 与 DeepPage 原语）及本机已安装的生态角色服务提供方',
      category: AgentToolCategory.query,
      inputSchema: {
        'type': 'object',
        'properties': {
          'category': {
            'type': 'string',
            'enum': [
              'all',
              'ui',
              'hiker_api',
              'dsl_primitive',
              'role_provider'
            ],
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
        'anyOf': [
          {
            'required': ['rule']
          },
          {
            'required': ['targetRuleId', 'expectedContentHash', 'ops']
          },
          {
            'required': ['receiptOnly', 'idempotencyKey'],
            'properties': {
              'receiptOnly': {'const': true}
            }
          },
        ],
        'properties': {
          'rule': {
            'type': 'object',
            'description': '完整海阔规则或 DeepPage DSL v1 (kind="DeepApp") JSON'
          },
          'group': {'type': 'string', 'description': '可选：归属规则分组名'},
          'strictWarnings': {
            'type': 'boolean',
            'description': '是否将软告警视为阻断（默认 false）'
          },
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
          'rule': {
            'type': 'object',
            'description': '待预览的 DeepPage DSL v1 JSON（可选，缺省按 title/id 加载）'
          },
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
          'maxLength': {
            'type': 'integer',
            'description': '可选：返回 DOM 文本最大字符数，默认 12000'
          },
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
          'pagePath': {
            'type': 'string',
            'description': 'entry=page 时的子页面 path'
          },
          'targetUrl': {'type': 'string', 'description': '可选：覆盖测试 URL'},
          'keyword': {'type': 'string', 'description': 'entry=search 时的测试关键词'},
          'page': {'type': 'integer', 'description': '分页页码，默认 1'},
        },
      },
    ),
  ];

  static const _string = {'type': 'string'};
  static const _object = {'type': 'object'};
  static const _patchOpItem = {
    'type': 'object',
    'required': ['op', 'path'],
    'properties': {
      'op': {
        'type': 'string',
        'enum': ['add', 'replace', 'remove', 'test']
      },
      'path': {'type': 'string', 'description': 'RFC 6901 JSON Pointer，如 /find_rule'},
      'value': {'description': 'add/replace/test 操作的新值或预期值'},
    },
  };
  static const _assertionsSchema = {
    'type': 'object',
    'properties': {
      'minItems': {'type': 'integer', 'minimum': 0, 'description': '最小返回条目数'},
      'requiredFields': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': '每条结果必须非空的字段路径列表（支持点号或 JSON Pointer）'
      },
      'allowedUrlSchemes': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': '允许的 url 协议头列表，如 ["http","https"]'
      },
      'contains': {
        'type': 'object',
        'required': ['field', 'value'],
        'properties': {
          'field': {'type': 'string'},
          'value': {},
        },
        'description': '至少一条结果的 field 等于 value'
      },
      'distinctFromCase': {'type': 'string', 'description': '与先前用例 ID 的翻页结果做去重对比'},
      'identityField': {'type': 'string', 'description': '翻页去重对比使用的唯一身份字段名'},
    },
  };
  static const _caseItem = {
    'type': 'object',
    'properties': {
      'id': {'type': 'string', 'description': '唯一用例标识（兼容 caseId）'},
      'entry': {
        'type': 'string',
        'enum': ['home', 'search', 'detail', 'page']
      },
      'keyword': _string,
      'targetUrl': _string,
      'pagePath': _string,
      'page': {'type': 'integer', 'minimum': 1},
      'pipeline': _string,
      'state': _object,
      'env': _object,
      'params': _object,
      'timeoutMs': {'type': 'integer', 'minimum': 2000, 'maximum': 60000},
      'assertions': _assertionsSchema,
    },
  };
  static const _save = {
    'intent': {
      'type': 'string',
      'enum': ['create', 'update']
    },
    'targetRuleId': _string,
    'expectedContentHash': _string,
    'idempotencyKey': _string,
    'runId': _string,
  };
  static Map<String, dynamic> _extras(String name) {
    switch (name) {
      case 'list_host_capabilities':
        return {
          'assetId': _string,
          'assetKind': {
            'type': 'string',
            'enum': ['component', 'block', 'icon', 'recipe']
          },
          'dslVersion': {
            'type': 'string',
            'enum': ['v1', 'v2', 'v3']
          },
          'platform': {
            'type': 'string',
            'enum': ['web', 'electron', 'flutter-windows', 'android']
          },
          'inputMode': {
            'type': 'string',
            'enum': ['pointer', 'keyboard', 'remote']
          },
          'verifiedOnly': {'type': 'boolean'},
          'cursor': _string,
          'limit': {'type': 'integer', 'minimum': 1, 'maximum': 50},
        };
      case 'test_rule_draft':
        return {
          'timeoutMs': {'type': 'integer', 'minimum': 2000, 'maximum': 60000},
          'route': _object,
          'totalTimeoutMs': {
            'type': 'integer',
            'minimum': 2000,
            'maximum': 120000
          },
          'requestId': _string,
          'cases': {
            'type': 'array',
            'minItems': 1,
            'maxItems': 8,
            'items': _caseItem
          },
          'assertions': _assertionsSchema,
        };
      case 'get_rule_debug_logs':
        return {
          'runId': _string,
          'requestId': _string,
          'cursor': {'type': 'integer', 'minimum': 0}
        };
      case 'save_rule':
        return {
          ..._save,
          'ops': {
            'type': 'array',
            'minItems': 1,
            'maxItems': 64,
            'items': _patchOpItem,
            'description': '可选：未传 rule 时在 targetRuleId + expectedContentHash 基线上直接应用的 JSON Pointer 增量补丁'
          },
          'receiptOnly': {'type': 'boolean'}
        };
      case 'generate_deep_app':
        return {..._save, 'group': _string};
      case 'preview_rule_draft':
      case 'preview_deep_app':
        return {'requestId': _string};
      default:
        return {};
    }
  }

  static final List<AgentToolDescriptor> tools = [
    for (final d in _base)
      AgentToolDescriptor(
        name: d.name,
        description:
            d.description.replaceAll('DeepPage DSL v1', 'DeepPage DSL v1/v2/v3'),
        category: d.category,
        inputSchema: {
          ...d.inputSchema,
          'properties': {
            ...d.inputSchema['properties'] as Map<String, dynamic>,
            ..._extras(d.name),
            if (d.name == 'list_host_capabilities')
              'category': {
                'type': 'string',
                'enum': [
                  'all',
                  'ui',
                  'hiker_api',
                  'dsl_primitive',
                  'role_provider',
                  'authoring',
                  'ui_assets',
                  'external_ui_blocks',
                  'oss_widgets'
                ]
              },
          }
        },
      ),
    const AgentToolDescriptor(
        name: 'patch_rule_draft',
        description: '按内容基线与 JSON Pointer 原子修订草稿，不写规则库',
        category: AgentToolCategory.query,
        inputSchema: {
          'type': 'object',
          'properties': {
            'rule': _object,
            'baseContentHash': _string,
            'ops': {
              'type': 'array',
              'minItems': 1,
              'maxItems': 64,
              'items': _patchOpItem
            }
          },
          'required': ['rule', 'baseContentHash', 'ops']
        }),
  ];
}
