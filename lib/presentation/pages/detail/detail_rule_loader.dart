import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/engine/js_engine.dart';
import '../../../core/router/hiker_action.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';

/// 影视详情页二级规则加载与选集聚类引擎
///
/// 专职负责二级规则多级查找链解析、沙箱求值、选集聚合收敛以及足迹续播自动触发。
class DetailRuleLoader {
  final HikerRule rule;
  final RuleItem rootItem;
  final String cleanTargetUrl;
  final String? effectiveInlineRule;
  final String? autoPlayEpisodeTitle;
  final void Function(VoidCallback fn) setState;
  final bool Function() isMounted;
  final void Function({required String url, required String title, int index}) onAutoPlayMatched;

  List<RuleItem> detailItems = [];
  List<Map<String, String>> episodes = [];
  List<ClusteredEpisode> clusteredEpisodes = [];
  int maxLineCount = 1;
  bool hasAutoPlayedFromHistory = false;
  String? pageTitle;
  bool isLoading = true;
  String? errorMessage;
  HikerIsolateRunner? jsEngine;

  DetailRuleLoader({
    required this.rule,
    required this.rootItem,
    required this.cleanTargetUrl,
    required this.effectiveInlineRule,
    required this.autoPlayEpisodeTitle,
    required this.setState,
    required this.isMounted,
    required this.onAutoPlayMatched,
  });

  void dispose() {
    jsEngine?.dispose();
  }

  /// 执行详情页规则加载与选集聚类
  Future<void> loadDetail() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    bool hasReceivedUiAction = false;
    jsEngine?.dispose();
    final engine = HikerIsolateRunner(rule: rule);
    jsEngine = engine;

    engine.onInitialResult = (initialItems) {
      if (isMounted() && jsEngine == engine) {
        setState(() {
          detailItems = initialItems;
          isLoading = false;
        });
      }
    };
    engine.onUiAction = (action) {
      hasReceivedUiAction = true;
      if (isMounted() && jsEngine == engine) {
        setState(() {
          detailItems = HikerUiActions.applyActions(detailItems, [action]);
          isLoading = false;
        });
      }
    };

    final pageParams = HikerActionDispatcher.extractPageParams(rootItem, cleanTargetUrl);

    try {
      await engine.initSandbox(
        currentUrl: cleanTargetUrl,
        page: 1,
        initialPageParams: pageParams,
      );

      if (!isMounted() || jsEngine != engine) return;

      final (code, dynamicTitle) = await _resolveDetailCodeAndTitle(engine);
      final items = code.isNotEmpty ? await engine.executeCode(code) : <RuleItem>[];

      if (!isMounted() || jsEngine != engine) return;

      final (clustered, eps, maxLines) = _buildClusteredEpisodes(items);

      setState(() {
        if (dynamicTitle != null && dynamicTitle.isNotEmpty) {
          pageTitle = dynamicTitle;
        }
        if (!hasReceivedUiAction || detailItems.isEmpty) {
          detailItems = items.isNotEmpty ? items : [rootItem];
        }
        clusteredEpisodes = clustered;
        maxLineCount = maxLines;
        episodes = eps;
        isLoading = false;
      });

      _triggerHistoryAutoPlayIfNeeded(eps);
    } catch (e) {
      if (!isMounted() || jsEngine != engine) return;
      setState(() {
        errorMessage = e.toString();
        isLoading = false;
      });
    }
  }

  Future<(String, String?)> _resolveDetailCodeAndTitle(HikerIsolateRunner engine) async {
    String code = '';
    String? dynamicTitle;

    if (effectiveInlineRule != null && effectiveInlineRule!.trim().isNotEmpty) {
      code = HikerJsEngine.cleanJsCodePrefix(effectiveInlineRule!);
    }

    if (code.isEmpty && cleanTargetUrl.startsWith('hiker://page/')) {
      final path = cleanTargetUrl
          .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
          .split('?')[0]
          .split('#')[0]
          .trim();
      code = (await engine.getSubPageRule(path)) ?? '';
      final subPageInfo = await engine.getSubPage(path);
      if (subPageInfo != null && subPageInfo['name'] != null) {
        dynamicTitle = subPageInfo['name'].toString();
      }
    }

    if (code.isEmpty) {
      code = rule.detailFindRule ?? '';
    }
    if (code.isEmpty) {
      code = (await engine.getSubPageRule('erji')) ??
          (await engine.getSubPageRule('二级')) ??
          (await engine.getSubPageRule('detail')) ??
          '';
    }
    if (code.isEmpty && rule.pages != null) {
      code = _extractDetailRuleFromPagesJson(rule.pages!);
    }
    return (code, dynamicTitle);
  }

  String _extractDetailRuleFromPagesJson(String pagesJson) {
    try {
      final pagesList = jsonDecode(pagesJson);
      if (pagesList is List) {
        for (final p in pagesList) {
          if (p is Map) {
            final pName = p['name']?.toString() ?? '';
            final pPath = p['path']?.toString() ?? '';
            if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
              final r = p['rule']?.toString() ?? '';
              if (r.isNotEmpty) return r;
            }
          }
        }
      }
    } catch (_) {}
    return '';
  }

  (List<ClusteredEpisode>, List<Map<String, String>>, int) _buildClusteredEpisodes(List<RuleItem> items) {
    final enabled = AppSettings.instance.enableMultiLineAggregation;
    final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(items, enabled: enabled);
    final eps = <Map<String, String>>[];
    int maxLines = 1;

    for (final c in clustered) {
      if (c.lineCount > maxLines) {
        maxLines = c.lineCount;
      }
      eps.add({
        'title': c.displayTitle,
        'url': c.toFusedPlaybackPayload(),
        'primaryUrl': c.primaryUrl,
        'lineCount': c.lineCount.toString(),
        'backupSources': jsonEncode(
          c.sources.isNotEmpty
              ? c.sources
                  .where((s) => s.url.trim() != c.primaryUrl.trim())
                  .map((s) => s.toJson())
                  .toList()
              : c.backupSources
                  .where((b) => (b.url ?? '').trim() != c.primaryUrl.trim())
                  .map((b) => {'name': b.title, 'url': b.url ?? ''})
                  .toList(),
        ),
      });
    }

    final hasDirectMedia = rootItem.url != null &&
        (rootItem.url!.contains('.m3u8') ||
            rootItem.url!.contains('.mp4') ||
            rootItem.url!.contains('#isVideo=true#') ||
            rootItem.url!.startsWith('video://'));
    if (eps.isEmpty && hasDirectMedia) {
      final plainTitle = HikerRichText.getPlainText(rootItem.title).trim();
      eps.add({
        'title': plainTitle.isNotEmpty ? plainTitle : '立即播放',
        'url': rootItem.url!,
      });
    }

    return (clustered, eps, maxLines);
  }

  void _triggerHistoryAutoPlayIfNeeded(List<Map<String, String>> eps) {
    if (hasAutoPlayedFromHistory ||
        autoPlayEpisodeTitle == null ||
        autoPlayEpisodeTitle!.isEmpty ||
        eps.isEmpty) {
      return;
    }

    hasAutoPlayedFromHistory = true;
    final targetEp = HikerRichText.getPlainText(autoPlayEpisodeTitle!).trim();
    var matchIdx = eps.indexWhere(
      (ep) => HikerRichText.getPlainText(ep['title'] ?? '').trim() == targetEp,
    );
    if (matchIdx < 0 && eps.length == 1) {
      matchIdx = 0;
    }
    if (matchIdx >= 0) {
      final matched = eps[matchIdx];
      final epUrl = matched['url'] ?? '';
      if (epUrl.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!isMounted()) return;
          onAutoPlayMatched(
            url: epUrl,
            title: '${rootItem.title} - ${matched['title'] ?? ''}',
            index: matchIdx,
          );
        });
      }
    }
  }
}
