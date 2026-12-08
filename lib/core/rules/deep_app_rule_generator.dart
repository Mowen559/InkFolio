import 'deep_app_rule_validator.dart';

/// 墨海原生 DeepPage DSL (v1 / v2) 纯白盒规则生成器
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

  /// 按指定 DSL 协议版本（v1 / v2）生成合规白盒 DeepApp 规则并返回校验摘要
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
    final normVer = version.trim().toLowerCase() == 'v1' ? 'v1' : 'v2';
    var normMode = mode.trim().toLowerCase();
    if (!const {'json', 'html', 'bento', 'blank'}.contains(normMode)) {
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
      description = '由海阔规则「$effectiveTitle」按 DeepPage DSL $normVer 转译生成';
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
    final isV2 = version == 'v2';
    final isBlank = mode == 'blank';
    final isBento = mode == 'bento';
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
            if (isV2 && !isBlank)
              'pagination': const {'pipeline': 'homeList', 'assignTo': 'state.items', 'mode': 'page', 'paramKey': 'page'},
            'onClick': [
              {
                'type': 'navigate',
                'page': 'detail',
                if (isV2) 'mode': 'push',
                'params': const {'id': r'${item.id}', 'title': r'${item.title}', 'subtitle': r'${item.subtitle}'},
              },
            ],
          };

    final homePage = {
      'title': title,
      'targets': const ['desktop', 'mobile'],
      'state': {
        'page': 1,
        'keyword': '',
        'items': const [],
        if (isV2) 'error': null,
      },
      'onLoad': isBlank
          ? const []
          : [
              {
                'type': 'fetchPipeline',
                'pipeline': 'homeList',
                'assignTo': 'state.items',
                if (isV2) 'errorTo': 'state.error',
              },
            ],
      'root': {
        'id': 'root',
        'type': 'Page',
        'props': {'title': title},
        'children': [
          {
            'id': 'home-sec',
            'type': 'Section',
            'variant': 'accent-bar',
            'props': {'title': title, 'subtitle': 'DeepPage DSL $version 白盒工程'},
          },
          listNode,
        ],
      },
    };

    final detailPage = {
      'title': '条目详情',
      'targets': const ['desktop', 'mobile'],
      if (isV2)
        'paramsSchema': const {
          'required': ['id', 'title'],
          'properties': {'id': 'string', 'title': 'string'},
        },
      'root': {
        'id': 'detail-root',
        'type': 'Page',
        'children': [
          {'id': 'detail-title', 'type': 'Text', 'props': const {'text': r'${route.title}', 'size': 'lg'}},
          if (isV2)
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
      if (isV2) 'dslContract': 'v2',
      if (isV2) 'appState': const {'refreshedAt': ''},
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
                if (isV2) 'cachePolicy': 'memory',
                if (isV2) 'cacheTtlMs': 30000,
                'steps': [
                  {'op': 'http', 'url': url, 'method': 'GET'},
                  extractStep,
                ],
              },
      },
      'pages': {'home': homePage, 'detail': detailPage},
    };
  }
}
