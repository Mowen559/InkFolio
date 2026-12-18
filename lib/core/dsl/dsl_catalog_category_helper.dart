import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../toolkits/dsl_hiker_catalog_normalizer.dart';
import '../util/hiker_url_resolver.dart';
import 'dsl_isolate_executor.dart';

typedef HikerHomeItemsFetcher = Future<List<RuleItem>> Function(
  HikerRule rule,
  String rawUrl,
);

typedef DeepAppPipelineFetcher = Future<dynamic> Function(
  DeepAppPackage pkg,
  String pipelineName,
  Map<String, dynamic> input,
);

class _HikerHomeProbeEntry {
  _HikerHomeProbeEntry({
    required this.epoch,
    required this.rawUrl,
    required this.cachedAt,
    required this.itemsFuture,
  });

  final int epoch;
  final String rawUrl;
  final DateTime cachedAt;
  final Future<List<RuleItem>> itemsFuture;
}

/// 动态目录分类提取与 Hiker 动态分类列表目标解析辅助（从 DslMediaCatalogBridge 拆出）
class DslCatalogCategoryHelper {
  DslCatalogCategoryHelper._();

  static final Map<String, _HikerHomeProbeEntry> _homeProbeCache = {};
  static const Duration _homeProbeTtl = Duration(seconds: 20);
  static const int _maxHomeProbeEntries = 6;

  static final RegExp _stateRefRegex = RegExp(r'^\$\{state\.([a-zA-Z0-9_]+)\}$');
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _hikerRichMarkerRegex = RegExp(r'(?:‘‘|’’|““|””)');

  static const Set<String> _placeholderLabels = {
    '全部',
    '全部频道',
    '全部影视',
    '全部内容',
    'all',
  };

  static const Set<String> _ignoredNavLabels = {
    ..._placeholderLabels,
    '搜索',
    '搜片',
    '历史',
    '播放历史',
    '收藏',
    '我的收藏',
    '设置',
    '系统设置',
    '下载',
    '离线缓存',
    '投屏',
    '切换',
    '换源',
    '切换源',
    '登录',
    '留言',
    '求片',
    '规则',
    '关于',
  };

  static const Set<ArticleColType> _primaryButtonColTypes = {
    ArticleColType.scrollButton,
    ArticleColType.flexButton,
  };

  static const Set<ArticleColType> _leadingButtonColTypes = {
    ArticleColType.text2,
    ArticleColType.text3,
    ArticleColType.text4,
    ArticleColType.text5,
    ArticleColType.icon3Small,
    ArticleColType.icon4Small,
    ArticleColType.icon4Round,
    ArticleColType.icon4RoundSmall,
    ArticleColType.icon5,
  };

  static const Set<ArticleColType> _mediaBoundaryColTypes = {
    ArticleColType.movie1,
    ArticleColType.movie2,
    ArticleColType.movie3,
    ArticleColType.movie1LeftPic,
    ArticleColType.movie1VerticalPic,
    ArticleColType.movie1VerticalPicBlur,
    ArticleColType.movie3Marquee,
    ArticleColType.cardPic1,
    ArticleColType.cardPic2,
    ArticleColType.cardPic3,
    ArticleColType.cardPic3Center,
    ArticleColType.cardPic22,
    ArticleColType.cardPic22Left,
    ArticleColType.pic1,
    ArticleColType.pic2,
    ArticleColType.pic3,
    ArticleColType.pic1Full,
    ArticleColType.pic1Center,
    ArticleColType.pic1Card,
    ArticleColType.pic2Card,
    ArticleColType.pic3Square,
    ArticleColType.bannerCarousel,
  };

  /// 为 DeepApp 提取分类：优先尝试 FilterBar 静态/状态绑定选项，否则尝试 fetchCategories 等管道
  static Future<List<Map<String, dynamic>>> extractDynamicDeepAppCategories(
    DeepAppPackage pkg,
    Dio dio, {
    CancelToken? cancelToken,
    DeepAppPipelineFetcher? pipelineFetcher,
  }) async {
    final entryPage = pkg.mobilePages[pkg.entryPage];
    final baseState = entryPage?.state ?? const <String, dynamic>{};

    final filterOpts = extractFilterOptions(entryPage?.root, state: baseState);
    if (hasMeaningfulCategories(filterOpts)) return filterOpts;

    for (final pipeName in const ['fetchCategories', 'getCategories', 'categories']) {
      if (!pkg.pipelines.containsKey(pipeName)) continue;
      try {
        final rawData = pipelineFetcher != null
            ? await pipelineFetcher(pkg, pipeName, {
                'state': baseState,
                'route': const <String, dynamic>{},
              })
            : (await DslIsolateExecutor(dio: dio).execute(
                pkg,
                pipeName,
                {
                  'state': baseState,
                  'route': const <String, dynamic>{},
                },
                cancelToken: cancelToken,
              ))
                .data;
        final normalized = _normalizeCategoryPayload(rawData);
        if (hasMeaningfulCategories(normalized)) return normalized;
      } catch (_) {}
    }

    for (final key in const ['categories', 'categoryOptions']) {
      final stateList = _normalizeCategoryPayload(baseState[key]);
      if (hasMeaningfulCategories(stateList)) return stateList;
    }

    if (filterOpts.isNotEmpty) return filterOpts;
    return const [
      {'label': '全部', 'value': ''},
    ];
  }

  /// 提取 FilterBar 中的 literal List 或 `${state.<key>}` 绑定分类
  static List<Map<String, dynamic>> extractFilterOptions(
    DeepNodeDefinition? node, {
    Map<String, dynamic> state = const <String, dynamic>{},
  }) {
    if (node == null) return const [];
    if (node.type == 'FilterBar') {
      final rawOpts = node.props['options'];
      if (rawOpts is List) {
        final list = _normalizeCategoryPayload(rawOpts);
        if (list.isNotEmpty) return list;
      } else if (rawOpts is String) {
        final match = _stateRefRegex.firstMatch(rawOpts.trim());
        if (match != null) {
          final resolved = state[match.group(1)!];
          final list = _normalizeCategoryPayload(resolved);
          if (list.isNotEmpty) return list;
        }
      }
    }
    for (final c in node.children) {
      final found = extractFilterOptions(c, state: state);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  /// 为 HikerRule 提取分类：静态 className/classUrl 缺失时，运行首页一次并提取顶部动态分类按钮
  static Future<List<Map<String, dynamic>>> extractDynamicHikerCategories(
    HikerRule rule, {
    HikerHomeItemsFetcher? homeFetcher,
  }) async {
    final staticOpts = HikerToDeepAdapter.extractCategories(rule)
        .map((e) => e.toJson())
        .toList();
    if (hasMeaningfulCategories(staticOpts)) return staticOpts;

    final defaultCat = DslHikerCatalogNormalizer.extractDefaultHikerCategory(rule);
    final rawUrl = HikerUrlResolver.resolveHikerUrl(
      rule.url,
      page: 1,
      defaultCategory: defaultCat,
    );
    if (rawUrl.trim().isEmpty && (rule.findRule ?? '').trim().isEmpty) {
      return staticOpts;
    }

    try {
      final items = await loadOrCacheHomeItems(
        rule,
        rawUrl,
        homeFetcher: homeFetcher,
      );
      final dynamicOpts = extractCategoriesFromRuleItems(items);
      if (dynamicOpts.isNotEmpty) return dynamicOpts;
    } catch (_) {}

    return staticOpts;
  }

  static Future<List<RuleItem>> loadOrCacheHomeItems(
    HikerRule rule,
    String rawUrl, {
    HikerHomeItemsFetcher? homeFetcher,
  }) {
    final key = '${rule.id}::$rawUrl';
    final now = DateTime.now();
    final existing = _homeProbeCache[key];
    if (existing != null &&
        existing.epoch == AppDatabase.ruleCacheEpoch &&
        now.difference(existing.cachedAt) <= _homeProbeTtl) {
      return existing.itemsFuture;
    }

    final future = (homeFetcher != null
            ? homeFetcher(rule, rawUrl)
            : HikerIsolateRunner.execute(
                rule: rule,
                currentUrl: rawUrl,
                page: 1,
                myType: 'home',
                timeout: const Duration(seconds: 12),
              ))
        .catchError((Object err) {
      _homeProbeCache.remove(key);
      throw err;
    });

    if (_homeProbeCache.length >= _maxHomeProbeEntries) {
      _homeProbeCache.remove(_homeProbeCache.keys.first);
    }
    _homeProbeCache[key] = _HikerHomeProbeEntry(
      epoch: AppDatabase.ruleCacheEpoch,
      rawUrl: rawUrl,
      cachedAt: now,
      itemsFuture: future,
    );
    return future;
  }

  /// 读取短暂缓存的首页探测结果，避免第 1 页紧接着再起一次 QuickJS VM
  static Future<List<RuleItem>>? tryTakeCachedHomeItems(
    HikerRule rule,
    String rawUrl,
  ) {
    final key = '${rule.id}::$rawUrl';
    final entry = _homeProbeCache[key];
    if (entry == null) return null;
    if (entry.epoch != AppDatabase.ruleCacheEpoch ||
        DateTime.now().difference(entry.cachedAt) > _homeProbeTtl) {
      _homeProbeCache.remove(key);
      return null;
    }
    return entry.itemsFuture;
  }

  /// 从 HikerRule 首页 items 提取可点击分类按钮
  static List<Map<String, dynamic>> extractCategoriesFromRuleItems(
    List<RuleItem> items, {
    int maxCategories = 24,
  }) {
    final primary = _collectCategoryCandidates(
      items,
      allowedTypes: _primaryButtonColTypes,
      stopAtMedia: false,
      maxCategories: maxCategories,
    );
    if (primary.isNotEmpty) return primary;

    return _collectCategoryCandidates(
      items,
      allowedTypes: _leadingButtonColTypes,
      stopAtMedia: true,
      maxCategories: maxCategories,
    );
  }

  static List<Map<String, dynamic>> _collectCategoryCandidates(
    List<RuleItem> items, {
    required Set<ArticleColType> allowedTypes,
    required bool stopAtMedia,
    required int maxCategories,
  }) {
    final out = <Map<String, dynamic>>[];
    final seenLabels = <String>{};
    final seenValues = <String>{};

    for (final it in items) {
      if (stopAtMedia && _mediaBoundaryColTypes.contains(it.colType)) {
        break;
      }
      if (!allowedTypes.contains(it.colType)) continue;
      final label = cleanHikerLabel(it.title);
      if (label.isEmpty ||
          label.length > 20 ||
          _ignoredNavLabels.contains(label.toLowerCase())) {
        continue;
      }
      final url = (it.url ?? '').trim();
      if (!_isActionableCategoryUrl(url)) continue;
      if (!seenLabels.add(label) || !seenValues.add(url)) continue;
      out.add({'label': label, 'value': url});
      if (out.length >= maxCategories) break;
    }
    return out;
  }

  static bool _isActionableCategoryUrl(String url) {
    if (url.isEmpty || url == 'hiker://empty') return false;
    final lower = url.toLowerCase();
    const blockedPrefixes = [
      'toast://',
      'select://',
      'copy://',
      'hiker://search',
      'hiker://history',
      'hiker://bookmark',
      'hiker://download',
      'hiker://setting',
    ];
    for (final prefix in blockedPrefixes) {
      if (lower.startsWith(prefix)) return false;
    }
    return true;
  }

  /// 解析 Hiker 列表请求的目标 URL 与可选 `@rule=` 子脚本
  static ({String currentUrl, String codeToExecute}) resolveHikerListTarget(
    String ruleUrl,
    String effectiveCate, {
    int page = 1,
    String defaultCategory = '',
  }) {
    final cate = effectiveCate.trim();
    final isDirectTarget = cate.contains('@rule=') ||
        ((cate.startsWith('http://') ||
                cate.startsWith('https://') ||
                cate.startsWith('hiker://')) &&
            !ruleUrl.contains('fyclass') &&
            !ruleUrl.contains('fyAll'));
    if (isDirectTarget) {
      final ruleIdx = cate.indexOf('@rule=');
      final targetTemplate =
          ruleIdx != -1 ? cate.substring(0, ruleIdx).trim() : cate;
      final code = ruleIdx != -1 ? cate.substring(ruleIdx + 6).trim() : '';
      return (
        currentUrl: HikerUrlResolver.resolveHikerUrl(
          targetTemplate.isEmpty ? ruleUrl : targetTemplate,
          page: page,
        ),
        codeToExecute: code,
      );
    }
    return (
      currentUrl: HikerUrlResolver.resolveHikerUrl(
        ruleUrl,
        page: page,
        category: cate,
        defaultCategory: defaultCategory,
      ),
      codeToExecute: '',
    );
  }

  static bool hasMeaningfulCategories(List<Map<String, dynamic>> options) {
    if (options.isEmpty) return false;
    if (options.length > 1) return true;
    final first = options.first;
    final label = '${first['label'] ?? ''}'.trim().toLowerCase();
    final value = '${first['value'] ?? ''}'.trim();
    return value.isNotEmpty && !_placeholderLabels.contains(label);
  }

  static String cleanHikerLabel(String raw) => raw
      .replaceAll(_htmlTagRegex, '')
      .replaceAll(_hikerRichMarkerRegex, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static List<Map<String, dynamic>> _normalizeCategoryPayload(dynamic raw) {
    final List<dynamic> list = raw is List
        ? raw
        : (raw is Map
            ? ((raw['data'] ?? raw['list'] ?? raw['items']) is List
                ? (raw['data'] ?? raw['list'] ?? raw['items']) as List
                : const [])
            : const []);
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final item in list) {
      if (item is Map) {
        final label = cleanHikerLabel(
          '${item['label'] ?? item['title'] ?? item['name'] ?? item['type_name'] ?? ''}',
        );
        final value =
            '${item['value'] ?? item['id'] ?? item['type_id'] ?? item['url'] ?? ''}'
                .trim();
        if (label.isEmpty || !seen.add('$label::$value')) continue;
        out.add({'label': label, 'value': value});
      } else if (item is String && item.trim().isNotEmpty) {
        final label = cleanHikerLabel(item);
        if (label.isEmpty || !seen.add('$label::$label')) continue;
        out.add({'label': label, 'value': label});
      }
    }
    return out;
  }

  static void clearProbeCacheForTesting() => _homeProbeCache.clear();
}
