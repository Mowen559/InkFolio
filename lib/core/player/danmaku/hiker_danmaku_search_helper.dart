import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../../presentation/components/hiker_rich_text.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../engine/js_engine/js_engine_subpages.dart';
import '../../router/hiker_action_parser.dart';
import '../danmaku_plugin_provider.dart';
import 'hiker_danmaku_plugin_resolver.dart';

/// 零侵入海阔弹幕插件搜剧 / 分集展开 / 单集装载辅助器
///
/// 在不改动《dm盒子》等规则源码的前提下，将 `danmu#*` 多源搜剧协议
/// 动态投影为播放器可选的候选剧目、分集列表与直装 XML 动作。
class HikerDanmakuSearchHelper {
  HikerDanmakuSearchHelper._();

  static const _loadEpisodeActionTimeout = Duration(seconds: 30);
  static const _loadEpisodeRunnerTimeout = Duration(seconds: 32);

  static Future<List<Map<String, dynamic>>> searchShows({
    required HikerRule dmRule,
    required String keyword,
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];

    final registry = JsEngineSubpageRegistry()..loadFromJson(dmRule.pages);
    final searchSubpages =
        HikerDanmakuPluginResolver.extractDanmuSearchSubpages(registry);
    if (searchSubpages.isEmpty) return const [];

    final runner = _acquireRunner(dmRule, runnerFactory: runnerFactory);
    var shouldDispose = false;
    final results = <Map<String, dynamic>>[];

    try {
      await runner.initSandbox(
        currentUrl: dmRule.url,
        page: 1,
        input: kw,
        keyword: kw,
        myType: 'danmaku',
        prefetchUrl: false,
      );
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      for (final subPath in searchSubpages.take(6)) {
        final remaining = deadline.difference(DateTime.now());
        if (remaining <= const Duration(milliseconds: 300)) break;
        final pageCode = registry.getSubPageRule(subPath);
        if (pageCode == null || pageCode.trim().isEmpty) continue;
        final stripped = pageCode.trimLeft().startsWith('js:')
            ? pageCode.trimLeft().substring(3)
            : pageCode;
        final escapedKw = jsonEncode(kw);
        final script = 'js:globalThis.input = global.input = $escapedKw; '
            'globalThis.KEY = global.KEY = $escapedKw;\n$stripped';
        final perChannelTimeout = remaining < const Duration(milliseconds: 3500)
            ? remaining
            : const Duration(milliseconds: 3500);
        try {
          final shows =
              await runner.executeCode(script).timeout(perChannelTimeout);
          final channelName = subPath.replaceFirst(RegExp(r'^danmu#'), '');
          for (final it in shows) {
            final actionUrl = (it.url ?? '').trim();
            if (actionUrl.isEmpty ||
                actionUrl.startsWith('toast://') ||
                actionUrl == 'hiker://empty') {
              continue;
            }
            final plainTitle = HikerRichText.getPlainText(it.title)
                .replaceAll(RegExp(r'[\[\(]?\s*⭐.*$'), '')
                .trim();
            if (plainTitle.isEmpty ||
                plainTitle.startsWith('未找到') ||
                plainTitle.startsWith('⚠️')) {
              continue;
            }
            results.add({
              'providerId': 'hiker:${dmRule.id}',
              'ruleTitle': dmRule.title,
              'channel': channelName,
              'sourceLabel': '${dmRule.title} · $channelName',
              'title': plainTitle,
              'subtitle': HikerRichText.getPlainText(it.desc ?? '').trim(),
              'actionUrl': actionUrl,
              'expandable': true,
            });
          }
        } catch (e) {
          if (e is TimeoutException) {
            shouldDispose = true;
            debugPrint('[HikerDanmakuSearchHelper] 频道 $subPath 搜索超时已跳过');
            break;
          }
        }
      }
    } catch (e) {
      shouldDispose = true;
      debugPrint(
          '[HikerDanmakuSearchHelper] searchShows 异常 (${dmRule.title}): $e');
    } finally {
      _releaseRunner(runner, dispose: shouldDispose);
    }
    return results;
  }

  static Future<List<Map<String, dynamic>>> expandEpisodes({
    required HikerRule dmRule,
    required String actionUrl,
    String channelName = '',
    String showTitle = '',
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    final parsed = HikerActionParser.parseScriptAction(actionUrl);
    if (parsed == null) return const [];

    final runner = _acquireRunner(dmRule, runnerFactory: runnerFactory);
    var shouldDispose = false;

    try {
      await runner.initSandbox(
        currentUrl: dmRule.url,
        page: 1,
        input: showTitle,
        keyword: showTitle,
        myType: 'danmaku',
        prefetchUrl: false,
      );
      var items = await runner
          .executeCode('js:${parsed.executionCode}', fromAction: true)
          .timeout(const Duration(seconds: 6));
      for (var hop = 0; hop < 2; hop++) {
        if (!_looksLikeIntermediateBranchList(items)) break;
        final branch =
            HikerDanmakuPluginResolver.pickIntermediateBranchMatch(items);
        final branchAct = branch != null
            ? HikerActionParser.parseScriptAction(branch.url ?? '')
            : null;
        if (branchAct == null) break;
        final next = await runner
            .executeCode('js:${branchAct.executionCode}', fromAction: true)
            .timeout(const Duration(seconds: 6));
        if (next.isEmpty) break;
        items = next;
      }

      final sourceLabel = channelName.isNotEmpty
          ? '${dmRule.title} · $channelName'
          : dmRule.title;
      final out = <Map<String, dynamic>>[];
      for (final it in items) {
        final epAction = (it.url ?? '').trim();
        if (epAction.isEmpty ||
            epAction.startsWith('toast://') ||
            epAction == 'hiker://empty') {
          continue;
        }
        final epTitle = HikerRichText.getPlainText(it.title).trim();
        if (epTitle.isEmpty) continue;
        out.add({
          'providerId': 'hiker:${dmRule.id}',
          'ruleTitle': dmRule.title,
          'channel': channelName,
          'showTitle': showTitle,
          'sourceLabel': sourceLabel,
          'title': showTitle.isNotEmpty ? showTitle : sourceLabel,
          'episodeTitle': epTitle,
          'actionUrl': epAction,
          'expandable': false,
        });
      }
      return out;
    } catch (e) {
      shouldDispose = true;
      debugPrint(
          '[HikerDanmakuSearchHelper] expandEpisodes 异常 (${dmRule.title}): $e');
      return const [];
    } finally {
      _releaseRunner(runner, dispose: shouldDispose);
    }
  }

  static Future<DanmakuMatchResult?> loadEpisode({
    required HikerRule dmRule,
    required String actionUrl,
    required DanmakuPathLoader loadDanmaku,
    String channelName = '',
    String matchedTitle = '',
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    final parsed = HikerActionParser.parseScriptAction(actionUrl);
    if (parsed == null) {
      if (!actionUrl.contains('lazyRule=') && actionUrl.trim().isNotEmpty) {
        final label = channelName.isNotEmpty
            ? '${dmRule.title} · $channelName'
            : dmRule.title;
        return loadDanmaku(actionUrl.trim(), label);
      }
      return null;
    }

    final runner = _acquireRunner(
      dmRule,
      runnerFactory: runnerFactory,
      timeout: _loadEpisodeRunnerTimeout,
    );
    var shouldDispose = false;

    try {
      await runner.initSandbox(
        currentUrl: dmRule.url,
        page: 1,
        input: matchedTitle,
        keyword: matchedTitle,
        myType: 'danmaku',
        prefetchUrl: false,
      );
      final epOut = await runner
          .executeCode('js:${parsed.executionCode}', fromAction: true)
          .timeout(_loadEpisodeActionTimeout);
      final label = channelName.isNotEmpty
          ? '${dmRule.title} · $channelName'
          : dmRule.title;
      return await HikerDanmakuPluginResolver.loadFromPluginResultItems(
        runner: runner,
        items: epOut,
        label: label,
        loadDanmaku: loadDanmaku,
        matchedTitle: matchedTitle.isNotEmpty ? matchedTitle : null,
      );
    } catch (e) {
      shouldDispose = true;
      debugPrint(
          '[HikerDanmakuSearchHelper] loadEpisode 异常 (${dmRule.title}): $e');
      return null;
    } finally {
      _releaseRunner(runner, dispose: shouldDispose);
    }
  }

  static HikerIsolateRunner _acquireRunner(
    HikerRule dmRule, {
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
    Duration timeout = const Duration(seconds: 16),
  }) {
    if (runnerFactory != null) return runnerFactory(dmRule);
    return HikerIsolateRunner.acquire(
      rule: dmRule,
      timeout: timeout,
      poolScope: 'danmaku',
    );
  }

  static bool _looksLikeIntermediateBranchList(List<dynamic> items) {
    if (items.isEmpty || items.length > 8) return false;
    final hasDownloadRoute =
        items.any((it) => '${it.url ?? ''}'.contains('downloadRoute'));
    if (hasDownloadRoute) return false;
    final branchKeys = {
      'qq',
      'qiyi',
      'imgo',
      'bilibili',
      'bilibili1',
      'youku',
      'tx',
      'qy',
      'mg',
      'yk'
    };
    var branchHits = 0;
    for (final it in items) {
      final url = '${it.url ?? ''}'.trim();
      if (!url.contains('lazyRule=')) return false;
      final t =
          HikerRichText.getPlainText('${it.title ?? ''}').trim().toLowerCase();
      if (branchKeys.contains(t)) branchHits++;
    }
    return branchHits > 0;
  }

  static void _releaseRunner(HikerIsolateRunner runner,
      {required bool dispose}) {
    if (dispose) {
      runner.dispose();
    } else {
      runner.recycleOrDispose();
    }
  }
}
