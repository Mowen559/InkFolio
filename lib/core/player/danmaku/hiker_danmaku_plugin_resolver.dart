import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../presentation/components/hiker_rich_text.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../engine/js_engine/js_engine_subpages.dart';
import '../../router/hiker_action_parser.dart';
import '../danmaku_plugin_provider.dart';
import 'danmaku_matcher_utils.dart';

typedef DanmakuPathLoader = Future<DanmakuMatchResult?> Function(
  String pathOrUrl,
  String label,
);

/// 通用本地海阔弹幕插件解析器（动态适配 `videoDm.js`、`dmFun.dmRoute` 与 `danmu#*` 多源搜剧协议）
class HikerDanmakuPluginResolver {
  HikerDanmakuPluginResolver._();

  static const List<String> _preferredDanmuChannels = [
    'danmu#腾X',
    'danmu#哔B',
    'danmu#芒G',
    'danmu#奇Y',
    'danmu#360°',
    'danmu#优K',
  ];

  static final RegExp _officialVideoHostRe = RegExp(
    r'https?://(?:[^/]+\.)?(?:qq\.com|iqiyi\.com|youku\.com|mgtv\.com|bilibili\.com)/',
    caseSensitive: false,
  );

  static final RegExp _datePrefixRe = RegExp(
    r'\b(?:19|20)\d{2}[-/.]\d{1,2}[-/.]\d{1,2}(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?',
  );

  static HikerRule? findInstalledDanmakuPlugin(List<HikerRule> rules) {
    HikerRule? fallback;
    for (final r in rules) {
      final t = r.title.trim().toLowerCase();
      if (t.contains('dm盒子')) return r;
      if (fallback == null && (t.contains('弹幕') || t.contains('danmaku'))) {
        fallback = r;
      }
    }
    return fallback;
  }

  static List<String> extractDanmuSearchSubpages(JsEngineSubpageRegistry registry) {
    final candidates = registry.rawPages.keys
        .where((k) {
          final lower = k.toLowerCase();
          if (!lower.startsWith('danmu#')) return false;
          if (lower.endsWith('_zhao') || lower == 'danmu#danmuapi' || lower == 'danmu#ttplay') {
            return false;
          }
          return true;
        })
        .toList();

    candidates.sort((a, b) {
      final ia = _preferredDanmuChannels.indexOf(a);
      final ib = _preferredDanmuChannels.indexOf(b);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return a.compareTo(b);
    });
    return candidates;
  }

  static bool isOfficialVideoPageUrl(String url) => _officialVideoHostRe.hasMatch(url);

  static int? extractPluginEpisodeNumber(String rawTitle) {
    final plain = HikerRichText.getPlainText(rawTitle)
        .replaceAll(_datePrefixRe, ' ')
        .replaceAll('\t', ' ')
        .trim();
    if (plain.isEmpty) return null;
    final prefixNum = RegExp(r'^(\d{1,4})[-_.\s]+').firstMatch(plain);
    final withoutPrefix = prefixNum != null ? plain.substring(prefixNum.end).trim() : plain;
    final fromBody = DanmakuMatcherUtils.extractEpisodeNumber(withoutPrefix);
    if (fromBody != null) return fromBody;
    return DanmakuMatcherUtils.extractEpisodeNumber(plain);
  }

  @visibleForTesting
  static RuleItem? pickBestShowMatch(List<RuleItem> items, String expectedSeries) {
    final cleanExpected = DanmakuMatcherUtils.cleanSearchTitle(expectedSeries).toLowerCase();
    RuleItem? best;
    var bestScore = -1;

    for (final it in items) {
      final url = (it.url ?? '').trim();
      if (url.isEmpty || url.startsWith('toast://') || url == 'hiker://empty') continue;
      final plain = HikerRichText.getPlainText(it.title)
          .replaceAll(RegExp(r'[\[\(]?\s*⭐.*$'), '')
          .replaceAll(RegExp(r'\s*\[来源.*$'), '')
          .trim();
      if (plain.isEmpty || plain.startsWith('未找到') || plain.startsWith('⚠️')) continue;

      final cleanCand = DanmakuMatcherUtils.cleanSearchTitle(plain).toLowerCase();
      if (cleanCand.isEmpty) continue;
      if (cleanExpected.isNotEmpty &&
          !DanmakuMatcherUtils.isTitleRelated(plain, expectedSeries) &&
          !cleanCand.contains(cleanExpected) &&
          !cleanExpected.contains(cleanCand)) {
        continue;
      }

      var score = 1;
      if (cleanCand == cleanExpected) {
        score = 100;
      } else if (cleanExpected.isNotEmpty && cleanCand.startsWith(cleanExpected)) {
        score = 70 - (cleanCand.length - cleanExpected.length).clamp(0, 30);
      } else if (cleanExpected.isNotEmpty && cleanCand.contains(cleanExpected)) {
        score = 45 - (cleanCand.length - cleanExpected.length).clamp(0, 20);
      }
      if (score > bestScore) {
        bestScore = score;
        best = it;
      }
    }
    return best;
  }

  @visibleForTesting
  static RuleItem? pickBestEpisodeMatch(List<RuleItem> items, String episodeTitle) {
    final targetEp = extractPluginEpisodeNumber(episodeTitle) ??
        DanmakuMatcherUtils.extractEpisodeNumber(episodeTitle);
    final valid = <RuleItem>[];
    final wantTrailer = RegExp(r'预告|花絮|PV|特辑', caseSensitive: false).hasMatch(episodeTitle);

    for (final it in items) {
      final url = (it.url ?? '').trim();
      if (url.isEmpty || url.startsWith('toast://') || url == 'hiker://empty') continue;
      final plain = HikerRichText.getPlainText(it.title).trim();
      if (!wantTrailer && RegExp(r'预告|花絮|PV|彩蛋').hasMatch(plain)) continue;
      valid.add(it);
      if (targetEp != null) {
        final itemEp = extractPluginEpisodeNumber(plain);
        if (itemEp == targetEp) return it;
      }
    }
    if (targetEp == null && valid.isNotEmpty) return valid.first;
    return null;
  }

  static RuleItem? pickIntermediateBranchMatch(List<RuleItem> items) {
    const preferredOrder = ['qq', 'qiyi', 'imgo', 'bilibili1', 'youku'];
    RuleItem? fallback;
    for (final key in preferredOrder) {
      for (final it in items) {
        final t = HikerRichText.getPlainText(it.title).trim().toLowerCase();
        final url = (it.url ?? '').trim();
        if (url.isEmpty || !url.contains('lazyRule=')) continue;
        fallback ??= it;
        if (t == key) return it;
      }
    }
    return fallback;
  }

  static Future<DanmakuMatchResult?> resolve({
    required HikerRule dmRule,
    required String videoUrl,
    required String seriesTitle,
    required String episodeTitle,
    required DanmakuPathLoader loadDanmaku,
    HikerIsolateRunner Function(HikerRule rule)? runnerFactory,
  }) async {
    final registry = JsEngineSubpageRegistry()..loadFromJson(dmRule.pages);
    final hasVideoDm = registry.getSubPageRule('videoDm.js') != null;
    final hasDmFun = registry.getSubPageRule('dmFun') != null;
    final searchSubpages = extractDanmuSearchSubpages(registry);
    if (!hasVideoDm && !hasDmFun && searchSubpages.isEmpty) return null;

    final cleanUrl = HikerActionParser.extractUrlAndHeaders(videoUrl).url.trim();
    final runner = runnerFactory != null
        ? runnerFactory(dmRule)
        : HikerIsolateRunner.acquire(
            rule: dmRule,
            timeout: const Duration(seconds: 14),
            poolScope: 'danmaku',
          );
    var shouldDispose = false;

    try {
      await runner.initSandbox(
        currentUrl: dmRule.url,
        page: 1,
        input: seriesTitle,
        keyword: seriesTitle,
        myType: 'danmaku',
      );

      if (hasVideoDm && cleanUrl.isNotEmpty) {
        final legacyRes = await _tryVideoDmJs(
          runner: runner,
          dmRule: dmRule,
          cleanUrl: cleanUrl,
          episodeTitle: episodeTitle,
          loadDanmaku: loadDanmaku,
        );
        if (legacyRes != null) return legacyRes;
      }

      if (hasDmFun && cleanUrl.isNotEmpty && isOfficialVideoPageUrl(cleanUrl)) {
        final routeRes = await _tryDmFunRoute(
          runner: runner,
          dmRule: dmRule,
          cleanUrl: cleanUrl,
          loadDanmaku: loadDanmaku,
        );
        if (routeRes != null) return routeRes;
      }

      final candidates = DanmakuMatcherUtils.buildSearchCandidates(seriesTitle);
      if (searchSubpages.isNotEmpty && candidates.isNotEmpty) {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        for (final subPath in searchSubpages.take(5)) {
          if (DateTime.now().isAfter(deadline)) break;
          final pageCode = registry.getSubPageRule(subPath);
          if (pageCode == null || pageCode.trim().isEmpty) continue;

          for (final kw in candidates.take(2)) {
            if (DateTime.now().isAfter(deadline)) break;
            final res = await _trySearchSubpage(
              runner: runner,
              dmRule: dmRule,
              subPath: subPath,
              pageCode: pageCode,
              keyword: kw,
              episodeTitle: episodeTitle,
              loadDanmaku: loadDanmaku,
            );
            if (res != null) return res;
          }
        }
      }
    } catch (e) {
      shouldDispose = true;
      debugPrint('[HikerDanmakuPluginResolver] ${dmRule.title} 解析异常: $e');
    } finally {
      if (shouldDispose) {
        runner.dispose();
      } else {
        runner.recycleOrDispose();
      }
    }
    return null;
  }

  static Future<DanmakuMatchResult?> _tryVideoDmJs({
    required HikerIsolateRunner runner,
    required HikerRule dmRule,
    required String cleanUrl,
    required String episodeTitle,
    required DanmakuPathLoader loadDanmaku,
  }) async {
    final script = '''
      (function() {
        try {
          var mod = \$.require(${jsonEncode('hiker://page/videoDm.js?rule=${dmRule.title}')});
          if (mod && typeof mod.getFor === 'function') {
            return mod.getFor(${jsonEncode(cleanUrl)}, [${jsonEncode(cleanUrl)}], [${jsonEncode(episodeTitle)}], {});
          }
        } catch(e) {}
        return null;
      })()
    ''';
    final items = await runner.executeCode(script);
    for (final it in items) {
      final url = (it.url ?? '').trim();
      final target = url.isNotEmpty ? url : (it.extra['danmaku']?.toString() ?? '');
      if (target.isNotEmpty) {
        final res = await loadDanmaku(target, '${dmRule.title} 匹配');
        if (res != null && res.items.isNotEmpty) return res;
      }
    }
    return null;
  }

  static Future<DanmakuMatchResult?> _tryDmFunRoute({
    required HikerIsolateRunner runner,
    required HikerRule dmRule,
    required String cleanUrl,
    required DanmakuPathLoader loadDanmaku,
  }) async {
    final script = '''
      (function() {
        try {
          var mod = \$.require(${jsonEncode('hiker://page/dmFun?rule=${dmRule.title}')});
          var res = (mod && typeof mod.dmRoute === 'function') ? mod.dmRoute(${jsonEncode(cleanUrl)}) : false;
          var share = (typeof getVar === 'function') ? getVar('dm_share', '') : '';
          var p = (res && res !== false && res !== 'false') ? String(res) : '';
          if (p || share) {
            setResult([{ title: p, url: p, extra: { dmShare: String(share || '') } }]);
            return;
          }
        } catch(e) {
          log('dmFun.dmRoute 异常: ' + e);
        }
        setResult([]);
      })()
    ''';
    final items = await runner.executeCode(script);
    return loadFromPluginResultItems(
      runner: runner,
      items: items,
      label: '${dmRule.title} · 官链直解',
      loadDanmaku: loadDanmaku,
    );
  }

  static Future<DanmakuMatchResult?> _trySearchSubpage({
    required HikerIsolateRunner runner,
    required HikerRule dmRule,
    required String subPath,
    required String pageCode,
    required String keyword,
    required String episodeTitle,
    required DanmakuPathLoader loadDanmaku,
  }) async {
    final strippedCode = pageCode.trimLeft().startsWith('js:')
        ? pageCode.trimLeft().substring(3)
        : pageCode;
    final escapedKw = jsonEncode(keyword);
    final searchScript = 'js:globalThis.input = global.input = $escapedKw; '
        'globalThis.KEY = global.KEY = $escapedKw;\n$strippedCode';

    final shows = await runner.executeCode(searchScript);
    final show = pickBestShowMatch(shows, keyword);
    if (show == null) return null;

    final showAction = HikerActionParser.parseScriptAction(show.url ?? '');
    if (showAction == null) return null;

    var episodes = await runner.executeCode('js:${showAction.executionCode}', fromAction: true);
    if (episodes.isEmpty) return null;

    // 部分聚合频道 (如 360°) 需经站源/年份二级跳转再展开选集
    if (episodes.every((it) => !((it.url ?? '').contains('downloadRoute')))) {
      final branch = pickIntermediateBranchMatch(episodes);
      if (branch != null) {
        final branchAct = HikerActionParser.parseScriptAction(branch.url ?? '');
        if (branchAct != null) {
          var nextEps = await runner.executeCode('js:${branchAct.executionCode}', fromAction: true);
          if (nextEps.isNotEmpty && nextEps.every((it) => !((it.url ?? '').contains('downloadRoute')))) {
            final branch2 = pickIntermediateBranchMatch(nextEps);
            final branch2Act = branch2 != null ? HikerActionParser.parseScriptAction(branch2.url ?? '') : null;
            if (branch2Act != null) {
              nextEps = await runner.executeCode('js:${branch2Act.executionCode}', fromAction: true);
            }
          }
          if (nextEps.isNotEmpty) episodes = nextEps;
        }
      }
    }

    final matchedEp = pickBestEpisodeMatch(episodes, episodeTitle);
    if (matchedEp == null) return null;

    final epAction = HikerActionParser.parseScriptAction(matchedEp.url ?? '');
    if (epAction == null) return null;

    final epOut = await runner.executeCode('js:${epAction.executionCode}', fromAction: true);
    final channelName = subPath.replaceFirst(RegExp(r'^danmu#'), '');
    return loadFromPluginResultItems(
      runner: runner,
      items: epOut,
      label: '${dmRule.title} · $channelName',
      loadDanmaku: loadDanmaku,
      matchedTitle: HikerRichText.getPlainText(show.title).trim(),
    );
  }

  static Future<DanmakuMatchResult?> loadFromPluginResultItems({
    required HikerIsolateRunner runner,
    required List<RuleItem> items,
    required String label,
    required DanmakuPathLoader loadDanmaku,
    String? matchedTitle,
  }) async {
    final candidates = <String>[];
    for (final it in items) {
      final url = (it.url ?? '').trim();
      if (url.isNotEmpty && !url.startsWith('toast://') && url != 'false') {
        candidates.add(url);
      }
      final dmShare = (it.extra['dmShare'] ?? '').toString().trim();
      if (dmShare.isNotEmpty && !candidates.contains(dmShare)) {
        candidates.add(dmShare);
      }
    }
    Future<List<RuleItem>> readDmShareSafe() async {
      try {
        return await runner.executeCode(
          'js:(typeof getVar === "function" && getVar("dm_share", "")) ? [getVar("dm_share", "")] : []',
        );
      } catch (_) {
        return const <RuleItem>[];
      }
    }

    if (candidates.isEmpty) {
      final shareItems = await readDmShareSafe();
      for (final it in shareItems) {
        final u = (it.url ?? '').trim();
        if (u.isNotEmpty) candidates.add(u);
      }
    }
    for (final path in candidates) {
      final loaded = await loadDanmaku(path, label);
      if (loaded != null && loaded.items.isNotEmpty) {
        return DanmakuMatchResult(
          items: loaded.items,
          sourceLabel: loaded.sourceLabel,
          matchedTitle: matchedTitle ?? loaded.matchedTitle,
        );
      }
    }
    // 兜底检查一次 dm_share，防止 Windows 文件名非法字符导致 downloadRoute 重命名失败后只靠 dmRoute 产物
    final shareFallback = await readDmShareSafe();
    for (final it in shareFallback) {
      final p = (it.url ?? '').trim();
      if (p.isEmpty || candidates.contains(p)) continue;
      final loaded = await loadDanmaku(p, label);
      if (loaded != null && loaded.items.isNotEmpty) {
        return DanmakuMatchResult(
          items: loaded.items,
          sourceLabel: loaded.sourceLabel,
          matchedTitle: matchedTitle ?? loaded.matchedTitle,
        );
      }
    }
    return null;
  }
}
