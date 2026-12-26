import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_host_bridge.dart';
import 'dsl_resource_pack_store.dart';
import 'dsl_resource_source_store.dart';
import 'tmdb_toolkit_service.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';
import 'yingke_live_state_store.dart';
import 'widget_models.dart';
import 'widget_repository_store.dart';

/// 壳级源展示策略：纯净模式（仅原生源+显式挂载） / 智能兼容（自动筛选影视海阔规则） / 全量
enum ShellSourceScopePolicy {
  pure('pure'),
  compatible('compatible'),
  all('all');

  final String value;
  const ShellSourceScopePolicy(this.value);

  static ShellSourceScopePolicy fromString(String? raw) {
    for (final v in values) {
      if (v.value == raw?.trim()) return v;
    }
    return ShellSourceScopePolicy.pure;
  }
}

/// 存量海阔规则静态四段式兼容等级
enum HikerCompatTier { excluded, experimental, compatible }

/// 单个自由壳的源可见性与挂载配置
class ShellSourceScopeConfig {
  final ShellSourceScopePolicy policy;
  final Set<String> mountedRuleIds;

  const ShellSourceScopeConfig({
    this.policy = ShellSourceScopePolicy.pure,
    this.mountedRuleIds = const {},
  });

  ShellSourceScopeConfig copyWith({
    ShellSourceScopePolicy? policy,
    Set<String>? mountedRuleIds,
  }) =>
      ShellSourceScopeConfig(
        policy: policy ?? this.policy,
        mountedRuleIds: mountedRuleIds ?? this.mountedRuleIds,
      );
}

/// 声明式源准入、兼容评级与分组投影服务（保障媒体壳展示纯净且不破坏原海阔规则库）
class DslSourceProjectionService {
  DslSourceProjectionService._();

  static const String _prefPolicyKey = 'source_scope_policy';
  static const String _prefMountedKey = 'mounted_hiker_rule_ids';
  static List<HikerRule>? _ruleMetadataSnapshot;
  static int _ruleMetadataSnapshotEpoch = -1;
  static int _ruleMetadataSnapshotDbEpoch = -1;
  static final Map<String, Future<List<Map<String, dynamic>>>> _inFlightProjections = {};
  static final Map<String, List<Map<String, dynamic>>> _projectedCache = {};

  static final RegExp _nonMediaGroupRegex =
      RegExp(r'小说|漫画|听书|音频|有声|广播|工具|助手|组件|壁纸|聚合|阅读');
  static const List<String> _groupOrder = [
    '媒体服务器',
    'TVBox / 爬虫',
    '直播频道',
    '网盘挂载',
    '自定义组件',
    '组件模块',
    '工具包能力',
    '多源矩阵',
    '扩展兼容源',
  ];

  static Future<ShellSourceScopeConfig> loadScopeConfig(String appId) async {
    final prefs = await DslHostBridge.loadAppPrefs(appId);
    final policy =
        ShellSourceScopePolicy.fromString(prefs[_prefPolicyKey]?.toString());
    final rawMounted = prefs[_prefMountedKey];
    final mounted = rawMounted is List
        ? rawMounted.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toSet()
        : <String>{};
    return ShellSourceScopeConfig(policy: policy, mountedRuleIds: mounted);
  }

  static Future<void> saveScopeConfig(
      String appId, ShellSourceScopeConfig cfg) async {
    await DslHostBridge.saveAppPrefs(appId, {
      _prefPolicyKey: cfg.policy.value,
      _prefMountedKey: cfg.mountedRuleIds.toList()..sort(),
    });
  }

  static bool _isAppShellMap(Map decoded) {
    final style = decoded['styleRecipe'];
    if (style is Map && style['chrome'] == 'app-shell') return true;
    final app = decoded['app'];
    final entryPage = (app is Map ? app['entryPage']?.toString() : null) ?? 'home';
    final pages = decoded['pages'];
    if (pages is Map) {
      final entry = pages[entryPage];
      if (entry is Map && entry['root'] is Map && entry['root']['type'] == 'SidebarShell') return true;
    }
    return false;
  }

  /// 判断 DeepApp 是否属于可浏览片单的内容型应用（剔除壳本身及纯功能工具包）
  static bool isCatalogDeepApp(HikerRule rule, String hostAppId) {
    if (rule.id == hostAppId || !rule.isDeepApp) return false;
    final raw = (rule.sourceJson ?? '').trim();
    if (raw.isEmpty) return false;
    if (rule.id.startsWith('toolkit-') && rule.id != 'toolkit-tmdb-scraper') {
      return false;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || _isAppShellMap(decoded)) return false;
      final appId = '${(decoded['app'] is Map ? decoded['app']['id'] : '') ?? ''}'.trim();
      if (appId.startsWith('toolkit-') && appId != 'toolkit-tmdb-scraper') {
        return false;
      }
      final pipes = decoded['pipelines'];
      return pipes is Map && pipes.containsKey('fetchHome') && pipes.containsKey('fetchDetail');
    } catch (_) {
      return false;
    }
  }

  /// 静态评估存量海阔规则与四段式媒体壳的兼容度
  static HikerCompatTier evaluateHikerCompatibility(HikerRule rule) {
    if (rule.isDeepApp ||
        rule.type == 'rule_interface' ||
        rule.type == 'sub_rule') {
      return HikerCompatTier.excluded;
    }
    final grp = (rule.group ?? '').trim();
    if (_nonMediaGroupRegex.hasMatch(grp)) return HikerCompatTier.excluded;

    final find = (rule.findRule ?? '').trim();
    final detail = (rule.detailFindRule ?? '').trim();
    if (find.isEmpty || detail.isEmpty) return HikerCompatTier.experimental;
    if (find.contains('x5WebView') && !find.contains('setResult')) {
      return HikerCompatTier.experimental;
    }
    return HikerCompatTier.compatible;
  }

  static Future<List<Map<String, dynamic>>> loadProjectedSources(
    String appId, {
    String activeSourceId = '',
  }) {
    final cacheKey =
        '$appId::$activeSourceId::${AppDatabase.ruleCacheEpoch}::${AppDatabase.dbInstanceEpoch}::${AppDatabase.kvMutationEpoch}::${DslResourceSourceStore.changeEpoch.value}';
    final cached = _projectedCache[cacheKey];
    if (cached != null) {
      return Future.value(cached.map((e) => Map<String, dynamic>.from(e)).toList());
    }
    final dedupeKey = cacheKey;
    final existing = _inFlightProjections[dedupeKey];
    if (existing != null) return existing;
    final fut = _loadProjectedSourcesImpl(appId, activeSourceId: activeSourceId)
        .then((list) {
          if (_projectedCache.length >= 16) _projectedCache.clear();
          _projectedCache[cacheKey] =
              list.map((e) => Map<String, dynamic>.from(e)).toList(growable: false);
          return list;
        })
        .whenComplete(() {
          _inFlightProjections.remove(dedupeKey);
        });
    _inFlightProjections[dedupeKey] = fut;
    return fut;
  }

  static Future<List<Map<String, dynamic>>> _loadProjectedSourcesImpl(
    String appId, {
    String activeSourceId = '',
  }) async {
    late final Map<String, dynamic> prefs;
    late final ShellSourceScopeConfig scope;
    late final List<CustomPageDef> customPages;
    late final List<ForwardWidgetEntry> widgets;
    late final TmdbConfig tmdbCfg;
    late final List<ToolkitResourceEntry> tkSources;
    late final List<DslResourcePack> resourcePacks;
    late final Map<String, dynamic> liveState;
    late final List<HikerRule> rules;
    String? activeRuleId;

    await Future.wait([
      DslHostBridge.loadAppPrefs(appId).then((v) => prefs = v),
      loadScopeConfig(appId).then((v) => scope = v),
      _safe(() => WidgetRepositoryStore.loadCustomPages(), const <CustomPageDef>[]).then((v) => customPages = v),
      _safe(() => WidgetRepositoryStore.loadWidgets(), const <ForwardWidgetEntry>[]).then((v) => widgets = v),
      _safe(() => TmdbToolkitService.loadConfig(), const TmdbConfig()).then((v) => tmdbCfg = v),
      _safe(() => DslResourceSourceStore.loadAll(), const <ToolkitResourceEntry>[]).then((v) => tkSources = v),
      _safe(() => DslResourcePackStore.loadAll(), const <DslResourcePack>[]).then((v) => resourcePacks = v),
      _safe(() => YingkeLiveStateStore.load(appId), YingkeLiveStateStore.emptyState()).then((v) => liveState = v),
      _safe(loadRuleMetadataSnapshot, const <HikerRule>[]).then((v) => rules = v),
      _safe(() => AppDatabase.instance.getActiveRuleId(), null).then((v) => activeRuleId = v),
    ]);

    final effectiveActive =
        (activeSourceId.isNotEmpty && activeSourceId != 'auto')
            ? activeSourceId
            : '${prefs['activeSourceId'] ?? ''}'.trim();

    return projectSources(
      hostAppId: appId,
      activeSourceId: effectiveActive,
      prefs: prefs,
      scope: scope,
      customPages: customPages,
      widgets: widgets,
      tmdbConfigured: tmdbCfg.isConfigured,
      tmdbLanguage: tmdbCfg.language,
      toolkitSources: tkSources,
      resourcePacks: resourcePacks,
      liveState: liveState,
      rules: rules,
      activeRuleId: activeRuleId,
    );
  }

  static Future<List<HikerRule>> loadRuleMetadataSnapshot() async {
    final epoch = AppDatabase.ruleCacheEpoch;
    final dbEpoch = AppDatabase.dbInstanceEpoch;
    final cached = _ruleMetadataSnapshot;
    if (cached != null && _ruleMetadataSnapshotEpoch == epoch && _ruleMetadataSnapshotDbEpoch == dbEpoch) {
      return cached;
    }

    final loaded = await AppDatabase.instance.getRuleSourceProjectionMetadata();
    final compact = loaded
        .map(_compactCatalogRule)
        .whereType<HikerRule>()
        .toList(growable: false);
    if (epoch == AppDatabase.ruleCacheEpoch && dbEpoch == AppDatabase.dbInstanceEpoch) {
      _ruleMetadataSnapshot = List.unmodifiable(compact);
      _ruleMetadataSnapshotEpoch = epoch;
      _ruleMetadataSnapshotDbEpoch = dbEpoch;
      return _ruleMetadataSnapshot!;
    }
    return compact;
  }

  static HikerRule? _compactCatalogRule(HikerRule rule) {
    if (!rule.isDeepApp) return rule;
    if (!isCatalogDeepApp(rule, '')) return null;

    final decoded = jsonDecode(rule.sourceJson!);
    final app = decoded is Map && decoded['app'] is Map
        ? Map<String, dynamic>.from(decoded['app'] as Map)
        : const <String, dynamic>{};
    final pipelines = {
      'fetchHome': const {'steps': <dynamic>[]},
      'fetchDetail': const {'steps': <dynamic>[]},
    };
    return HikerRule(
      id: rule.id,
      title: rule.title,
      author: rule.author,
      version: rule.version,
      url: rule.url,
      colType: rule.colType,
      type: 'deep_app',
      className: rule.className,
      classUrl: rule.classUrl,
      icon: rule.icon,
      group: rule.group,
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'app': {
          'id': app['id']?.toString() ?? rule.id,
          'name': app['name']?.toString() ?? rule.title,
          'version': app['version'] ?? rule.version,
          'entryPage': app['entryPage']?.toString() ?? 'home',
        },
        'pipelines': pipelines,
      }),
    );
  }

  static List<Map<String, dynamic>> projectSources({
    required String hostAppId,
    String activeSourceId = '',
    Map<String, dynamic> prefs = const {},
    ShellSourceScopeConfig scope = const ShellSourceScopeConfig(),
    List<CustomPageDef> customPages = const [],
    List<ForwardWidgetEntry> widgets = const [],
    bool tmdbConfigured = false,
    String tmdbLanguage = 'zh-CN',
    List<ToolkitResourceEntry> toolkitSources = const [],
    List<DslResourcePack> resourcePacks = const [],
    Map<String, dynamic> liveState = const {},
    List<HikerRule> rules = const [],
    String? activeRuleId,
  }) {
    final out = <Map<String, dynamic>>[];
    final customUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
    if (customUrl.isNotEmpty) {
      out.add({
        'id': 'custom-cms',
        'value': 'custom-cms',
        'label': '${prefs['custom_vod_name'] ?? '自定义 VOD 接口'}',
        'title': '${prefs['custom_vod_name'] ?? '自定义 VOD 接口'}',
        'group': 'TVBox / 爬虫',
        'badge': 'CMS',
        'statusText': '当前接入',
        'active': activeSourceId == 'custom-cms' || activeSourceId.isEmpty,
        'url': customUrl,
        'metricLeft': 'JSON',
        'metricRight': '直连',
      });
    }

    final liveStatuses = liveState['sources'] is Map
        ? Map<String, dynamic>.from(liveState['sources'] as Map)
        : const <String, dynamic>{};
    final packTitleById = {
      for (final p in resourcePacks)
        if (p.id.trim().isNotEmpty && p.title.trim().isNotEmpty) p.id.trim(): p.title.trim(),
    };
    for (final tk in toolkitSources) {
      if (!tk.enabled ||
          tk.isAppContributed ||
          tk.effectiveDomain == UnifiedSourceDomain.audio ||
          tk.effectiveDomain == UnifiedSourceDomain.audiobook ||
          tk.effectiveDomain == UnifiedSourceDomain.novel ||
          tk.effectiveDomain == UnifiedSourceDomain.comic) {
        continue;
      }
      final card = tk.toSourceCardMap(isActive: tk.id == activeSourceId);
      final pt = packTitleById[tk.packId.trim()];
      if (pt != null && pt.isNotEmpty) card['packTitle'] = pt;
      final liveStatus = liveStatuses[tk.id];
      if (tk.kind == 'live_playlist' && liveStatus is Map) {
        card['channelCount'] =
            int.tryParse('${liveStatus['channelCount'] ?? 0}') ?? 0;
        card['liveLoadStatus'] = '${liveStatus['status'] ?? ''}';
        card['lastLoadAtMs'] =
            int.tryParse('${liveStatus['updatedAtMs'] ?? 0}') ?? 0;
      }
      out.add(card);
    }
    for (final p in customPages) {
      out.add({
        'id': p.sourceKey,
        'value': p.sourceKey,
        'label': p.title,
        'title': p.title,
        'group': '自定义组件',
        'badge': '自定义组件',
        'statusText': p.summaryText,
        'active': p.sourceKey == activeSourceId,
        'url': '',
        'metricLeft': '${p.sections.length} 区块',
        'metricRight': '自定义页',
      });
    }
    for (final w in widgets) {
      final wKey = 'widget:${w.id}';
      out.add({
        'id': wKey,
        'value': wKey,
        'label': w.title,
        'title': w.title,
        'group': '组件模块',
        'badge': '组件 · v${w.version}',
        'statusText': '${w.modules.length} 个模块',
        'active': wKey == activeSourceId,
        'url': w.sourceUrl,
        'metricLeft': '脚本组件',
        'metricRight': '${w.modules.length} 模块',
      });
    }
    if (tmdbConfigured) {
      out.add({
        'id': 'toolkit-tmdb-scraper',
        'value': 'toolkit-tmdb-scraper',
        'label': 'TMDB 影视资料库',
        'title': 'TMDB 影视资料库',
        'group': '工具包能力',
        'badge': 'TMDB',
        'statusText': '今日趋势 / 刮削检索',
        'active': activeSourceId == 'toolkit-tmdb-scraper',
        'url': '',
        'metricLeft': 'v3/v4',
        'metricRight': tmdbLanguage,
      });
    }

    for (final r in rules) {
      if (isCatalogDeepApp(r, hostAppId)) {
        final isActive = (activeSourceId.isNotEmpty && activeSourceId != 'auto')
            ? r.id == activeSourceId
            : r.id == activeRuleId && out.isEmpty;
        out.add({
          'id': r.id,
          'value': r.id,
          'label': r.title,
          'title': r.title,
          'group': '多源矩阵',
          'badge': '矩阵/DSL',
          'statusText': isActive ? '当前使用' : '已就绪',
          'active': isActive,
          'url': r.url,
          'metricLeft': 'DSL',
          'metricRight': 'v${r.version}',
        });
        continue;
      }

      final tier = evaluateHikerCompatibility(r);
      final isMounted = scope.mountedRuleIds.contains(r.id);
      final visible = isMounted ||
          (scope.policy == ShellSourceScopePolicy.compatible &&
              tier == HikerCompatTier.compatible) ||
          (scope.policy == ShellSourceScopePolicy.all &&
              tier != HikerCompatTier.excluded);
      if (!visible) continue;

      final isActive = (activeSourceId.isNotEmpty && activeSourceId != 'auto')
          ? r.id == activeSourceId
          : r.id == activeRuleId && out.isEmpty;
      out.add({
        'id': r.id,
        'value': r.id,
        'label': r.title,
        'title': r.title,
        'group': '扩展兼容源',
        'badge': isMounted
            ? '已挂载 · 扩展'
            : (tier == HikerCompatTier.compatible ? '扩展兼容' : '实验兼容'),
        'statusText': isActive
            ? '当前使用'
            : (tier == HikerCompatTier.compatible ? '四段式兼容' : '部分兼容'),
        'active': isActive,
        'url': r.url,
        'metricLeft': '扩展规则',
        'metricRight': 'v${r.version}',
      });
    }

    out.sort((a, b) {
      final ia = _groupOrder.indexOf('${a['group'] ?? ''}');
      final ib = _groupOrder.indexOf('${b['group'] ?? ''}');
      final oa = ia >= 0 ? ia : 99;
      final ob = ib >= 0 ? ib : 99;
      return oa.compareTo(ob);
    });

    if (out.isEmpty) {
      out.add(const {
        'id': 'whitebox-empty',
        'title': '待接入白盒源',
        'badge': '纯净模式',
        'statusText': '点击右上角 + 添加源，或在设置挂载扩展规则',
        'active': false,
        'url': '',
        'metricLeft': '-',
        'metricRight': '-',
      });
    }
    return out;
  }

  static Future<T> _safe<T>(Future<T> Function() fn, T fallback) async {
    try {
      return await fn();
    } catch (_) {
      return fallback;
    }
  }
}
