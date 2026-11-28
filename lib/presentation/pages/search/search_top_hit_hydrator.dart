import 'dart:convert';
import '../../../core/config/app_settings.dart';
import '../../../core/dsl/dsl_action_executor.dart';
import '../../../core/dsl/dsl_isolate_executor.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/js_engine.dart';
import '../../../core/player/episode_preloader_service.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';

/// 搜索页精选首条命中（Top Hit）的单个可直达播放剧集项
class SearchFeaturedEpisode {
  final String title;
  final String url;
  final int index;
  final int lineCount;

  const SearchFeaturedEpisode({
    required this.title,
    required this.url,
    required this.index,
    this.lineCount = 1,
  });

  Map<String, String> toPlayerEpisodeMap() => {'title': title, 'url': url};
}

/// 搜索页首条精确命中详情聚合视图模型
class SearchTopHitDetail {
  final RuleItem item;
  final HikerRule rule;
  final String title;
  final String cover;
  final String subtitle;
  final String description;
  final String year;
  final String region;
  final String badge;
  final double rating;
  final List<SearchFeaturedEpisode> episodes;
  final bool isLoadingEpisodes;
  final bool needsAsyncHydration;
  final bool isPlayable;
  final String? customActionLabel;
  final String? customSubSectionTitle;
  final String? detailUrl;
  final String? resolvePlayPipeline;
  final Map<String, dynamic>? deepAppItem;

  const SearchTopHitDetail({
    required this.item,
    required this.rule,
    required this.title,
    required this.cover,
    required this.subtitle,
    required this.description,
    required this.year,
    required this.region,
    required this.badge,
    required this.rating,
    required this.episodes,
    required this.isLoadingEpisodes,
    required this.needsAsyncHydration,
    this.isPlayable = false,
    this.customActionLabel,
    this.customSubSectionTitle,
    this.detailUrl,
    this.resolvePlayPipeline,
    this.deepAppItem,
  });

  String get effectivePrimaryActionLabel {
    final custom = (customActionLabel ?? '').trim();
    if (custom.isNotEmpty) return custom;
    if (episodes.isEmpty) return '进入详情';
    return isPlayable ? '立即播放' : '立即打开';
  }

  String get effectiveSubSectionTitle {
    final custom = (customSubSectionTitle ?? '').trim();
    if (custom.isNotEmpty) return custom;
    return isPlayable ? '直达入口 · 共 ${episodes.length} 项' : '快捷入口 · 共 ${episodes.length} 项';
  }

  String get effectiveAllItemsLabel => '全部 ${episodes.length} 项';

  List<Map<String, String>> toPlayerEpisodesList() =>
      episodes.map((e) => e.toPlayerEpisodeMap()).toList();

  SearchTopHitDetail stopLoading() => SearchTopHitDetail(
        item: item,
        rule: rule,
        title: title,
        cover: cover,
        subtitle: subtitle,
        description: description,
        year: year,
        region: region,
        badge: badge,
        rating: rating,
        episodes: episodes,
        isLoadingEpisodes: false,
        needsAsyncHydration: false,
        isPlayable: isPlayable,
        customActionLabel: customActionLabel,
        customSubSectionTitle: customSubSectionTitle,
        detailUrl: detailUrl,
        resolvePlayPipeline: resolvePlayPipeline,
        deepAppItem: deepAppItem,
      );
}

/// 搜索首条命中详情与剧集原生预解析引擎（支持 DeepPage DSL 与海阔二级规则异步水合）
class SearchTopHitHydrator {
  SearchTopHitHydrator._();

  static bool isEligibleForEpisodeHydration(HikerRule rule, RuleItem item) {
    final col = rule.colType.toLowerCase();
    final rt = (rule.type ?? '').toLowerCase();
    final combined = '${rule.title}${item.title}'.toLowerCase();
    final isNonVideo = rt == 'read' ||
        col.contains('comic') ||
        col.contains('novel') ||
        col.contains('book') ||
        combined.contains('漫画') ||
        combined.contains('小说') ||
        combined.contains('听书');
    if (isNonVideo) return false;
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url.startsWith('toast://') || url.startsWith('hiker://empty')) {
      return rule.isDeepApp;
    }
    return true;
  }

  /// 同步从搜索条目（含 DeepApp inline playlists）构建首条命中卡片快照
  static SearchTopHitDetail initialFromItem({
    required RuleItem item,
    required HikerRule rule,
  }) {
    final rawDeep = item.extra['deepAppItem'];
    if (rule.isDeepApp && rawDeep is Map) {
      final m = Map<String, dynamic>.from(rawDeep);
      final eps = extractDeepAppEpisodes(m['playlists']);
      DeepAppPackage? pkg;
      if (rule.sourceJson != null) {
        try {
          pkg = DeepAppPackage.fromJson(jsonDecode(rule.sourceJson!) as Map<String, dynamic>);
        } catch (_) {}
      }
      final detailPipe = pkg != null ? _findDetailFetchPipeline(pkg) : null;
      final playPipe = pkg != null ? _findResolvePlayPipeline(pkg) : null;
      final canEnrich = pkg != null && detailPipe != null;
      final previewCfg = m['searchPreview'] is Map ? Map<String, dynamic>.from(m['searchPreview'] as Map) : const <String, dynamic>{};
      final playable = previewCfg['isPlayable'] == true || eps.any((e) => _looksPlayableUrl(e.url));

      return SearchTopHitDetail(
        item: item,
        rule: rule,
        title: HikerRichText.getPlainText('${m['title'] ?? m['name'] ?? item.title}'),
        cover: '${m['cover'] ?? m['pic'] ?? item.picUrl ?? ''}'.trim(),
        subtitle: HikerRichText.getPlainText('${m['subtitle'] ?? ''}'),
        description: HikerRichText.getPlainText('${m['description'] ?? ''}'),
        year: '${m['year'] ?? ''}'.trim(),
        region: HikerRichText.getPlainText('${m['region'] ?? ''}'),
        badge: HikerRichText.getPlainText('${m['badge'] ?? item.desc ?? ''}'),
        rating: double.tryParse('${m['rating'] ?? 0}') ?? 0,
        episodes: eps,
        isLoadingEpisodes: eps.isEmpty && canEnrich,
        needsAsyncHydration: canEnrich,
        isPlayable: playable,
        customActionLabel: previewCfg['primaryActionLabel']?.toString(),
        customSubSectionTitle: previewCfg['subSectionTitle']?.toString(),
        resolvePlayPipeline: playPipe,
        deepAppItem: m,
      );
    }

    final eligible = isEligibleForEpisodeHydration(rule, item);
    return SearchTopHitDetail(
      item: item,
      rule: rule,
      title: HikerRichText.getPlainText(item.title),
      cover: (item.picUrl ?? '').trim(),
      subtitle: HikerRichText.getPlainText(item.desc ?? ''),
      description: '',
      year: '',
      region: '',
      badge: HikerRichText.getPlainText(item.desc ?? ''),
      rating: 0,
      episodes: const [],
      isLoadingEpisodes: eligible,
      needsAsyncHydration: eligible,
      detailUrl: HikerActionParser.extractUrlAndHeaders(item.url ?? '').url.trim(),
    );
  }

  /// 从 DeepApp `playlists` 数组萃取聚合剧集列表
  static List<SearchFeaturedEpisode> extractDeepAppEpisodes(dynamic rawPlaylists) {
    if (rawPlaylists is! List || rawPlaylists.isEmpty || rawPlaylists.first is! Map) {
      return const [];
    }
    final firstLine = rawPlaylists.first as Map;
    final rawEps = firstLine['episodes'];
    if (rawEps is! List || rawEps.isEmpty) return const [];

    final out = <SearchFeaturedEpisode>[];
    for (var i = 0; i < rawEps.length; i++) {
      final raw = rawEps[i];
      if (raw is! Map) continue;
      final urls = raw['urls'];
      final payload = DslActionExecutor.encodeMultiSourcePayload(urls, '${raw['url'] ?? ''}');
      if (payload.isEmpty) continue;
      final cleanTitle = HikerRichText.getPlainText('${raw['name'] ?? '第 ${i + 1} 集'}');
      out.add(SearchFeaturedEpisode(
        title: cleanTitle.isNotEmpty ? cleanTitle : '第 ${i + 1} 集',
        url: payload,
        index: out.length,
        lineCount: urls is List && urls.isNotEmpty ? urls.length : 1,
      ));
    }
    return out;
  }

  static bool _looksPlayableUrl(String raw) {
    final u = raw.toLowerCase();
    return u.contains('.m3u8') || u.contains('.mp4') || u.contains('.mp3') || u.contains('urls');
  }

  /// 异步水合首条搜索结果详情与全部选集（含测试可注入隔离器/运行器）
  static Future<SearchTopHitDetail?> hydrateAsync({
    required SearchTopHitDetail base,
    required bool Function() isCancelled,
    DslIsolateExecutor? customDslExecutor,
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    if (isCancelled()) return null;
    if (base.rule.isDeepApp && base.rule.sourceJson != null && base.deepAppItem != null) {
      return _hydrateDeepApp(base: base, isCancelled: isCancelled, executor: customDslExecutor);
    }
    return _hydrateHikerRule(base: base, isCancelled: isCancelled, runnerFactory: runnerFactory);
  }

  static String? _findDetailFetchPipeline(DeepAppPackage pkg) {
    if (pkg.pipelines.containsKey('fetchDetail')) return 'fetchDetail';
    final detailPage = pkg.mobilePages['detail'];
    if (detailPage != null) {
      final inferred = DslActionExecutor.inferFeedFromActions(detailPage.onLoad);
      if (inferred != null && pkg.pipelines.containsKey(inferred.pipeline)) {
        return inferred.pipeline;
      }
    }
    return null;
  }

  static String? _findResolvePlayPipeline(DeepAppPackage pkg) {
    final detailPage = pkg.mobilePages['detail'];
    if (detailPage == null) return null;
    String? found;
    void walk(DeepNodeDefinition node) {
      if (found != null) return;
      for (final act in node.onClick) {
        if (act['type'] == 'playMedia' && act['resolvePlayPipeline'] != null) {
          found = act['resolvePlayPipeline'].toString();
          return;
        }
      }
      for (final c in node.children) {
        walk(c);
      }
    }
    walk(detailPage.root);
    return found;
  }

  static Future<SearchTopHitDetail?> _hydrateDeepApp({
    required SearchTopHitDetail base,
    required bool Function() isCancelled,
    DslIsolateExecutor? executor,
  }) async {
    try {
      final pkg = DeepAppPackage.fromJson(jsonDecode(base.rule.sourceJson!) as Map<String, dynamic>);
      final pipeName = _findDetailFetchPipeline(pkg);
      if (pipeName == null) return null;
      final m = base.deepAppItem!;
      final out = await (executor ?? DslIsolateExecutor()).execute(pkg, pipeName, {
        'params': const {},
        'state': const {},
        'route': m,
      });
      if (isCancelled() || out.data is! Map) return null;
      final detail = Map<String, dynamic>.from(out.data as Map);
      final merged = {...m, ...detail};
      final eps = extractDeepAppEpisodes(merged['playlists']);
      final finalEps = eps.isNotEmpty ? eps : base.episodes;
      if (finalEps.isNotEmpty) {
        EpisodePreloaderService.instance.preloadEpisodeAt(
          episodes: finalEps.map((e) => e.toPlayerEpisodeMap()).toList(),
          episodeIndex: 0,
          ruleTitle: base.rule.title,
          detailUrl: '',
        );
      }
      return SearchTopHitDetail(
        item: base.item,
        rule: base.rule,
        title: _pickClean(merged['title'], base.title),
        cover: _pickRaw(merged['cover'], base.cover),
        subtitle: _pickClean(merged['subtitle'], base.subtitle),
        description: _pickClean(merged['description'], base.description),
        year: _pickRaw(merged['year'], base.year),
        region: _pickClean(merged['region'], base.region),
        badge: _pickClean(merged['badge'], base.badge),
        rating: (double.tryParse('${merged['rating'] ?? 0}') ?? 0) > 0
            ? double.parse('${merged['rating']}')
            : base.rating,
        episodes: finalEps,
        isLoadingEpisodes: false,
        needsAsyncHydration: false,
        isPlayable: base.isPlayable || finalEps.any((e) => _looksPlayableUrl(e.url)),
        customActionLabel: base.customActionLabel,
        customSubSectionTitle: base.customSubSectionTitle,
        resolvePlayPipeline: base.resolvePlayPipeline,
        deepAppItem: merged,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<SearchTopHitDetail?> _hydrateHikerRule({
    required SearchTopHitDetail base,
    required bool Function() isCancelled,
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    var rawTarget = (base.item.url ?? base.detailUrl ?? '').trim();
    if (rawTarget.isEmpty) return null;
    String? inlineRule;
    if (rawTarget.contains('@rule=')) {
      final parts = rawTarget.split('@rule=');
      rawTarget = parts[0].trim();
      if (parts.length > 1) inlineRule = parts.sublist(1).join('@rule=').trim();
    }
    final targetUrl = HikerActionParser.extractUrlAndHeaders(rawTarget).url.trim();
    if (targetUrl.isEmpty) return null;
    final runner = runnerFactory != null
        ? runnerFactory(base.rule)
        : HikerIsolateRunner(rule: base.rule, timeout: const Duration(seconds: 10));
    try {
      final pageParams = HikerActionDispatcher.extractPageParams(base.item, targetUrl);
      await runner.initSandbox(currentUrl: targetUrl, page: 1, initialPageParams: pageParams);
      if (isCancelled()) return null;

      final code = await _resolveHikerDetailCode(runner, base.rule, targetUrl, inlineRule);
      if (code.isEmpty || isCancelled()) return null;

      final items = await runner.executeCode(code);
      if (isCancelled() || items.isEmpty || items.any((it) => it.colType == ArticleColType.input)) {
        return null;
      }

      final multiLineData = await MultiLineTabExtractor.extractIfNeeded(
        rule: base.rule,
        targetUrl: targetUrl,
        items: items,
        detailCode: code,
        pageParams: pageParams,
        preloadedHtml: runner.preloadedHtml,
        existingEngine: runner,
      );
      if (isCancelled()) return null;

      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(
        items,
        enabled: AppSettings.instance.isAggregationEnabledForRule(base.rule.title),
        multiLineData: multiLineData,
      );
      final eps = <SearchFeaturedEpisode>[];
      for (var i = 0; i < clustered.length; i++) {
        final c = clustered[i];
        final payload = c.toFusedPlaybackPayload();
        if (payload.isEmpty) continue;
        eps.add(SearchFeaturedEpisode(
          title: HikerRichText.getPlainText(c.displayTitle),
          url: payload,
          index: eps.length,
          lineCount: c.lineCount,
        ));
      }

      if (eps.isNotEmpty) {
        EpisodePreloaderService.instance.preloadEpisodeAt(
          episodes: eps.map((e) => e.toPlayerEpisodeMap()).toList(),
          episodeIndex: 0,
          ruleTitle: base.rule.title,
          detailUrl: targetUrl,
          pageParams: runner.pageParams.isNotEmpty ? runner.pageParams : pageParams,
        );
      }

      final synopsis = _extractHikerSynopsis(items);
      return SearchTopHitDetail(
        item: base.item,
        rule: base.rule,
        title: base.title,
        cover: base.cover,
        subtitle: base.subtitle,
        description: synopsis.isNotEmpty ? synopsis : base.description,
        year: base.year,
        region: base.region,
        badge: base.badge,
        rating: base.rating,
        episodes: eps,
        isLoadingEpisodes: false,
        needsAsyncHydration: false,
        isPlayable: eps.isNotEmpty,
        detailUrl: targetUrl,
      );
    } catch (_) {
      return null;
    } finally {
      runner.dispose();
    }
  }

  static Future<String> _resolveHikerDetailCode(
    HikerIsolateRunner runner,
    HikerRule rule,
    String targetUrl,
    String? inlineRule,
  ) async {
    if (inlineRule != null && inlineRule.trim().isNotEmpty) {
      return HikerJsEngine.cleanJsCodePrefix(inlineRule);
    }
    if (targetUrl.startsWith('hiker://page/')) {
      final path = targetUrl.replaceFirst(RegExp(r'^hiker://page/'), '').split('?').first.split('#').first.trim();
      final sub = await runner.getSubPageRule(path);
      if (sub != null && sub.trim().isNotEmpty) return sub;
    }
    if ((rule.detailFindRule ?? '').trim().isNotEmpty) return rule.detailFindRule!;
    for (final k in const ['erji', '二级', 'detail', 'ej', 'vod']) {
      final sub = await runner.getSubPageRule(k);
      if (sub != null && sub.trim().isNotEmpty) return sub;
    }
    return rule.sdetailFindRule ?? '';
  }

  static String _extractHikerSynopsis(List<RuleItem> items) {
    for (final it in items.take(8)) {
      if (it.colType == ArticleColType.text1 || it.colType == ArticleColType.richText) {
        final txt = HikerRichText.getPlainText('${it.title} ${it.desc ?? ''}').trim();
        if (txt.length >= 16) return txt;
      }
    }
    return '';
  }

  static String _pickClean(dynamic val, String fallback) {
    final s = HikerRichText.getPlainText('${val ?? ''}').trim();
    return s.isNotEmpty ? s : fallback;
  }

  static String _pickRaw(dynamic val, String fallback) {
    final s = '${val ?? ''}'.trim();
    return s.isNotEmpty ? s : fallback;
  }
}
