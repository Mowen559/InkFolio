part of 'agent_rule_query_handlers.dart';

extension AgentRuleRawRun on AgentRuleQueryHandlers {
  Future<AgentResult> testRuleDraftRaw(Map<String, dynamic> args) async {
    final rawRule = AgentRuleQueryHandlers._decodeRuleInput(args['rule']);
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
        deepAppMap = AgentRuleQueryHandlers._decodeRuleInput(resolved.rule!.sourceJson);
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
        state: AgentRuleQueryHandlers._decodeRuleInput(args['state']),
        env: AgentRuleQueryHandlers._decodeRuleInput(args['env']),
        params: AgentRuleQueryHandlers._decodeRuleInput(args['params']),
        route: AgentRuleQueryHandlers._decodeRuleInput(args['route']),
        sandboxExecutor: dataSource.executeDeepAppPipeline,
      );
      return AgentResult.ok(data: out);
    }

    final entry = HikerRuleDraftRunner.parseEntry(args['entry']?.toString());
    final keyword = args['keyword']?.toString() ?? '';
    final targetUrl = args['targetUrl']?.toString();
    final pagePath = args['pagePath']?.toString();
    final page = AgentRuleQueryHandlers._parsePositiveInt(args['page'], fallback: 1);
    final timeoutMs = AgentRuleQueryHandlers._parsePositiveInt(args['timeoutMs'], fallback: 25000).clamp(2000, 60000);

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
}
