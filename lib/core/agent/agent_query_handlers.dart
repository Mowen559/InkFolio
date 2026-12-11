import '../../domain/models/rule.dart';
import '../../presentation/pages/search/search_engine_controller.dart';
import '../database/app_database.dart';
import '../engine/hiker_debug_console.dart';
import '../market/rule_import_service.dart';
import '../rules/deep_app_draft_runner.dart';
import '../rules/authoring/authoring_runtime.dart';
import '../rules/authoring/rule_commit_repository.dart';
import 'rule_authoring_persistence.dart';
import '../rules/hiker_rule_draft_runner.dart';
import '../logging/error_log_mcp_reader.dart';
import '../logging/error_log_service.dart';
import 'agent_context_registry.dart';
import 'agent_fuzzy_matcher.dart';
import 'agent_models.dart';

/// 抽象数据源适配器（便于生产接 AppDatabase 与单元测试注入隔离数据）
class AgentDataSource {
  final Future<List<HikerRule>> Function() loadRules;
  final Future<List<Map<String, dynamic>>> Function({int limit}) loadHistory;
  final Future<List<Map<String, dynamic>>> Function() loadFavorites;
  final Future<List<Map<String, dynamic>>> Function({
    required List<HikerRule> rules,
    required String keyword,
    required int limit,
  }) executeHeadlessSearch;
  final Future<HikerRule> Function(HikerRule rule)? saveRule;
  final RuleCommitRepository? ruleCommitRepository;
  final Future<Map<String, dynamic>> Function()? queryAuthoringRuntime;
  final Future<HikerRuleDraftRunResult> Function({
    required HikerRule rule,
    required HikerDraftEntry entry,
    String? targetUrl,
    String keyword,
    String? pagePath,
    int page,
    Duration timeout,
  })? executeDraftRun;
  final DeepAppPipelineSandboxExecutor? executeDeepAppPipeline;
  final List<HikerDebugLogEntry> Function({String? ruleTitle, int limit})? loadDebugLogs;
  final Future<({int statusCode, String finalUrl, String html})> Function({
    required String url,
    required String mode,
    Map<String, String> headers,
  })? inspectTargetPage;
  final Future<void> Function(String url, String reason)? onManualVerificationNeeded;

  const AgentDataSource({
    required this.loadRules,
    required this.loadHistory,
    required this.loadFavorites,
    required this.executeHeadlessSearch,
    this.saveRule,
    this.ruleCommitRepository,
    this.queryAuthoringRuntime,
    this.executeDraftRun,
    this.executeDeepAppPipeline,
    this.loadDebugLogs,
    this.inspectTargetPage,
    this.onManualVerificationNeeded,
  });

  List<HikerDebugLogEntry> fetchDebugLogs({String? ruleTitle, int limit = 50}) {
    if (loadDebugLogs != null) {
      return loadDebugLogs!(ruleTitle: ruleTitle, limit: limit);
    }
    var entries = HikerDebugConsole.instance.entries;
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      entries = entries.where((e) => e.ruleTitle == ruleTitle).toList();
    }
    if (entries.length <= limit) return entries;
    return entries.sublist(entries.length - limit);
  }

  factory AgentDataSource.fromAppDatabase() => AgentDataSource(
        queryAuthoringRuntime: AuthoringRuntime.probe,
        ruleCommitRepository: RuleAuthoringPersistence.create(AppDatabase.instance),
        loadRules: () => AppDatabase.instance.getAllRules(),
        loadHistory: ({int limit = 50}) => AppDatabase.instance.getHistoryList(limit: limit),
        loadFavorites: () => AppDatabase.instance.getAllFavorites(),
        executeHeadlessSearch: _defaultHeadlessSearch,
        saveRule: (rule) async {
          await AppDatabase.instance.insertOrUpdateRule(rule);
          RuleImportService.changeNotifier.notifyRuleChanged();
          return rule;
        },
        executeDraftRun: ({
          required HikerRule rule,
          required HikerDraftEntry entry,
          String? targetUrl,
          String keyword = '',
          String? pagePath,
          int page = 1,
          Duration timeout = const Duration(seconds: 25),
        }) =>
            HikerRuleDraftRunner.runDraft(
          rule: rule,
          entry: entry,
          targetUrl: targetUrl,
          keyword: keyword,
          pagePath: pagePath,
          page: page,
          timeout: timeout,
        ),
      );

  static Future<List<Map<String, dynamic>>> _defaultHeadlessSearch({
    required List<HikerRule> rules,
    required String keyword,
    required int limit,
  }) async {
    final controller = SearchEngineController();
    final searchable = controller.getSearchableRules(rules);
    final targets = searchable.take(6).toList();
    if (targets.isEmpty) return const [];

    try {
      await controller.executeConcurrentSearch(
        targetRules: targets,
        keyword: keyword,
        epoch: controller.currentEpoch,
        isMounted: () => true,
        onResultsUpdated: () {},
      );
      final agg = controller.ruleResultsMap['aggregate'] ?? const [];
      return agg.take(limit).map((item) {
        final srcRule = controller.itemRuleMap[item];
        return {
          'title': item.title,
          'desc': item.desc ?? '',
          'pic': item.img ?? '',
          'url': item.url ?? '',
          'ruleTitle': srcRule?.title ?? '',
        };
      }).toList();
    } finally {
      controller.dispose();
    }
  }
}

/// 只读无头查询处理器（严禁触发任何路由跳转或修改 UI 状态）
class AgentQueryHandlers {
  final AgentContextRegistry registry;
  final AgentDataSource dataSource;
  final ErrorLogService? errorLogService;

  const AgentQueryHandlers({
    required this.registry,
    required this.dataSource,
    this.errorLogService,
  });

  Future<AgentResult> getAppContext() async {
    final snapshot = registry.toContextSnapshot();
    snapshot['logs'] = ErrorLogMcpReader.buildPathSummary(
      errorLogService ?? ErrorLogService.instance,
    );
    return AgentResult.ok(data: snapshot);
  }

  Future<AgentResult> getErrorLogs(Map<String, dynamic> args) async {
    try {
      final rawTail = args['tailLines'];
      final tailLines = rawTail is int ? rawTail : int.tryParse(rawTail?.toString() ?? '');
      final data = ErrorLogMcpReader.readLogs(
        service: errorLogService ?? ErrorLogService.instance,
        date: args['date']?.toString(),
        tailLines: tailLines,
        keyword: args['keyword']?.toString(),
      );
      return AgentResult.ok(data: data);
    } on FormatException catch (e) {
      return AgentResult.error(AgentErrorCode.invalidArgs, e.message);
    }
  }

  Future<AgentResult> listRules(Map<String, dynamic> args) async {
    final query = args['query']?.toString().trim() ?? '';
    final group = args['group']?.toString().trim() ?? '';
    final limit = _parseLimit(args['limit'], fallback: 30);

    var rules = await dataSource.loadRules();
    if (group.isNotEmpty) {
      rules = rules.where((r) => (r.group ?? '默认').trim() == group).toList();
    }
    if (query.isNotEmpty) {
      final ranked = AgentFuzzyMatcher.rankCandidates(
        items: rules,
        query: query,
        titleOf: (r) => r.title,
      );
      rules = ranked.map((e) => e.item).toList();
    }

    final items = rules.take(limit).map((r) {
      final searchable = (r.searchUrl?.trim().isNotEmpty ?? false) || (r.searchFind?.trim().isNotEmpty ?? false);
      return {
        'id': r.id,
        'title': r.title,
        'kind': r.isDeepApp ? 'deep_app' : 'hiker',
        'group': (r.group ?? '默认').trim(),
        'searchable': searchable,
      };
    }).toList();
    return AgentResult.ok(data: {'rules': items, 'total': rules.length});
  }

  Future<AgentResult> searchMedia(
    Map<String, dynamic> args, {
    AgentChannelMode channelMode = AgentChannelMode.interactive,
  }) async {
    final keyword = args['keyword']?.toString().trim() ?? '';
    if (keyword.isEmpty) {
      return AgentResult.error(AgentErrorCode.invalidArgs, '缺少搜索关键词 keyword');
    }
    final ruleTitle = args['ruleTitle']?.toString().trim() ?? '';
    final limit = _parseLimit(args['limit'], fallback: 20);

    final allRules = await dataSource.loadRules();
    var targetRules = allRules;
    if (ruleTitle.isNotEmpty) {
      final ranked = AgentFuzzyMatcher.rankCandidates(
        items: allRules,
        query: ruleTitle,
        titleOf: (r) => r.title,
      );
      if (ranked.isEmpty) {
        return AgentResult.error(AgentErrorCode.notFound, '未找到小程序: $ruleTitle');
      }
      if (channelMode == AgentChannelMode.interactive && AgentFuzzyMatcher.isAmbiguous(ranked)) {
        return AgentResult.ambiguous(
          candidates: ranked.take(5).map((c) => {'id': c.item.id, 'title': c.item.title, 'score': c.score}).toList(),
        );
      }
      targetRules = [ranked.first.item];
    }

    final results = await dataSource.executeHeadlessSearch(
      rules: targetRules,
      keyword: keyword,
      limit: limit,
    );
    return AgentResult.ok(data: {'keyword': keyword, 'results': results});
  }

  Future<AgentResult> listHistory(Map<String, dynamic> args) async {
    final query = args['query']?.toString().trim() ?? '';
    final limit = _parseLimit(args['limit'], fallback: 20);
    var rows = await dataSource.loadHistory(limit: 100);
    if (query.isNotEmpty) {
      final ranked = AgentFuzzyMatcher.rankCandidates(
        items: rows,
        query: query,
        titleOf: (row) => row['series_title']?.toString() ?? '',
      );
      rows = ranked.map((e) => e.item).toList();
    }
    return AgentResult.ok(data: {
      'history': rows.take(limit).map((r) => Map<String, dynamic>.from(r)).toList(),
    });
  }

  Future<AgentResult> listFavorites(Map<String, dynamic> args) async {
    final query = args['query']?.toString().trim() ?? '';
    final limit = _parseLimit(args['limit'], fallback: 20);
    var rows = await dataSource.loadFavorites();
    if (query.isNotEmpty) {
      final ranked = AgentFuzzyMatcher.rankCandidates(
        items: rows,
        query: query,
        titleOf: (row) => row['title']?.toString() ?? '',
      );
      rows = ranked.map((e) => e.item).toList();
    }
    return AgentResult.ok(data: {
      'favorites': rows.take(limit).map((r) => Map<String, dynamic>.from(r)).toList(),
    });
  }

  static int _parseLimit(dynamic raw, {required int fallback}) {
    final val = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (val == null || val <= 0) return fallback;
    return val > 100 ? 100 : val;
  }
}
