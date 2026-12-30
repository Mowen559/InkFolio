import '../ui_assets/ui_asset_guide.dart';
import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../market/rule_import_service.dart';
import '../rules/deep_app_dev_guide.dart';
import '../rules/deep_app_draft_runner.dart';
import '../rules/deep_app_rule_generator.dart';
import '../rules/deep_app_rule_validator.dart';
import '../rules/hiker_rule_dev_guide.dart';
import '../rules/hiker_rule_draft_runner.dart';
import '../rules/hiker_rule_normalizer.dart';
import '../rules/hiker_rule_validator.dart';
import 'agent_fuzzy_matcher.dart';
import 'agent_models.dart';
import 'agent_query_handlers.dart';
import 'host_capability_catalog.dart';
import '../rules/authoring/authoring_report.dart';
import '../rules/authoring/authoring_runtime.dart';
import '../rules/authoring/authoring_output.dart';
import '../rules/authoring/authoring_run_store.dart';
import '../rules/authoring/rule_content.dart';
import '../rules/authoring/rule_draft_patch.dart';
import '../rules/authoring/rule_verification.dart';
import '../rules/authoring/rule_safe_save.dart';
import '../rules/authoring/rule_editable.dart';
import '../rules/authoring/authoring_guide.dart';
part 'agent_rule_raw_run_part.dart';
part 'agent_rule_legacy_save_part.dart';
part 'agent_rule_workflow_part.dart';

/// 面向规则作者与 AI Agent 的双轨规则（Hiker / DeepApp）读写、校验、试跑与日志处理器
class AgentRuleQueryHandlers {
  final AgentDataSource dataSource;

  final AuthoringRunStore runs;
  AgentRuleQueryHandlers(
      {required this.dataSource, AuthoringRunStore? runStore})
      : runs = runStore ?? AuthoringRunStore.instance;

  Future<AgentResult> getRule(Map<String, dynamic> args) async {
    final id = args['id']?.toString().trim() ?? '';
    final title = args['title']?.toString().trim() ?? '';
    if (id.isEmpty && title.isEmpty) {
      return AgentResult.error(AgentErrorCode.invalidArgs, '请提供规则 title 或 id');
    }

    final resolved = await _findRule(id: id, title: title);
    if (resolved.error != null) return resolved.error!;
    if (resolved.ambiguousCandidates != null) {
      return AgentResult.ambiguous(candidates: resolved.ambiguousCandidates!);
    }

    final rule = resolved.rule!;
    if (rule.isDeepApp) {
      final decoded = _decodeRuleInput(rule.sourceJson);
      if (decoded != null) {
        decoded['group'] = rule.group ?? '默认';
        final rawPipelines = decoded['pipelines'] is Map
            ? (decoded['pipelines'] as Map).keys.toList()
            : const [];
        final rawPages = decoded['pages'] is Map
            ? (decoded['pages'] as Map).keys.toList()
            : const [];
        return AgentResult.ok(data: {
          'ruleKind': 'deep_app',
          'id': rule.id,
          'title': rule.title,
          'group': (rule.group ?? '默认').trim(),
          'rule': decoded,
          ...AuthoringReport.identity(decoded),
          'targetRuleId': rule.id,
          'pipelines': rawPipelines,
          'pageKeys': rawPages,
        });
      }
    }

    final editableRule = RuleEditable.project(rule);
    return AgentResult.ok(data: {
      'ruleKind': 'hiker',
      'id': rule.id,
      'targetRuleId': rule.id,
      ...AuthoringReport.identity(editableRule),
      'rule': editableRule,
      'pages': HikerRuleNormalizer.parsePages(rule.pages)
          .map((p) => p.toJson())
          .toList(),
    });
  }

  Future<AgentResult> validateRule(Map<String, dynamic> args) async {
    final rawRule = _decodeRuleInput(args['rule']);
    Map<String, dynamic>? targetMap = rawRule;

    if (targetMap == null) {
      final id = args['id']?.toString().trim() ?? '';
      final title = args['title']?.toString().trim() ?? '';
      if (id.isEmpty && title.isEmpty) {
        return AgentResult.error(
            AgentErrorCode.invalidArgs, '请传入待校验的 rule 对象，或指定 title / id');
      }
      final resolved = await _findRule(id: id, title: title);
      if (resolved.error != null) return resolved.error!;
      if (resolved.ambiguousCandidates != null) {
        return AgentResult.ambiguous(candidates: resolved.ambiguousCandidates!);
      }
      final rule = resolved.rule!;
      targetMap = rule.isDeepApp
          ? (_decodeRuleInput(rule.sourceJson) ?? {'kind': 'DeepApp'})
          : RuleEditable.project(rule);
    }

    return AgentResult.ok(data: AuthoringReport.validate(targetMap));
  }

  Future<AgentResult> getRuleDebugLogs(Map<String, dynamic> args) async {
    final runId = (args['runId'] ?? args['requestId'])?.toString();
    if (runId != null) {
      return AgentResult.ok(
          data: runs.query(runId,
              cursor: int.tryParse('${args['cursor']}') ?? 0,
              limit: int.tryParse('${args['limit']}') ?? 50));
    }
    final ruleTitle = args['ruleTitle']?.toString().trim();
    final limit = _parsePositiveInt(args['limit'], fallback: 50).clamp(1, 200);

    final entries = dataSource.fetchDebugLogs(
      ruleTitle: (ruleTitle != null && ruleTitle.isNotEmpty) ? ruleTitle : null,
      limit: limit,
    );

    return AgentResult.ok(data: {
      'count': entries.length,
      'logs': entries
          .map((e) => {
                'timestamp': e.timestamp.toIso8601String(),
                'ruleTitle': e.ruleTitle,
                'level': e.level,
                'message': AuthoringOutput.redact(e.message),
                'formatted': AuthoringOutput.redact(e.formatLine()),
              })
          .toList(),
    });
  }

  Future<AgentResult> getRuleDevGuide(Map<String, dynamic> args) async {
    final topic = (args['topic']?.toString() ?? 'all').trim().toLowerCase();
    final version = (args['version']?.toString() ?? 'all').trim().toLowerCase();
    if (!['all', 'v1', 'v2', 'v3', 'v4'].contains(version)) {
      return AgentResult.error('VERSION_UNSUPPORTED', '不支持的 DSL 协议版本');
    }
    if (topic == 'ui_assets') return AgentResult.ok(data: UiAssetGuide.data());
    if (topic == 'deep_app' || topic == 'deepapp' || topic == 'deep_dsl') {
      return AgentResult.ok(data: DeepAppDevGuide.toGuideMap(version: version));
    }
    if (topic == 'host_capabilities') {
      return AgentResult.ok(data: HostCapabilityCatalog.query());
    }
    if (topic == 'ui_kit') {
      return AgentResult.ok(data: HostCapabilityCatalog.query(category: 'ui'));
    }
    final payload = HikerRuleDevGuide.toGuidePayload(topic: topic);
    payload['authoring'] = AuthoringGuide.metadata();
    if (topic.isEmpty || topic == 'all') {
      payload['deepApp'] = DeepAppDevGuide.toGuideMap(version: version);
      payload['hostCapabilities'] = HostCapabilityCatalog.query();
    } else if (topic == 'examples') {
      payload['deepAppExamples'] =
          DeepAppDevGuide.toGuideMap(version: version)['examples'];
    }
    return AgentResult.ok(data: payload);
  }

  Future<AgentResult> generateDeepApp(Map<String, dynamic> args) async {
    if (args['version'] != null && !['v1', 'v2', 'v3', 'v4'].contains(args['version'])) {
      return AgentResult.error('VERSION_UNSUPPORTED', '不支持的 DSL 协议版本');
    }
    final hikerMap = _decodeRuleInput(args['hikerRule']);
    final generated = DeepAppRuleGenerator.generate(
      version: args['version']?.toString() ?? 'v4',
      mode: args['mode']?.toString() ?? 'json',
      title: args['title']?.toString() ?? '快速采集应用',
      url: args['url']?.toString() ??
          r'https://example.com/api/list?page=${state.page}',
      listPath: args['listPath']?.toString() ?? 'list',
      itemSelector: args['itemSelector']?.toString() ?? 'a',
      recipe: args['styleRecipe']?.toString() ?? 'editorial',
      hikerRule: hikerMap,
    );
    final generatedRule = Map<String, dynamic>.from(generated['rule'] as Map);
    final app = Map<String, dynamic>.from(generatedRule['app'] as Map);
    if (args['targetRuleId'] != null) {
      final existing = await getRule({'id': args['targetRuleId']});
      if (!existing.isOk) return existing;
      if (existing.data['ruleKind'] != 'deep_app') {
        return AgentResult.error('IDENTITY_CHANGE', '目标不是 DeepApp');
      }
      app['id'] = existing.data['rule']['app']['id'];
      generatedRule['group'] = args['group'] ?? existing.data['group'];
      generatedRule['app'] = app;
      generated['rule'] = generatedRule;
    }
    final generatedId = app['id']?.toString() ?? '';
    if (args['targetRuleId'] == null &&
        generatedId.startsWith('app-') &&
        int.tryParse(generatedId.substring(4)) != null) {
      app['id'] = 'app-${RuleContent.hash({
        ...args
      }..remove('idempotencyKey')).substring(7, 23)}';
      generatedRule['app'] = app;
      generated['rule'] = generatedRule;
    }
    generated.addAll(AuthoringReport.identity(
        Map<String, dynamic>.from(generated['rule'] as Map)));
    if (args['save'] == true) {
      final saved = await saveRule({
        ...args,
        'rule': generated['rule'],
        if (args['group'] != null) 'group': args['group'],
      });
      if (saved.status != AgentResultStatus.ok) return saved;
      return AgentResult.ok(data: {...generated, 'saved': saved.data});
    }
    return AgentResult.ok(data: generated);
  }

  Future<AgentResult> listHostCapabilities(Map<String, dynamic> args) async {
    final category = args['category']?.toString() ?? 'all';
    if (category == 'ui_assets') {
      return AgentResult.ok(data: HostCapabilityCatalog.queryAssets(args));
    }
    if (category == 'authoring') {
      return AgentResult.ok(data: await authoringRuntime());
    }
    final query = args['query']?.toString() ?? '';
    return AgentResult.ok(data: {
      ...HostCapabilityCatalog.query(category: category, query: query),
      if (category == 'all') 'authoring': await authoringRuntime()
    });
  }

  Future<
      ({
        HikerRule? rule,
        AgentResult? error,
        List<Map<String, dynamic>>? ambiguousCandidates
      })> _findRule({
    required String id,
    required String title,
  }) async {
    final all = await dataSource.loadRules();
    if (id.isNotEmpty) {
      final matched = all
          .cast<HikerRule?>()
          .firstWhere((r) => r?.id == id, orElse: () => null);
      if (matched != null) {
        return (rule: matched, error: null, ambiguousCandidates: null);
      }
      if (title.isEmpty) {
        return (
          rule: null,
          error: AgentResult.error(AgentErrorCode.notFound, '未找到 id=$id 的规则'),
          ambiguousCandidates: null,
        );
      }
    }

    final exact = all
        .cast<HikerRule?>()
        .firstWhere((r) => r?.title == title, orElse: () => null);
    if (exact != null) {
      return (rule: exact, error: null, ambiguousCandidates: null);
    }

    final ranked = AgentFuzzyMatcher.rankCandidates(
      items: all,
      query: title,
      titleOf: (r) => r.title,
    );
    if (ranked.isEmpty) {
      return (
        rule: null,
        error: AgentResult.error(AgentErrorCode.notFound, '未找到匹配规则: $title'),
        ambiguousCandidates: null,
      );
    }
    if (AgentFuzzyMatcher.isAmbiguous(ranked)) {
      return (
        rule: null,
        error: null,
        ambiguousCandidates: ranked
            .take(5)
            .map((c) =>
                {'id': c.item.id, 'title': c.item.title, 'score': c.score})
            .toList(),
      );
    }
    return (rule: ranked.first.item, error: null, ambiguousCandidates: null);
  }

  static Map<String, dynamic>? _decodeRuleInput(dynamic raw) {
    if (raw == null) return null;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  static int _parsePositiveInt(dynamic raw, {required int fallback}) {
    final val = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (val == null || val <= 0) return fallback;
    return val;
  }
}
