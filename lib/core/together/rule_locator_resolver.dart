import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/search/search_engine_controller.dart';
import '../database/app_database.dart';
import '../dsl/dsl_credential_broker.dart';
import '../dsl/dsl_episode_play_resolver.dart';
import '../dsl/dsl_federation_engine.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/hiker_isolate_runner.dart';
import '../router/hiker_action_parser.dart';
import '../player/hiker_media_action.dart';
import 'together_models.dart';

enum RuleLocatorStatus { resolved, missingRule, failed }

class RuleLocatorResult {
  final RuleLocatorStatus status;
  final String playUrl;
  final Map<String, String> headers;
  final String ruleName;
  final String message;

  const RuleLocatorResult({
    required this.status,
    this.playUrl = '',
    this.headers = const {},
    this.ruleName = '',
    this.message = '',
  });
}

typedef RuleLocatorDebugOverride = Future<RuleLocatorResult> Function(RuleLocator locator);

/// 规则语义定位二阶段解析器：当成员端直链 401/403 或遭遇房主私密代理时，
/// 通过本机同名规则（DeepApp 或海阔规则）与成员自有凭据重解当前集播放地址。
class RuleLocatorResolver {
  static RuleLocatorDebugOverride? debugResolveOverride;

  static Future<RuleLocatorResult> resolve(RuleLocator? locator) async {
    if (locator == null || !locator.isValid) {
      return const RuleLocatorResult(
        status: RuleLocatorStatus.failed,
        message: '房间未附带可用的规则定位信息',
      );
    }
    if (debugResolveOverride != null) {
      return debugResolveOverride!(locator);
    }

    final targetName = locator.ruleTitle.isNotEmpty ? locator.ruleTitle : locator.ruleId;
    final pkg = await _findInstalledDeepApp(locator);
    if (pkg != null) {
      return _resolveViaDeepApp(pkg, locator, targetName);
    }

    final hikerRule = await _findInstalledHikerRule(locator);
    if (hikerRule != null) {
      return _resolveViaHikerRule(hikerRule, locator);
    }

    return RuleLocatorResult(
      status: RuleLocatorStatus.missingRule,
      ruleName: targetName,
      message: '本机未安装规则《$targetName》，请前往规则仓库安装后点击重试接力',
    );
  }

  static Future<DeepAppPackage?> _findInstalledDeepApp(RuleLocator locator) async {
    if (locator.ruleId.isNotEmpty) {
      final byId = await DslAppRepository.resolveAppById(locator.ruleId);
      if (byId != null) return byId;
    }
    if (locator.ruleTitle.isNotEmpty) {
      final byTitle = await DslAppRepository.resolveAppById(locator.ruleTitle);
      if (byTitle != null) return byTitle;
    }
    return null;
  }

  static Future<HikerRule?> _findInstalledHikerRule(RuleLocator locator) async {
    if (locator.ruleId.isNotEmpty) {
      final byId = await AppDatabase.instance.getRuleById(locator.ruleId);
      if (byId != null) return byId;
    }
    if (locator.ruleTitle.isNotEmpty) {
      return await AppDatabase.instance.getRuleByTitle(locator.ruleTitle);
    }
    return null;
  }

  static Future<RuleLocatorResult> _resolveViaDeepApp(
    DeepAppPackage pkg,
    RuleLocator locator,
    String ruleName,
  ) async {
    final pipe = pkg.pipelines.containsKey('search')
        ? 'search'
        : (pkg.pipelines.containsKey('searchInSource') ? 'searchInSource' : '');
    if (pipe.isEmpty) {
      return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: ruleName, message: '规则《$ruleName》不支持自动搜索重解');
    }
    try {
      final query = locator.effectiveQuery;
      final out = await DslIsolateExecutor().execute(pkg, pipe, {
        'params': {'keyword': query, 'page': 1},
        'state': {'keyword': query, 'page': 1},
        'route': const {},
      });
      final items = out.data is List ? (out.data as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const <Map<String, dynamic>>[];
      if (items.isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: ruleName, message: '规则《$ruleName》未搜到《$query》');
      }
      final hit = _pickBestMapHit(items, query);
      final detailPipe = pkg.pipelines.containsKey('detail') ? 'detail' : (pkg.pipelines.containsKey('loadDetail') ? 'loadDetail' : '');
      final detailOut = detailPipe.isNotEmpty
          ? await DslIsolateExecutor().execute(pkg, detailPipe, {'params': hit, 'route': hit, 'item': hit})
          : null;
      final detailMap = detailOut?.data is Map ? Map<String, dynamic>.from(detailOut!.data as Map) : hit;
      final epUrl = _extractMatchedEpisodeUrl(detailMap, locator);
      if (epUrl.isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: ruleName, message: '未找到匹配的剧集');
      }
      final playPipe = pkg.pipelines.containsKey('resolvePlay') ? 'resolvePlay' : (pkg.pipelines.containsKey('resolveSongUrl') ? 'resolveSongUrl' : '');
      if (playPipe.isNotEmpty) {
        final pageParams = <String, dynamic>{
          '__dslAppId': pkg.id,
          '__dslResolvePlayPipeline': playPipe,
          '__dslRoute': hit,
          '__dslTrackItem': {'url': epUrl, 'title': locator.episodeTitle ?? query},
        };
        final resolved = await DslEpisodePlayResolver.resolveEntries(HikerPlaybackEntry(label: query, url: epUrl), pageParams: pageParams);
        if (resolved.isNotEmpty) {
          return RuleLocatorResult(
            status: RuleLocatorStatus.resolved,
            playUrl: resolved.first.url,
            headers: resolved.first.headers,
            ruleName: ruleName,
            message: '已通过本机《$ruleName》自动接力播放',
          );
        }
      }
      final parsed = HikerActionParser.extractUrlAndHeaders(epUrl);
      return RuleLocatorResult(
        status: RuleLocatorStatus.resolved,
        playUrl: parsed.url,
        headers: parsed.headers,
        ruleName: ruleName,
        message: '已通过本机《$ruleName》自动接力播放',
      );
    } catch (e) {
      return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: ruleName, message: '本机规则解析失败: $e');
    }
  }

  static Future<RuleLocatorResult> _resolveViaHikerRule(HikerRule rule, RuleLocator locator) async {
    final searchUrl = SearchEngineController.resolveSearchUrl(
      rawSearchUrl: rule.searchUrl ?? '',
      fallbackUrl: rule.url,
      keyword: locator.effectiveQuery,
      hasSearchFind: (rule.searchFind ?? '').trim().isNotEmpty,
    );
    if (searchUrl.isEmpty) {
      return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '规则《${rule.title}》缺少搜索入口');
    }
    try {
      final searchCode = (rule.searchFind ?? '').trim().isEmpty
          ? "\$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)"
          : rule.searchFind!;
      final hits = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: searchUrl,
        keyword: locator.effectiveQuery,
        input: locator.effectiveQuery,
        myType: 'search',
        codeToExecute: searchCode,
        timeout: const Duration(seconds: 20),
      );
      if (hits.isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '规则《${rule.title}》未检索到《${locator.effectiveQuery}》');
      }
      final best = _pickBestRuleHit(hits, locator.effectiveQuery);
      final bestUrl = best.url?.trim() ?? '';
      if (bestUrl.isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '详情页入口为空');
      }
      final detailCode = ((rule.sdetailFindRule ?? '').trim().isNotEmpty
              ? rule.sdetailFindRule!
              : (rule.detailFindRule ?? ''))
          .trim();
      final detailItems = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: bestUrl,
        myType: 'detail',
        codeToExecute: detailCode,
        timeout: const Duration(seconds: 20),
      );
      final target = _pickBestEpisodeRuleItem(detailItems, locator);
      var playRaw = target?.url?.trim() ?? '';
      if (target == null || playRaw.isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '详情页未找到目标分集');
      }
      final idx = locator.episodeIndex ?? 0;
      if (HikerActionParser.parseScriptAction(playRaw) != null) {
        final resolved = await resolveHikerMediaAction(
          playRaw,
          ruleTitle: rule.title,
          detailUrl: bestUrl,
          position: idx,
          bypassCache: true,
        );
        if (resolved != null && resolved.trim().isNotEmpty) playRaw = resolved.trim();
      } else if (DslEpisodePlayResolver.isBareNetdiskShareUrl(playRaw)) {
        final entries = await DslEpisodePlayResolver.resolveEntries(
          HikerPlaybackEntry(label: target.title, url: playRaw),
          pageParams: const {},
        );
        if (entries.isNotEmpty) {
          return RuleLocatorResult(
            status: RuleLocatorStatus.resolved,
            playUrl: entries.first.url,
            headers: entries.first.headers,
            ruleName: rule.title,
            message: '已通过本机《${rule.title}》自动接力播放',
          );
        }
      }
      final parsed = HikerActionParser.extractUrlAndHeaders(
        DslCredentialBroker.resolve(playRaw, rule.title).toString(),
      );
      if (parsed.url.trim().isEmpty) {
        return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '未解出有效直链');
      }
      return RuleLocatorResult(
        status: RuleLocatorStatus.resolved,
        playUrl: parsed.url,
        headers: parsed.headers,
        ruleName: rule.title,
        message: '已通过本机《${rule.title}》自动接力播放',
      );
    } catch (e) {
      return RuleLocatorResult(status: RuleLocatorStatus.failed, ruleName: rule.title, message: '规则《${rule.title}》接力异常: $e');
    }
  }

  static Map<String, dynamic> _pickBestMapHit(List<Map<String, dynamic>> items, String query) {
    final normQ = DslFederationEngine.normalizeMediaTitle(query);
    for (final it in items) {
      final normT = DslFederationEngine.normalizeMediaTitle('${it['title'] ?? it['name'] ?? ''}');
      if (normT == normQ || (normQ.isNotEmpty && normT.contains(normQ))) return it;
    }
    return items.first;
  }

  static String _extractMatchedEpisodeUrl(Map<String, dynamic> detail, RuleLocator locator) {
    final playlists = detail['playlists'];
    if (playlists is! List) return '${detail['playUrl'] ?? detail['url'] ?? ''}'.trim();
    for (final pl in playlists) {
      if (pl is! Map) continue;
      final eps = pl['episodes'];
      if (eps is! List || eps.isEmpty) continue;
      final targetTitle = (locator.episodeTitle ?? '').trim();
      if (targetTitle.isNotEmpty) {
        for (final ep in eps) {
          if (ep is Map && '${ep['title'] ?? ep['name'] ?? ''}'.trim() == targetTitle) {
            return '${ep['url'] ?? ''}'.trim();
          }
        }
      }
      final idx = locator.episodeIndex;
      if (idx != null && idx >= 0 && idx < eps.length && eps[idx] is Map) {
        return '${(eps[idx] as Map)['url'] ?? ''}'.trim();
      }
      if (eps.first is Map) return '${(eps.first as Map)['url'] ?? ''}'.trim();
    }
    return '';
  }

  static RuleItem _pickBestRuleHit(List<RuleItem> hits, String query) {
    final normQ = DslFederationEngine.normalizeMediaTitle(query);
    for (final h in hits) {
      final normT = DslFederationEngine.normalizeMediaTitle(h.title);
      if (normT == normQ || (normQ.isNotEmpty && normT.contains(normQ))) return h;
    }
    return hits.first;
  }

  static RuleItem? _pickBestEpisodeRuleItem(List<RuleItem> items, RuleLocator locator) {
    final candidates = items.where((i) {
      final u = i.url?.trim() ?? '';
      return u.isNotEmpty && !u.startsWith('toast://');
    }).toList();
    if (candidates.isEmpty) return null;
    final epTitle = (locator.episodeTitle ?? '').trim();
    if (epTitle.isNotEmpty) {
      for (final c in candidates) {
        if (c.title.trim() == epTitle) return c;
      }
    }
    final idx = locator.episodeIndex;
    if (idx != null && idx >= 0 && idx < candidates.length) return candidates[idx];
    return candidates.first;
  }
}
