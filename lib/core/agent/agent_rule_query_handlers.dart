import 'dart:convert';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../market/rule_import_service.dart';
import '../rules/deep_app_dev_guide.dart';
import '../rules/deep_app_draft_runner.dart';
import '../rules/deep_app_rule_validator.dart';
import '../rules/hiker_rule_dev_guide.dart';
import '../rules/hiker_rule_draft_runner.dart';
import '../rules/hiker_rule_normalizer.dart';
import '../rules/hiker_rule_validator.dart';
import 'agent_fuzzy_matcher.dart';
import 'agent_models.dart';
import 'agent_query_handlers.dart';
import 'host_capability_catalog.dart';

/// 面向规则作者与 AI Agent 的双轨规则（Hiker / DeepApp）读写、校验、试跑与日志处理器
class AgentRuleQueryHandlers {
  final AgentDataSource dataSource;

  const AgentRuleQueryHandlers({required this.dataSource});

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
        final rawPipelines = decoded['pipelines'] is Map ? (decoded['pipelines'] as Map).keys.toList() : const [];
        final rawPages = decoded['pages'] is Map ? (decoded['pages'] as Map).keys.toList() : const [];
        return AgentResult.ok(data: {
          'ruleKind': 'deep_app',
          'id': rule.id,
          'title': rule.title,
          'group': (rule.group ?? '默认').trim(),
          'rule': decoded,
          'pipelines': rawPipelines,
          'pageKeys': rawPages,
        });
      }
    }

    return AgentResult.ok(data: {
      'ruleKind': 'hiker',
      'rule': HikerRuleNormalizer.toEditableJsonMap(rule, includeId: true),
      'pages': HikerRuleNormalizer.parsePages(rule.pages).map((p) => p.toJson()).toList(),
    });
  }

  Future<AgentResult> validateRule(Map<String, dynamic> args) async {
    final rawRule = _decodeRuleInput(args['rule']);
    Map<String, dynamic>? targetMap = rawRule;

    if (targetMap == null) {
      final id = args['id']?.toString().trim() ?? '';
      final title = args['title']?.toString().trim() ?? '';
      if (id.isEmpty && title.isEmpty) {
        return AgentResult.error(AgentErrorCode.invalidArgs, '请传入待校验的 rule 对象，或指定 title / id');
      }
      final resolved = await _findRule(id: id, title: title);
      if (resolved.error != null) return resolved.error!;
      if (resolved.ambiguousCandidates != null) {
        return AgentResult.ambiguous(candidates: resolved.ambiguousCandidates!);
      }
      final rule = resolved.rule!;
      targetMap = rule.isDeepApp
          ? (_decodeRuleInput(rule.sourceJson) ?? {'kind': 'DeepApp'})
          : HikerRuleNormalizer.toEditableJsonMap(rule, includeId: true);
    }

    if (DeepAppDraftRunner.isDeepAppPayload(targetMap)) {
      final validation = DeepAppRuleValidator.validatePackageMap(targetMap);
      final appName = targetMap['app'] is Map ? targetMap['app']['name']?.toString() : '';
      return AgentResult.ok(data: {
        ...validation.toJson(),
        'ruleKind': 'deep_app',
        'normalizedTitle': appName ?? '',
      });
    }

    final normalized = HikerRuleNormalizer.normalizeFromMap(
      targetMap,
      generateIdIfMissing: false,
    );
    final validation = HikerRuleValidator.validateMap(normalized.normalizedMap);
    return AgentResult.ok(data: {
      ...validation.toJson(),
      'ruleKind': 'hiker',
      'normalizedTitle': normalized.rule.title,
    });
  }

  Future<AgentResult> testRuleDraft(Map<String, dynamic> args) async {
    final rawRule = _decodeRuleInput(args['rule']);
    Map<String, dynamic>? deepAppMap;
    HikerRule? targetRule;

    if (rawRule != null) {
      if (DeepAppDraftRunner.isDeepAppPayload(rawRule)) {
        deepAppMap = rawRule;
      } else {
        targetRule = HikerRuleNormalizer.normalizeFromMap(
          rawRule,
          generateIdIfMissing: false,
        ).rule;
      }
    } else {
      final id = args['id']?.toString().trim() ?? '';
      final title = args['title']?.toString().trim() ?? '';
      if (id.isEmpty && title.isEmpty) {
        return AgentResult.error(AgentErrorCode.invalidArgs, '请提供待试跑的 rule 草稿或指定 title / id');
      }
      final resolved = await _findRule(id: id, title: title);
      if (resolved.error != null) return resolved.error!;
      if (resolved.ambiguousCandidates != null) {
        return AgentResult.ambiguous(candidates: resolved.ambiguousCandidates!);
      }
      if (resolved.rule!.isDeepApp) {
        deepAppMap = _decodeRuleInput(resolved.rule!.sourceJson);
        if (deepAppMap == null) {
          return AgentResult.error(AgentErrorCode.executionFailed, 'DeepApp 规则缺少有效的 sourceJson 载荷');
        }
      } else {
        targetRule = resolved.rule!;
      }
    }

    if (deepAppMap != null) {
      final out = await DeepAppDraftRunner.runDraftPipeline(
        packageJson: deepAppMap,
        pipelineName: args['pipeline']?.toString(),
        state: _decodeRuleInput(args['state']),
        env: _decodeRuleInput(args['env']),
        params: _decodeRuleInput(args['params']),
        route: _decodeRuleInput(args['route']),
        sandboxExecutor: dataSource.executeDeepAppPipeline,
      );
      return AgentResult.ok(data: out);
    }

    final entry = HikerRuleDraftRunner.parseEntry(args['entry']?.toString());
    final keyword = args['keyword']?.toString() ?? '';
    final targetUrl = args['targetUrl']?.toString();
    final pagePath = args['pagePath']?.toString();
    final page = _parsePositiveInt(args['page'], fallback: 1);
    final timeoutMs = _parsePositiveInt(args['timeoutMs'], fallback: 25000).clamp(2000, 60000);

    final runner = dataSource.executeDraftRun ??
        ({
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
            );

    final runResult = await runner(
      rule: targetRule!,
      entry: entry,
      targetUrl: targetUrl,
      keyword: keyword,
      pagePath: pagePath,
      page: page,
      timeout: Duration(milliseconds: timeoutMs),
    );

    return AgentResult.ok(data: {'ruleKind': 'hiker', ...runResult.toJson()});
  }

  Future<AgentResult> getRuleDebugLogs(Map<String, dynamic> args) async {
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
                'message': e.message,
                'formatted': e.formatLine(),
              })
          .toList(),
    });
  }

  Future<AgentResult> getRuleDevGuide(Map<String, dynamic> args) async {
    final topic = (args['topic']?.toString() ?? 'all').trim().toLowerCase();
    if (topic == 'deep_app' || topic == 'deepapp' || topic == 'deep_dsl') {
      return AgentResult.ok(data: DeepAppDevGuide.toGuideMap());
    }
    if (topic == 'host_capabilities') {
      return AgentResult.ok(data: HostCapabilityCatalog.query());
    }
    if (topic == 'ui_kit') {
      return AgentResult.ok(data: HostCapabilityCatalog.query(category: 'ui'));
    }
    final payload = HikerRuleDevGuide.toGuidePayload(topic: topic);
    if (topic.isEmpty || topic == 'all') {
      payload['deepApp'] = DeepAppDevGuide.toGuideMap();
      payload['hostCapabilities'] = HostCapabilityCatalog.query();
    } else if (topic == 'examples') {
      payload['deepAppExamples'] = DeepAppDevGuide.toGuideMap()['examples'];
    }
    return AgentResult.ok(data: payload);
  }

  Future<AgentResult> listHostCapabilities(Map<String, dynamic> args) async {
    final category = args['category']?.toString() ?? 'all';
    final query = args['query']?.toString() ?? '';
    return AgentResult.ok(data: HostCapabilityCatalog.query(category: category, query: query));
  }

  Future<AgentResult> saveRule(Map<String, dynamic> args) async {
    final rawRule = _decodeRuleInput(args['rule']) ?? (args.containsKey('title') ? args : null);
    if (rawRule == null) {
      return AgentResult.error(AgentErrorCode.invalidArgs, '缺少有效的 rule JSON 对象');
    }

    final existingRules = await dataSource.loadRules();
    final strictWarnings = args['strictWarnings'] == true;

    if (DeepAppDraftRunner.isDeepAppPayload(rawRule)) {
      return _saveDeepAppRule(
        rawRule,
        existingRules: existingRules,
        groupOverride: args['group']?.toString(),
        strictWarnings: strictWarnings,
      );
    }

    final rawTitle = (rawRule['title'] ?? rawRule['rule_name'] ?? rawRule['name'] ?? '').toString().trim();
    final rawId = (rawRule['id'] ?? rawRule['rule_id'] ?? '').toString().trim();
    final existing = _matchExistingRule(existingRules, id: rawId, title: rawTitle);

    final normalized = HikerRuleNormalizer.normalizeFromMap(
      rawRule,
      existingId: existing?.id,
      generateIdIfMissing: true,
    );
    final validation = HikerRuleValidator.validateMap(normalized.normalizedMap);
    if (!validation.valid || (strictWarnings && validation.warnings.isNotEmpty)) {
      final firstMsg = validation.errors.isNotEmpty
          ? validation.errors.first.message
          : validation.warnings.first.message;
      return AgentResult.error(AgentErrorCode.invalidArgs, '规则校验未通过: $firstMsg');
    }

    final saveFn = dataSource.saveRule ?? _defaultPersistRule;
    final savedRule = await saveFn(normalized.rule);
    return AgentResult.ok(data: {
      'saved': true,
      'ruleKind': 'hiker',
      'updatedExisting': existing != null,
      'id': savedRule.id,
      'title': savedRule.title,
      'version': HikerRuleNormalizer.parseIntVersion(savedRule.version),
      'warnings': validation.warnings.map((w) => w.toJson()).toList(),
    });
  }

  Future<AgentResult> _saveDeepAppRule(
    Map<String, dynamic> rawMap, {
    required List<HikerRule> existingRules,
    String? groupOverride,
    required bool strictWarnings,
  }) async {
    final validation = DeepAppRuleValidator.validatePackageMap(rawMap);
    if (!validation.valid || (strictWarnings && validation.warnings.isNotEmpty)) {
      final firstMsg = validation.errors.isNotEmpty
          ? validation.errors.first.message
          : validation.warnings.first.message;
      return AgentResult.error(AgentErrorCode.invalidArgs, 'DeepApp 校验未通过: $firstMsg');
    }

    final appMeta = rawMap['app'] is Map ? Map<String, dynamic>.from(rawMap['app'] as Map) : const {};
    final appId = appMeta['id']?.toString().trim() ?? '';
    final appName = appMeta['name']?.toString().trim() ?? '';
    final existing = existingRules.cast<HikerRule?>().firstWhere(
          (r) => r != null && (r.url == 'deepapp://$appId' || r.title == appName),
          orElse: () => null,
        );

    final hostRule = DeepAppDraftRunner.wrapAsHostRule(
      rawMap,
      existingId: existing?.id,
      group: groupOverride,
      encodedSourceJson: jsonEncode(rawMap),
    );
    final saveFn = dataSource.saveRule ??
        (r) async {
          await _defaultPersistRule(r);
          await DslAppRepository.saveRawPackageJson(rawMap);
          return r;
        };
    final saved = await saveFn(hostRule);
    return AgentResult.ok(data: {
      'saved': true,
      'ruleKind': 'deep_app',
      'updatedExisting': existing != null,
      'id': saved.id,
      'appId': appId,
      'title': saved.title,
      'version': int.tryParse(saved.version) ?? 1,
      'warnings': validation.warnings.map((w) => w.toJson()).toList(),
    });
  }

  static HikerRule? _matchExistingRule(
    List<HikerRule> rules, {
    required String id,
    required String title,
  }) {
    HikerRule? existing;
    if (id.isNotEmpty) {
      existing = rules.cast<HikerRule?>().firstWhere((r) => r?.id == id, orElse: () => null);
    }
    return existing ??
        (title.isEmpty
            ? null
            : rules.cast<HikerRule?>().firstWhere((r) => r?.title == title, orElse: () => null));
  }

  static Future<HikerRule> _defaultPersistRule(HikerRule rule) async {
    await AppDatabase.instance.insertOrUpdateRule(rule);
    RuleImportService.changeNotifier.notifyRuleChanged();
    return rule;
  }

  Future<({HikerRule? rule, AgentResult? error, List<Map<String, dynamic>>? ambiguousCandidates})> _findRule({
    required String id,
    required String title,
  }) async {
    final all = await dataSource.loadRules();
    if (id.isNotEmpty) {
      final matched = all.cast<HikerRule?>().firstWhere((r) => r?.id == id, orElse: () => null);
      if (matched != null) return (rule: matched, error: null, ambiguousCandidates: null);
      if (title.isEmpty) {
        return (
          rule: null,
          error: AgentResult.error(AgentErrorCode.notFound, '未找到 id=$id 的规则'),
          ambiguousCandidates: null,
        );
      }
    }

    final exact = all.cast<HikerRule?>().firstWhere((r) => r?.title == title, orElse: () => null);
    if (exact != null) return (rule: exact, error: null, ambiguousCandidates: null);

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
            .map((c) => {'id': c.item.id, 'title': c.item.title, 'score': c.score})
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
