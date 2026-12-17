import 'deep_app_rule_validator.dart';

/// 墨海原生 DeepPage DSL (v1 / v2 / v3) 纯白盒规则生成器
///
/// 严格遵守零内置第三方站点铁律：所有目标网址由调用方传入或使用中立占位符。
class DeepAppRuleGenerator {
  DeepAppRuleGenerator._();

  static String _slugifyId(String raw) {
    final lower = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final trimmed = lower.replaceAll(RegExp(r'^-+|-+$'), '');
    final base = trimmed.length > 28 ? trimmed.substring(0, 28) : trimmed;
    return base.isNotEmpty ? base : 'app-${DateTime.now().millisecondsSinceEpoch}';
  }

  /// 按指定 DSL 协议版本（v1 / v2 / v3）生成合规白盒 DeepApp 规则并返回校验摘要
  static Map<String, dynamic> generate({
    String version = 'v2',
    String mode = 'json',
    String title = '快速采集应用',
    String url = r'https://example.com/api/list?page=${state.page}',
    String listPath = 'list',
    String itemSelector = 'a',
    String recipe = 'editorial',
    Map<String, dynamic>? hikerRule,
  }) {
    final rawVer = version.trim().toLowerCase();
    final normVer = rawVer == 'v1' ? 'v1' : (rawVer == 'v3' ? 'v3' : 'v2');
    var normMode = mode.trim().toLowerCase();
    if (!const {
      'json',
      'html',
      'bento',
      'blank',
      'top-tabs',
      'bottom-nav',
      'blank-workbench',
    }.contains(normMode)) {
      normMode = 'json';
    }

    var effectiveTitle = title.trim().isNotEmpty ? title.trim() : '快速采集应用';
    var effectiveUrl = url.trim().isNotEmpty ? url.trim() : r'https://example.com/api/list?page=${state.page}';
    var author = 'DeepCloud MCP';
    var description = '按 DeepPage DSL $normVer 契约生成的白盒跨端应用';

    if (hikerRule != null) {
      final hTitle = hikerRule['title']?.toString().trim() ?? '';
      if (hTitle.isNotEmpty) effectiveTitle = hTitle;
      final hAuthor = hikerRule['author']?.toString().trim() ?? '';
      if (hAuthor.isNotEmpty) author = hAuthor;
      final rawUrl = (hikerRule['url']?.toString() ?? '').split(';').first.replaceAll(RegExp(r'##fypage', caseSensitive: false), r'${state.page}');
      if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
        effectiveUrl = rawUrl;
      }
      final findRule = hikerRule['find_rule']?.toString() ?? '';
      final isJsonLike = RegExp(r'json|api', caseSensitive: false).hasMatch(effectiveUrl) || findRule.contains('JSON.parse');
      normMode = isJsonLike ? 'json' : 'html';
      description = '由扩展规则「$effectiveTitle」按 DeepPage DSL $normVer 转译生成';
    }

    final pkg = _buildPackage(
      version: normVer,
      mode: normMode,
      title: effectiveTitle,
      url: effectiveUrl,
      listPath: listPath.trim().isNotEmpty ? listPath.trim() : 'list',
      itemSelector: itemSelector.trim().isNotEmpty ? itemSelector.trim() : 'a',
      recipe: recipe.trim().isNotEmpty ? recipe.trim() : 'editorial',
      author: author,
      description: description,
    );

    final validation = DeepAppRuleValidator.validatePackageMap(pkg);
    return {
      'ruleKind': 'deep_app',
      'dslVersion': normVer,
      'mode': normMode,
      'rule': pkg,
      'validation': validation.toJson(),
    };
  }

  static Map<String, dynamic> _buildPackage({
    required String version,
    required String mode,
    required String title,
    required String url,
    required String listPath,
    required String itemSelector,
    required String recipe,
    required String author,
    required String description,
  }) {
    final isV3 = version == 'v3';
    final isStrict = isV3 || version == 'v2';
    final isBlank = mode == 'blank' || mode == 'blank-workbench';
    final isBento = mode == 'bento';
    final isTopTabs = mode == 'top-tabs';
    final isBottomNav = mode == 'bottom-nav';
    final isWorkbench = mode == 'blank-workbench';
    final cleanListPath = listPath.replaceFirst(RegExp(r'^\$\.?'), '');

    final extractStep = mode == 'html'
        ? {
            'op': 'htmlExtract',
            'list': itemSelector,
            'fields': const {
              'id': 'a@href',
              'title': 'a@text | trim',
              'subtitle': '.desc@text | trim',
              'cover': 'img@src | resolveUrl',
              'url': 'a@href | resolveUrl',
            },
          }
        : {
            'op': 'jsonExtract',
            'root': '\$.$cleanListPath[*]',
            'fields': const {
              'id': 'id || vod_id',
              'title': 'title || vod_name | trim',
              'subtitle': 'desc || vod_remarks | trim',
              'cover': 'pic || vod_pic | resolveUrl',
              'url': 'url',
            },
          };

    final listNode = isBento
        ? {
            'id': 'bento-grid',
            'type': 'BentoBoard',
            'props': const {'columns': 2},
            'mobileFallback': {
              'id': 'mobile-list',
              'type': 'DataList',
              'variant': 'standard',
              'bind': r'${state.items}',
            },
            'children': const [
              {'id': 'bento-list', 'type': 'DataList', 'variant': 'compact', 'bind': r'${state.items}'},
            ],
          }
        : {
            'id': 'media-list',
            'type': 'DataList',
            'variant': 'standard',
            'bind': r'${state.items}',
            if (isStrict && !isBlank)
              'pagination': const {'pipeline': 'homeList', 'assignTo': 'state.items', 'mode': 'page', 'paramKey': 'page'},
            'onClick': [
              {
                'type': 'navigate',
                'page': 'detail',
                if (isStrict) 'mode': 'push',
                'params': const {'id': r'${item.id}', 'title': r'${item.title}', 'subtitle': r'${item.subtitle}'},
              },
            ],
          };

    final homeChildren = isTopTabs
        ? [
            {
              'id': 'top-tabs',
              'type': 'TopTabs',
              'props': const {
                'activeValue': r'${state.activeTab}',
                'items': [
                  {'key': 'feed', 'label': '精选内容'},
                  {'key': 'overview', 'label': '规则说明'},
                ],
              },
              'onChange': const [
                {'type': 'setState', 'patch': {'activeTab': r'${event.value}'}},
              ],
            },
            listNode,
          ]
        : isBottomNav
            ? [
                {
                  'id': 'sec-header',
                  'type': 'Section',
                  'variant': 'minimal-clean',
                  'props': {'title': title, 'subtitle': 'DSL v3 底部导航白盒模板'},
                },
                listNode,
                {
                  'id': 'bottom-nav',
                  'type': 'BottomNav',
                  'props': const {
                    'activeValue': r'${state.activeTab}',
                    'items': [
                      {'key': 'feed', 'label': '主页', 'icon': 'home'},
                      {'key': 'tools', 'label': '工具', 'icon': 'widgets'},
                    ],
                  },
                  'onChange': const [
                    {'type': 'setState', 'patch': {'activeTab': r'${event.value}'}},
                  ],
                },
              ]
            : isWorkbench
                ? [
                    {
                      'id': 'wb-bar',
                      'type': 'Row',
                      'children': [
                        {'id': 'wb-title', 'type': 'Text', 'props': {'text': title, 'size': 'lg'}},
                        {'id': 'wb-badge', 'type': 'Badge', 'props': const {'text': 'v3 工作台'}},
                      ],
                    },
                    {
                      'id': 'wb-repeat',
                      'type': 'Repeat',
                      'bind': r'${state.items}',
                      'itemTemplate': {
                        'id': 'wb-row',
                        'type': 'ListRow',
                        'props': const {'title': r'${item.title}', 'subtitle': r'${item.subtitle}', 'badge': 'v3'},
                      },
                    },
                  ]
                : [
                    {
                      'id': 'home-sec',
                      'type': 'Section',
                      'variant': 'accent-bar',
                      'props': {'title': title, 'subtitle': 'DeepPage DSL $version 白盒工程'},
                    },
                    listNode,
                  ];

    final homePage = {
      'title': title,
      'targets': const ['desktop', 'mobile'],
      'state': {
        'page': 1,
        'keyword': '',
        'activeTab': 'feed',
        'items': const [],
        if (isStrict) 'error': null,
      },
      'onLoad': isBlank
          ? const []
          : [
              {
                'type': 'fetchPipeline',
                'pipeline': 'homeList',
                'assignTo': 'state.items',
                if (isStrict) 'errorTo': 'state.error',
              },
            ],
      'root': {
        'id': 'root',
        'type': 'Page',
        'props': {'title': title},
        'children': homeChildren,
      },
    };

    final detailPage = {
      'title': '条目详情',
      'targets': const ['desktop', 'mobile'],
      if (isStrict)
        'paramsSchema': const {
          'required': ['id', 'title'],
          'properties': {'id': 'string', 'title': 'string'},
        },
      'root': {
        'id': 'detail-root',
        'type': 'Page',
        'children': [
          {'id': 'detail-title', 'type': 'Text', 'props': const {'text': r'${route.title}', 'size': 'lg'}},
          if (isStrict)
            {
              'id': 'back-btn',
              'type': 'ActionButton',
              'variant': 'outline',
              'props': const {'label': '返回列表'},
              'onClick': const [
                {'type': 'navigateBack', 'delta': 1, 'result': {'lastViewedId': r'${route.id}'}},
              ],
            },
        ],
      },
    };

    return {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      if (isV3) 'dslContract': 'v3' else if (isStrict) 'dslContract': 'v2',
      if (isStrict) 'appState': const {'refreshedAt': ''},
      'app': {
        'id': _slugifyId(title),
        'name': title,
        'version': 1,
        'entryPage': 'home',
        'author': author,
        'description': description,
      },
      'entryPage': 'home',
      'styleRecipe': {'preset': recipe},
      'pipelines': {
        'homeList': isBlank
            ? const {
                'steps': [
                  {'op': 'hostQuery', 'target': 'static', 'data': []},
                ],
              }
            : {
                if (isStrict) 'cachePolicy': 'memory',
                if (isStrict) 'cacheTtlMs': 30000,
                'steps': [
                  {'op': 'http', 'url': url, 'method': 'GET'},
                  extractStep,
                  if (isV3) const {'op': 'dedup', 'by': 'id'},
                ],
              },
      },
      'pages': {'home': homePage, 'detail': detailPage},
    };
  }
}
