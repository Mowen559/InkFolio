part of 'agent_rule_query_handlers.dart';

extension AgentRuleWorkflow on AgentRuleQueryHandlers {
  Future<Map<String, dynamic>> authoringRuntime() async {
    final provider = dataSource.queryAuthoringRuntime;
    return provider != null
        ? await provider()
        : AuthoringRuntime.describe(
            hiker: dataSource.executeDraftRun != null, deepApp: dataSource.executeDeepAppPipeline != null);
  }

  Future<AgentResult> saveRule(Map<String, dynamic> args) async {
    final repository = dataSource.ruleCommitRepository;
    if (repository == null) return AgentResult.error('SAVE_REPOSITORY_UNAVAILABLE', '未配置支持原子提交的规则库');
    try {
      return AgentResult.ok(data: await RuleSafeSave(repository, runs).save(args));
    } on AuthoringFailure catch (e) {
      return AgentResult.error(e.code, e.message, data: e.data);
    }
  }

  Future<AgentResult> patchRuleDraft(Map<String, dynamic> args) async {
    try {
      final rule = RuleContent.decode(args['rule']);
      if (rule == null || args['ops'] is! List) return AgentResult.error('INVALID_ARGS', 'rule 与 ops 不能为空');
      return AgentResult.ok(
          data: RuleDraftPatch.apply(rule, args['baseContentHash']?.toString() ?? '', args['ops'] as List));
    } on AuthoringFailure catch (e) {
      return AgentResult.error(e.code, e.message, data: e.data);
    }
  }

  Future<AgentResult> testRuleDraft(Map<String, dynamic> args) async {
    try {
      var rule = RuleContent.decode(args['rule']);
      if (rule == null) {
        final loaded = await getRule(args);
        if (!loaded.isOk) return loaded;
        rule = RuleContent.decode(loaded.data['rule']);
      }
      if (rule == null) return AgentResult.error('INVALID_ARGS', '缺少有效规则');
      final result = await RuleVerification(runs).run(
          rule: rule,
          args: args,
          runtime: await authoringRuntime(),
          execute: (options) async {
            final result = await testRuleDraftRaw(options);
            if (!result.isOk) throw AuthoringFailure(result.errorCode ?? 'EXECUTION_FAILED', result.message ?? '试跑失败');
            return Map<String, dynamic>.from(result.data as Map);
          });
      return AgentResult.ok(data: result);
    } on AuthoringFailure catch (e) {
      return AgentResult.error(e.code, e.message, data: e.data);
    }
  }
}
