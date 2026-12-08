part of 'agent_rule_query_handlers.dart';

extension AgentRuleLegacySave on AgentRuleQueryHandlers {
  Future<AgentResult> saveRuleLegacy(Map<String, dynamic> args) async {
    final rawRule = AgentRuleQueryHandlers._decodeRuleInput(args['rule']) ?? (args.containsKey('title') ? args : null);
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
      final firstMsg =
          validation.errors.isNotEmpty ? validation.errors.first.message : validation.warnings.first.message;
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
      final firstMsg =
          validation.errors.isNotEmpty ? validation.errors.first.message : validation.warnings.first.message;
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
        (title.isEmpty ? null : rules.cast<HikerRule?>().firstWhere((r) => r?.title == title, orElse: () => null));
  }

  static Future<HikerRule> _defaultPersistRule(HikerRule rule) async {
    await AppDatabase.instance.insertOrUpdateRule(rule);
    RuleImportService.changeNotifier.notifyRuleChanged();
    return rule;
  }
}
