import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../core/dsl/dsl_isolate_executor.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_rich_text.dart';

/// 外部发现组件提供的单条热门词/榜单条目
class SearchDiscoveryRankItem {
  final String title;
  final String sub;
  final String hot;
  final String tag;
  final String score;

  const SearchDiscoveryRankItem({
    required this.title,
    this.sub = '',
    this.hot = '',
    this.tag = '',
    this.score = '',
  });
}

/// 外部发现组件提供的分类榜单
class SearchDiscoveryCategory {
  final String title;
  final String iconName;
  final String colorHex;
  final List<SearchDiscoveryRankItem> items;

  const SearchDiscoveryCategory({
    required this.title,
    this.iconName = 'trending',
    this.colorHex = '#EF4444',
    required this.items,
  });
}

/// 由外部导入的「search-discovery / trending-provider」插件聚合产出的发现数据快照
class SearchDiscoveryBundle {
  final List<SearchDiscoveryCategory> categories;
  final List<String> hotTags;
  final List<String> hotKeywords;
  final String providerTitle;

  const SearchDiscoveryBundle({
    required this.categories,
    required this.hotTags,
    required this.hotKeywords,
    this.providerTitle = '',
  });

  static const SearchDiscoveryBundle empty = SearchDiscoveryBundle(
    categories: [],
    hotTags: [],
    hotKeywords: [],
  );

  bool get isEmpty => categories.isEmpty && hotTags.isEmpty && hotKeywords.isEmpty;
}

/// 插件化搜索发现与热搜榜单加载器（零内置剧名，仅消费用户导入插件导出的动态榜单）
class SearchDiscoveryLoader {
  SearchDiscoveryLoader._();

  static const Set<String> _discoveryRoles = {'search-discovery', 'trending-provider'};

  /// 从已导入规则库中筛选声明了发现/榜单能力的 DeepApp 插件
  static List<({HikerRule rule, DeepAppPackage pkg, String pipeline})> findProviders(
    List<HikerRule> rules,
  ) {
    final providers = <({HikerRule rule, DeepAppPackage pkg, String pipeline})>[];
    for (final r in rules) {
      if (!r.isDeepApp || r.sourceJson == null) continue;
      try {
        final decoded = jsonDecode(r.sourceJson!);
        if (decoded is! Map<String, dynamic>) continue;
        final pkg = DeepAppPackage.fromJson(decoded);
        final hasRole = pkg.roles.any(_discoveryRoles.contains);
        final exportsPipes = pkg.exports['pipelines'] is Map ? pkg.exports['pipelines'] as Map : const {};
        String? pipe;
        if (pkg.pipelines.containsKey('fetchTrending')) {
          pipe = 'fetchTrending';
        } else if (exportsPipes.containsKey('fetchHotRank') && pkg.pipelines.containsKey('fetchHotRank')) {
          pipe = 'fetchHotRank';
        } else if (hasRole && pkg.pipelines.containsKey('fetchHome')) {
          pipe = 'fetchHome';
        }
        if (pipe != null && (hasRole || exportsPipes.containsKey(pipe))) {
          providers.add((rule: r, pkg: pkg, pipeline: pipe));
        }
      } catch (_) {}
    }
    return providers;
  }

  /// 执行外部发现插件管道并解析为统一的搜索发现数据结构
  static Future<SearchDiscoveryBundle> loadFromRules(
    List<HikerRule> rules, {
    DslIsolateExecutor? customExecutor,
  }) async {
    final providers = findProviders(rules);
    if (providers.isEmpty) return SearchDiscoveryBundle.empty;

    final executor = customExecutor ?? DslIsolateExecutor();
    for (final p in providers) {
      try {
        final outcome = await executor.execute(p.pkg, p.pipeline, {
          'state': const {'category': '', 'page': 1},
          'params': const {},
          'route': const {},
        });
        final bundle = parseOutcomeData(outcome.data, providerTitle: p.pkg.name);
        if (!bundle.isEmpty) return bundle;
      } catch (e) {
        debugPrint('[SearchDiscoveryLoader] provider "${p.pkg.id}" error: $e');
      }
    }
    return SearchDiscoveryBundle.empty;
  }

  /// 将插件管道返回的 `{categories, keywords}` 或扁平榜单列表规范化为 [SearchDiscoveryBundle]
  static SearchDiscoveryBundle parseOutcomeData(
    dynamic data, {
    String providerTitle = '',
  }) {
    final categories = <SearchDiscoveryCategory>[];
    final hotKeywords = <String>[];
    final seenKw = <String>{};

    if (data is Map && data['categories'] is List) {
      for (final rawCat in data['categories'] as List) {
        if (rawCat is! Map) continue;
        final items = _parseItems(rawCat['items']);
        if (items.isEmpty) continue;
        categories.add(SearchDiscoveryCategory(
          title: HikerRichText.getPlainText('${rawCat['title'] ?? rawCat['name'] ?? '精选榜'}'),
          iconName: '${rawCat['icon'] ?? 'trending'}',
          colorHex: '${rawCat['color'] ?? '#EF4444'}',
          items: items,
        ));
      }
      if (data['keywords'] is List) {
        for (final k in data['keywords'] as List) {
          final clean = HikerRichText.getPlainText('$k').trim();
          if (clean.isNotEmpty && seenKw.add(clean)) hotKeywords.add(clean);
        }
      }
    } else if (data is List) {
      final items = _parseItems(data);
      if (items.isNotEmpty) {
        categories.add(SearchDiscoveryCategory(
          title: providerTitle.isNotEmpty ? providerTitle : '热门推荐',
          items: items,
        ));
      }
    }

    for (final cat in categories) {
      for (final it in cat.items) {
        if (hotKeywords.length >= 12) break;
        if (it.title.isNotEmpty && seenKw.add(it.title)) {
          hotKeywords.add(it.title);
        }
      }
    }

    final hotTags = <String>[];
    if (categories.isNotEmpty) {
      for (var i = 0; i < 4 && hotTags.length < 10; i++) {
        for (final cat in categories) {
          if (i < cat.items.length && !hotTags.contains(cat.items[i].title)) {
            hotTags.add(cat.items[i].title);
            if (hotTags.length >= 10) break;
          }
        }
      }
    }

    return SearchDiscoveryBundle(
      categories: categories,
      hotTags: hotTags,
      hotKeywords: hotKeywords.take(10).toList(),
      providerTitle: providerTitle,
    );
  }

  static List<SearchDiscoveryRankItem> _parseItems(dynamic rawList) {
    if (rawList is! List) return const [];
    final out = <SearchDiscoveryRankItem>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final title = HikerRichText.getPlainText('${raw['title'] ?? raw['name'] ?? ''}').trim();
      if (title.isEmpty) continue;
      final rawScore = raw['score'] ?? raw['rating'] ?? '';
      var scoreStr = '$rawScore'.trim();
      final numScore = double.tryParse(scoreStr);
      if (numScore != null) {
        scoreStr = numScore > 0 ? numScore.toStringAsFixed(1) : '';
      }
      out.add(SearchDiscoveryRankItem(
        title: title,
        sub: HikerRichText.getPlainText('${raw['sub'] ?? raw['subtitle'] ?? raw['description'] ?? ''}'),
        hot: HikerRichText.getPlainText('${raw['hot'] ?? raw['year'] ?? ''}'),
        tag: HikerRichText.getPlainText('${raw['tag'] ?? raw['badge'] ?? ''}'),
        score: scoreStr,
      ));
    }
    return out;
  }
}
