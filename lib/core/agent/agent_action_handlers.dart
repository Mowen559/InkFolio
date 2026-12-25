import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../dsl/dsl_lan_preview_handler.dart';
import '../browser/hiker_browser_service.dart';
import '../rules/hiker_draft_hot_reload_bus.dart';
import '../rules/authoring/authoring_preview.dart';
import 'agent_context_registry.dart';
import '../history/history_replay_service.dart';
import 'agent_fuzzy_matcher.dart';
import 'agent_models.dart';
import 'agent_rule_preview_handlers.dart';
import 'app_command_bus.dart';

/// 注册客户端 UI 导航与交互动作处理器到统一动作总线
void registerDefaultAgentActions({
  required AppCommandBus bus,
  required GlobalKey<NavigatorState> navigatorKey,
}) {
  final handlers = _AgentUiActionHandlers(
    bus: bus,
    navigatorKey: navigatorKey,
  );
  bus.manualVerificationHandler = (url, reason) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    unawaited(
      HikerBrowserService.instance.openCaptchaModal(
        ctx,
        url: url,
        title: '人工验证 / 登录授权',
      ),
    );
  };
  bus.registerActionHandlers({
    'open_search': handlers.handleOpenSearch,
    'switch_rule': handlers.handleSwitchRule,
    'scroll_view': handlers.handleScrollView,
    'navigate': handlers.handleNavigate,
    'play_episode': handlers.handlePlayEpisode,
    'toggle_favorite': handlers.handleToggleFavorite,
    'resume_history': handlers.handleResumeHistory,
    'open_rule_editor': handlers.handleOpenRuleEditor,
    'preview_deep_app': handlers.handlePreviewDeepApp,
    'preview_rule_draft': handlers.handlePreviewRuleDraft,
  });
}

class _AgentUiActionHandlers {
  final AppCommandBus bus;
  final GlobalKey<NavigatorState> navigatorKey;

  const _AgentUiActionHandlers({
    required this.bus,
    required this.navigatorKey,
  });

  NavigatorState? get _nav => navigatorKey.currentState;
  AgentContextRegistry get _registry => bus.registry;

  void _showDirectToast(String message) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.maybeOf(ctx)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
  }

  List<Map<String, dynamic>> _ruleCandidates(List<ScoredCandidate<HikerRule>> ranked) =>
      ranked.take(5).map((c) => {'id': c.item.id, 'title': c.item.title, 'score': c.score}).toList();

  Future<AgentResult> handleOpenSearch(AgentInvocation inv) async {
    final keyword = inv.args['keyword']?.toString().trim() ?? '';
    final ruleTitle = inv.args['ruleTitle']?.toString().trim() ?? '';
    HikerRule? targetRule;

    if (ruleTitle.isNotEmpty) {
      final rules = await bus.dataSource.loadRules();
      final ranked = AgentFuzzyMatcher.rankCandidates(items: rules, query: ruleTitle, titleOf: (r) => r.title);
      if (ranked.isEmpty) return AgentResult.error(AgentErrorCode.notFound, '未找到小程序: $ruleTitle');
      if (inv.channelMode == AgentChannelMode.interactive && AgentFuzzyMatcher.isAmbiguous(ranked)) {
        return AgentResult.ambiguous(candidates: _ruleCandidates(ranked));
      }
      targetRule = ranked.first.item;
    }

    _nav?.pushNamed('/search', arguments: {
      if (targetRule != null) 'rule': targetRule,
      if (keyword.isNotEmpty) 'initialKeyword': keyword,
    });
    return AgentResult.ok(data: {'keyword': keyword, 'ruleTitle': targetRule?.title});
  }

  Future<AgentResult> handleSwitchRule(AgentInvocation inv) async {
    final name = inv.args['name']?.toString().trim() ?? '';
    if (name.isEmpty) return AgentResult.error(AgentErrorCode.invalidArgs, '缺少小程序名称 name');

    final rules = await bus.dataSource.loadRules();
    final ranked = AgentFuzzyMatcher.rankCandidates(items: rules, query: name, titleOf: (r) => r.title);
    if (ranked.isEmpty) return AgentResult.error(AgentErrorCode.notFound, '本地未导入匹配小程序: $name');

    final ambiguous = AgentFuzzyMatcher.isAmbiguous(ranked);
    if (ambiguous && inv.channelMode == AgentChannelMode.interactive) {
      return AgentResult.ambiguous(candidates: _ruleCandidates(ranked));
    }

    final target = ranked.first.item;
    _nav?.popUntil((route) => route.isFirst);
    final switched = await (_registry.findByRoute('/')?.onSwitchRule?.call(target.title) ?? Future.value(false));
    if (!switched) await AppDatabase.instance.setActiveRuleId(target.id);
    if (ambiguous && inv.channelMode == AgentChannelMode.direct) {
      _showDirectToast('已切换至「${target.title}」（匹配到多个近似规则）');
    }
    return AgentResult.ok(data: {'id': target.id, 'title': target.title});
  }

  Future<AgentResult> handleScrollView(AgentInvocation inv) async {
    final direction = (inv.args['direction']?.toString().trim() ?? 'down').toLowerCase();
    final ratio = (inv.args['ratio'] is num) ? (inv.args['ratio'] as num).toDouble().clamp(0.1, 2.0) : 0.8;
    final active = _registry.activeHandle;

    if (active?.onScroll != null && await active!.onScroll!(direction, ratio)) {
      return AgentResult.ok(data: {'direction': direction});
    }
    final controller = active?.scrollControllerProvider?.call();
    if (controller == null || !controller.hasClients) {
      return AgentResult.error(AgentErrorCode.cannotScroll, '当前页面不支持滚动或未就绪');
    }

    final pos = controller.position;
    final delta = pos.viewportDimension * ratio;
    final double targetOffset = switch (direction) {
      'up' => (pos.pixels - delta).clamp(pos.minScrollExtent, pos.maxScrollExtent),
      'top' => pos.minScrollExtent,
      'bottom' => pos.maxScrollExtent,
      _ => (pos.pixels + delta).clamp(pos.minScrollExtent, pos.maxScrollExtent),
    };
    await controller.animateTo(targetOffset, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    return AgentResult.ok(data: {'direction': direction, 'offset': targetOffset});
  }

  Future<AgentResult> handleNavigate(AgentInvocation inv) async {
    final action = (inv.args['action']?.toString().trim() ?? 'back').toLowerCase();
    if (action == 'home') {
      _nav?.popUntil((route) => route.isFirst);
      await _registry.findByRoute('/')?.onResetToHome?.call();
      return AgentResult.ok(data: {'action': 'home'});
    }
    final active = _registry.activeHandle;
    if (active?.onBack != null && await active!.onBack!()) {
      return AgentResult.ok(data: {'action': 'back', 'handledBy': active.route});
    }
    if (!await (_nav?.maybePop() ?? Future.value(false))) {
      return AgentResult.error(AgentErrorCode.cannotGoBack, '当前已在根首页，无法继续返回');
    }
    return AgentResult.ok(data: {'action': 'back'});
  }

  Future<AgentResult> handlePlayEpisode(AgentInvocation inv) async {
    final ep = inv.args['ep']?.toString().trim() ?? '';
    if (ep.isEmpty) return AgentResult.error(AgentErrorCode.invalidArgs, '缺少集数参数 ep');

    final active = _registry.activeHandle;
    if (active?.onPlayEpisode != null && await active!.onPlayEpisode!(ep)) {
      return AgentResult.ok(data: {'ep': ep, 'route': active.route});
    }
    final detailUrl = inv.args['detailUrl']?.toString().trim() ?? '';
    final ruleTitle = inv.args['ruleTitle']?.toString().trim() ?? '';
    if (detailUrl.isEmpty) {
      return AgentResult.error(AgentErrorCode.needMediaContext, '当前不在剧集或播放页，且未提供 detailUrl');
    }
    final rules = await bus.dataSource.loadRules();
    final rule = rules.cast<HikerRule?>().firstWhere(
          (r) => r != null && r.title == ruleTitle,
          orElse: () => rules.isNotEmpty ? rules.first : null,
        );
    if (rule == null) return AgentResult.error(AgentErrorCode.notFound, '未找到对应小程序规则');

    _nav?.pushNamed('/detail', arguments: {
      'rule': rule,
      'item': RuleItem(title: inv.args['title']?.toString() ?? '播放详情', url: detailUrl),
      'targetUrl': detailUrl,
      'autoPlayEpisodeTitle': ep,
    });
    return AgentResult.ok(data: {'ep': ep, 'detailUrl': detailUrl});
  }

  Future<AgentResult> handleToggleFavorite(AgentInvocation inv) async {
    final mode = (inv.args['mode']?.toString().trim() ?? 'toggle').toLowerCase();
    final active = _registry.activeHandle;
    if (active?.onToggleFavorite != null) {
      return AgentResult.ok(data: {'isFavorite': await active!.onToggleFavorite!(mode)});
    }
    final detailUrl = active?.detailUrl ?? '';
    if (detailUrl.isEmpty) return AgentResult.error(AgentErrorCode.needMediaContext, '当前页面没有可收藏的媒资上下文');

    final currentlyFav = await AppDatabase.instance.isFavorite(detailUrl);
    final shouldAdd = mode == 'add' || (mode == 'toggle' && !currentlyFav);
    if (shouldAdd) {
      await AppDatabase.instance.addFavorite(
        id: detailUrl,
        ruleTitle: active?.ruleTitle ?? '未知小程序',
        title: active?.seriesTitle ?? '未命名',
        detailUrl: detailUrl,
      );
    } else {
      await AppDatabase.instance.removeFavorite(detailUrl);
    }
    return AgentResult.ok(data: {'isFavorite': shouldAdd});
  }

  Future<AgentResult> handleResumeHistory(AgentInvocation inv) async {
    final title = inv.args['title']?.toString().trim() ?? '';
    final ruleTitle = inv.args['ruleTitle']?.toString().trim() ?? '';
    var history = await bus.dataSource.loadHistory(limit: 50);
    if (ruleTitle.isNotEmpty) history = history.where((h) => (h['rule_title']?.toString() ?? '') == ruleTitle).toList();
    if (history.isEmpty) return AgentResult.error(AgentErrorCode.notFound, '暂无可回播的播放足迹');

    Map<String, dynamic> target = history.first;
    bool ambiguous = false;
    if (title.isNotEmpty) {
      final ranked = AgentFuzzyMatcher.rankCandidates(
          items: history, query: title, titleOf: (h) => h['series_title']?.toString() ?? '');
      if (ranked.isEmpty) return AgentResult.error(AgentErrorCode.notFound, '未在足迹中找到: $title');
      ambiguous = AgentFuzzyMatcher.isAmbiguous(ranked);
      if (ambiguous && inv.channelMode == AgentChannelMode.interactive) {
        return AgentResult.ambiguous(
            candidates: ranked
                .take(5)
                .map((c) => {
                      'seriesTitle': c.item['series_title'],
                      'episodeTitle': c.item['episode_title'],
                      'ruleTitle': c.item['rule_title'],
                      'detailUrl': c.item['detail_url'],
                      'score': c.score,
                    })
                .toList());
      }
      target = ranked.first.item;
    }
    return _openResumedHistoryItem(target, ambiguous: ambiguous, mode: inv.channelMode);
  }

  Future<AgentResult> _openResumedHistoryItem(
    Map<String, dynamic> target, {
    required bool ambiguous,
    required AgentChannelMode mode,
  }) async {
    final rules = await bus.dataSource.loadRules();
    final targetRuleTitle = target['rule_title']?.toString() ?? '';
    final rule =
        rules.cast<HikerRule?>().firstWhere((r) => r != null && r.title == targetRuleTitle, orElse: () => null);
    final seriesTitle = target['series_title']?.toString() ?? '续播';
    final epTitle = target['episode_title']?.toString() ?? '';
    final progress = (target['progress'] as num?)?.toInt() ?? 0;

    final plan = HistoryReplayService.planReplay(target, matchedRule: rule);
    if (plan.targetUrl.trim().isEmpty) {
      return AgentResult.error(AgentErrorCode.notFound, '该足迹缺少有效播放地址或规则');
    }
    final nav = _nav;
    if (nav != null) {
      unawaited(HistoryReplayService.replayWithNavigator(nav, target, matchedRule: rule));
    }

    if (ambiguous && mode == AgentChannelMode.direct) _showDirectToast('已从足迹续播「$seriesTitle」');
    return AgentResult.ok(data: {'seriesTitle': seriesTitle, 'episodeTitle': epTitle, 'progress': progress});
  }

  Future<AgentResult> handleOpenRuleEditor(AgentInvocation inv) async {
    final createNew = inv.args['createNew'] == true;
    final id = inv.args['id']?.toString().trim() ?? '';
    final title = inv.args['title']?.toString().trim() ?? '';
    HikerRule? targetRule;

    if (!createNew && (id.isNotEmpty || title.isNotEmpty)) {
      final rules = await bus.dataSource.loadRules();
      if (id.isNotEmpty) {
        targetRule = rules.cast<HikerRule?>().firstWhere((r) => r?.id == id, orElse: () => null);
        if (targetRule == null && title.isEmpty) {
          return AgentResult.error(AgentErrorCode.notFound, '未找到 id=$id 的规则');
        }
      }
      if (targetRule == null && title.isNotEmpty) {
        final ranked = AgentFuzzyMatcher.rankCandidates(
          items: rules,
          query: title,
          titleOf: (r) => r.title,
        );
        if (ranked.isEmpty) {
          return AgentResult.error(AgentErrorCode.notFound, '未找到小程序: $title');
        }
        if (inv.channelMode == AgentChannelMode.interactive && AgentFuzzyMatcher.isAmbiguous(ranked)) {
          return AgentResult.ambiguous(candidates: _ruleCandidates(ranked));
        }
        targetRule = ranked.first.item;
      }
    }

    _nav?.pushNamed('/rule_editor', arguments: {
      if (targetRule != null) 'rule': targetRule,
      if (createNew) 'createNew': true,
    });
    return AgentResult.ok(data: {
      'opened': true,
      'ruleKind': targetRule?.isDeepApp == true ? 'deep_app' : 'hiker',
      'mode': targetRule == null ? 'create' : (targetRule.isDeepApp ? 'deep_app_guide' : 'edit'),
      if (targetRule != null) 'id': targetRule.id,
      if (targetRule != null) 'title': targetRule.title,
    });
  }

  Future<AgentResult> handlePreviewDeepApp(AgentInvocation inv) async {
    Map<String, dynamic>? pkgJson;
    final rawRule = inv.args['rule'];
    if (rawRule is Map) {
      pkgJson = Map<String, dynamic>.from(rawRule);
    } else if (rawRule is String && rawRule.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(rawRule);
        if (decoded is Map) pkgJson = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }

    if (pkgJson == null) {
      final id = inv.args['id']?.toString().trim() ?? '';
      final title = inv.args['title']?.toString().trim() ?? '';
      if (id.isEmpty && title.isEmpty) {
        return AgentResult.error(AgentErrorCode.invalidArgs, '请提供 DeepApp 的 rule JSON 或指定 title / id');
      }
      final rules = await bus.dataSource.loadRules();
      HikerRule? found;
      if (id.isNotEmpty) {
        found = rules.cast<HikerRule?>().firstWhere((r) => r?.id == id, orElse: () => null);
      }
      if (found == null && title.isNotEmpty) {
        final ranked = AgentFuzzyMatcher.rankCandidates(items: rules, query: title, titleOf: (r) => r.title);
        if (ranked.isNotEmpty) found = ranked.first.item;
      }
      if (found == null || !found.isDeepApp || (found.sourceJson?.trim().isEmpty ?? true)) {
        return AgentResult.error(AgentErrorCode.notFound, '未找到可预览的墨海原生 DeepApp 规则');
      }
      final decoded = jsonDecode(found.sourceJson!);
      if (decoded is! Map) {
        return AgentResult.error(AgentErrorCode.executionFailed, 'DeepApp sourceJson 解析失败');
      }
      pkgJson = Map<String, dynamic>.from(decoded);
    }

    if (!DeepAppPackage.isValidJson(pkgJson)) {
      return AgentResult.error(AgentErrorCode.invalidArgs, 'DeepPage DSL v1 校验未通过，无法启动热预览');
    }

    final pkg = DeepAppPackage.fromJson(pkgJson);
    final receipt = AuthoringPreview.instance.publish(
        channel: 'deep_app',
        rule: pkgJson,
        requestId: inv.args['requestId']?.toString(),
        hasConsumer: DslLanPreviewHandler.previewConsumers > 0);
    if (!receipt.fresh) return AgentResult.ok(data: receipt.report);
    final session = DslLanPreviewSession(
      package: pkg,
      authoringRunId: receipt.run.runId,
      authoringRevision: receipt.revision,
      authoringContentHash: receipt.run.contentHash,
      rawPackageJson: pkgJson,
      packageHash: receipt.run.contentHash.split(':').last,
      senderName: 'MCP Agent',
      receivedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    DslLanPreviewHandler.latestSession.value = session;
    DslLanPreviewHandler.onPreviewPushed?.call(session);
    _nav?.pushNamed('/dsl_preview');

    return AgentResult.ok(data: {
      ...receipt.report,
      'ackPoll': {
        'tool': 'get_rule_debug_logs',
        'args': {'runId': receipt.run.runId},
      },
      'previewing': true,
      'appId': pkg.id,
      'title': pkg.name,
      'pipelines': pkg.pipelines.keys.toList(),
      'pageKeys': pkg.pages.keys.toList(),
    });
  }

  Future<AgentResult> handlePreviewRuleDraft(AgentInvocation inv) async {
    final result = await AgentRulePreviewHandlers(
      dataSource: bus.dataSource,
    ).previewRuleDraft(inv.args);

    if (result.status == AgentResultStatus.ok && !HikerDraftHotReloadBus.instance.isPreviewPageActive) {
      _nav?.pushNamed('/hiker_draft_preview');
    }
    return result;
  }
}
