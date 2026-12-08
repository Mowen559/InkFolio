import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/dsl/deep_app_host_page.dart';
import '../database/app_database.dart';
import '../history/history_episode_snapshot.dart';
import '../history/history_replay_service.dart';
import 'dsl_app_scope_filter.dart';
import 'dsl_detail_uri_codec.dart';
import 'dsl_isolate_executor.dart';

export 'dsl_detail_uri_codec.dart';

/// DeepApp（含「影客」）与墨海原生 `hk_favorites` / `hk_history` 双向互通桥接器
class DslHistoryFavoriteBridge {
  DslHistoryFavoriteBridge._();

  static const String scheme = DslDetailUriCodec.scheme;
  static String _str(dynamic value) => DslDetailUriCodec.str(value);

  static String buildDetailUri(String appId, Map<String, dynamic> rawParams) =>
      DslDetailUriCodec.buildDetailUri(appId, rawParams);

  static DslDetailRef? parseDetailUri(String? rawUrl) => DslDetailUriCodec.parseDetailUri(rawUrl);

  static Map<String, dynamic> unwrapRouteParams(Map<String, dynamic> raw) =>
      DslDetailUriCodec.unwrapRouteParams(raw);

  static DslDetailRef? resolveDetailRef({
    String? detailUrl,
    String? sourceUrl,
    Map<String, dynamic>? extra,
    HikerRule? matchedRule,
    String? title,
    String? cover,
  }) =>
      DslDetailUriCodec.resolveDetailRef(
        detailUrl: detailUrl,
        sourceUrl: sourceUrl,
        extra: extra,
        matchedRule: matchedRule,
        title: title,
        cover: cover,
      );

  /// 处理 DSL `hostQuery(target: "favorites")` 的查询与写操作（直连墨海 `hk_favorites`）
  static Future<dynamic> executeFavoritesQuery(
    String appId,
    Map<String, dynamic> step, {
    String? appName,
  }) async {
    final action = _str(step['action']).toLowerCase();
    final currentAppOnly = DslAppScopeFilter.isCurrentAppOnly(step, hostAppId: appId);
    if (action.isEmpty || action == 'list') {
      return loadFavoritesForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
    }

    final favId = _resolveFavoriteId(appId, step);
    final fallbackIds = _candidateFavoriteIds(favId, step);
    if (action == 'isfavorite' || action == 'check') {
      final matched = await _findExistingFavoriteId(fallbackIds);
      final fav = matched != null;
      return {'favorited': fav, 'label': fav ? '已收藏 · 点击取消' : '加入收藏', 'favoriteId': matched ?? favId};
    }
    if (action == 'clear') {
      if (currentAppOnly) {
        await DslAppScopeFilter.clearScopedFavorites(appId, appName: appName);
      } else {
        await AppDatabase.instance.clearAllFavorites();
      }
      return const <Map<String, dynamic>>[];
    }
    if (action == 'remove') {
      for (final id in fallbackIds) {
        await AppDatabase.instance.removeFavorite(id);
      }
      if (step['returnList'] == true) {
        return loadFavoritesForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
      }
      return {'favorited': false, 'label': '加入收藏', 'favoriteId': favId};
    }

    final title = _str(step['title']);
    final cover = _str(step['cover']);
    final ruleTitle = await _resolveRuleTitle(
      appId,
      explicitName: _str(step['ruleTitle']).isNotEmpty ? _str(step['ruleTitle']) : appName,
    );

    if (action == 'add') {
      if (favId.isEmpty || title.isEmpty) return const {'favorited': false, 'label': '加入收藏'};
      await AppDatabase.instance.addFavorite(id: favId, ruleTitle: ruleTitle, title: title, detailUrl: favId, picUrl: cover);
      return {'favorited': true, 'label': '已收藏 · 点击取消', 'favoriteId': favId};
    }
    if (action == 'toggle') {
      final matched = await _findExistingFavoriteId(fallbackIds);
      if (matched != null) {
        await AppDatabase.instance.removeFavorite(matched);
        return {'favorited': false, 'label': '加入收藏', 'favoriteId': favId};
      }
      if (favId.isEmpty || title.isEmpty) return const {'favorited': false, 'label': '加入收藏'};
      await AppDatabase.instance.addFavorite(id: favId, ruleTitle: ruleTitle, title: title, detailUrl: favId, picUrl: cover);
      return {'favorited': true, 'label': '已收藏 · 点击取消', 'favoriteId': favId};
    }
    return loadFavoritesForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
  }

  /// 处理 DSL `hostQuery(target: "history")` 的查询、单条删除与全部清空（直连墨海 `hk_history`）
  static Future<dynamic> executeHistoryQuery(
    String appId,
    Map<String, dynamic> step, {
    String? appName,
  }) async {
    final action = _str(step['action']).toLowerCase();
    final currentAppOnly = DslAppScopeFilter.isCurrentAppOnly(step, hostAppId: appId);
    if (action == 'clear') {
      if (currentAppOnly) {
        await DslAppScopeFilter.clearScopedHistory(appId, appName: appName);
      } else {
        await AppDatabase.instance.clearAllHistory();
      }
      return const <Map<String, dynamic>>[];
    }
    if (action == 'clearzero') {
      await AppDatabase.instance.clearZeroProgressHistory();
      return loadHistoryForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
    }
    if (action == 'remove') {
      final rowId = int.tryParse(_str(step['historyId'] ?? step['id']));
      final detailUrl = _str(step['detailUri']).isNotEmpty ? _str(step['detailUri']) : _str(step['detailUrl']);
      await AppDatabase.instance.removeHistoryEntry(
        rowId: rowId,
        detailUrl: detailUrl,
        title: _str(step['title']),
      );
      return loadHistoryForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
    }
    return loadHistoryForDsl(appId, appName: appName, currentAppOnly: currentAppOnly);
  }

  /// 读取墨海统一收藏列表并投影为 DSL 完整可打开卡片
  static Future<List<Map<String, dynamic>>> loadFavoritesForDsl(
    String hostAppId, {
    String? appName,
    bool currentAppOnly = false,
  }) async {
    try {
      final rawRows = await AppDatabase.instance.getAllFavorites();
      final rows = currentAppOnly
          ? rawRows.where((r) => DslAppScopeFilter.isFavoriteOwnedByApp(r, hostAppId: hostAppId, appName: appName)).toList()
          : rawRows;
      final ruleLookup = await _loadRuleLookup();
      final out = <Map<String, dynamic>>[];
      for (final r in rows) {
        try {
          final rawId = _str(r['id']);
          final rawDetail = _str(r['detail_url']);
          final ruleTitle = _str(r['rule_title']);
          final title = _str(r['title']).isNotEmpty ? _str(r['title']) : '未命名';
          final cover = _str(r['pic_url']);
          final parsed = parseDetailUri(rawDetail) ?? parseDetailUri(rawId);
          if (parsed != null) {
            final rp = parsed.routeParams;
            final originUrl = _str(rp['detailUrl']).isNotEmpty ? _str(rp['detailUrl']) : (rawDetail.isNotEmpty ? rawDetail : rawId);
            out.add(<String, dynamic>{
              'id': _str(rp['id']).isNotEmpty ? _str(rp['id']) : rawId,
              'favoriteId': rawId,
              'detailUri': rawDetail.isNotEmpty ? rawDetail : rawId,
              'title': title,
              'cover': cover,
              'badge': ruleTitle.isNotEmpty ? ruleTitle : '收藏',
              'subtitle': _str(rp['artist']).isNotEmpty ? _str(rp['artist']) : ruleTitle,
              if (_str(rp['artist']).isNotEmpty) 'artist': _str(rp['artist']),
              if (_str(rp['kwRid']).isNotEmpty) 'kwRid': _str(rp['kwRid']),
              if (_str(rp['wyId']).isNotEmpty) 'wyId': _str(rp['wyId']),
              if (_str(rp['mediaType']).isNotEmpty) 'mediaType': _str(rp['mediaType']),
              'url': originUrl,
              'detailUrl': originUrl,
              'sourceId': _str(rp['sourceId']),
              'sourceType': _str(rp['sourceType']),
              'apiBase': _str(rp['apiBase']),
            });
            continue;
          }
          final matchedRule = ruleLookup[ruleTitle];
          out.add(<String, dynamic>{
            'id': rawDetail.isNotEmpty ? rawDetail : rawId,
            'favoriteId': rawId,
            'title': title,
            'cover': cover,
            'badge': ruleTitle.isNotEmpty ? ruleTitle : '收藏',
            'subtitle': ruleTitle,
            'url': rawDetail,
            'detailUrl': rawDetail,
            'sourceId': matchedRule?.id ?? ruleTitle,
            'sourceType': matchedRule?.isDeepApp == true ? 'deep-app' : 'hiker-rule',
            'apiBase': '',
          });
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 读取墨海统一观看历史并投影为 DSL 完整可打开卡片（不拿过期 video_url 冒充 detailUrl）
  static Future<List<Map<String, dynamic>>> loadHistoryForDsl(
    String hostAppId, {
    String? appName,
    bool currentAppOnly = false,
  }) async {
    try {
      final rows = await AppDatabase.instance.getHistoryList(limit: 200);
      final matchedHost = <Map<String, dynamic>>[];
      final others = <Map<String, dynamic>>[];
      for (final r in rows) {
        if (DslAppScopeFilter.isHistoryOwnedByApp(r, hostAppId: hostAppId, appName: appName)) {
          matchedHost.add(r);
        } else {
          others.add(r);
        }
      }
      final combined = currentAppOnly ? matchedHost : <Map<String, dynamic>>[...matchedHost, ...others];
      final scopedRows = combined.length > 50 ? combined.take(50).toList() : combined;
      final ruleLookup = await _loadRuleLookup();
      final out = <Map<String, dynamic>>[];
      for (final r in scopedRows) {
        try {
          final ep = _str(r['episode_title']);
          final ruleTitle = _str(r['rule_title']);
          final rawDetail = _str(r['detail_url']);
          final extra = HistoryReplayService.parseExtraJson(r['extra_json']);
          final cover = HistoryEpisodeSnapshot.extractPersistedCoverUrl(extra, rowPicUrl: r['pic_url']?.toString()) ?? '';
          final matchedRule = ruleLookup[ruleTitle];
          final dslRef = resolveDetailRef(
            detailUrl: rawDetail,
            sourceUrl: r['source_url']?.toString(),
            extra: extra,
            matchedRule: matchedRule,
            title: r['series_title']?.toString(),
            cover: cover,
          );
          final base = <String, dynamic>{
            if (r['id'] != null) 'historyId': r['id'],
            'title': _str(r['series_title']).isNotEmpty ? _str(r['series_title']) : '未命名',
            'cover': cover,
            'badge': ep.isNotEmpty ? ep : ruleTitle,
            'subtitle': ruleTitle,
            'episodeTitle': ep,
            'progress': (r['progress'] as num?)?.toInt() ?? 0,
            'duration': (r['duration'] as num?)?.toInt() ?? 0,
          };
          if (dslRef != null) {
            final rp = dslRef.routeParams;
            final originDetail = _str(rp['detailUrl']);
            final canonical = rawDetail.startsWith('$scheme://') ? rawDetail : buildDetailUri(dslRef.appId, rp);
            out.add({
              ...base,
              'id': _str(rp['id']).isNotEmpty ? _str(rp['id']) : canonical,
              'detailUri': canonical,
              'url': originDetail.isNotEmpty ? originDetail : canonical,
              'detailUrl': originDetail.isNotEmpty ? originDetail : canonical,
              'sourceId': _str(rp['sourceId']),
              'sourceType': _str(rp['sourceType']),
              'apiBase': _str(rp['apiBase']),
            });
            continue;
          }
          out.add({
            ...base,
            'id': rawDetail.isNotEmpty ? rawDetail : '${r['id'] ?? ''}',
            'url': rawDetail,
            'detailUrl': rawDetail,
            'sourceId': matchedRule?.id ?? ruleTitle,
            'sourceType': matchedRule?.isDeepApp == true ? 'deep-app' : 'hiker-rule',
            'apiBase': '',
          });
        } catch (_) {}
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// 为 DSL 播放动作生成完整的墨海历史上下文（`detailUri`, `coverUrl`, `detailExtra`, `sourceRef`）
  static ({String detailUri, String coverUrl, Map<String, dynamic> detailExtra, String sourceRef}) buildPlaybackContext({
    required DeepAppPackage pkg,
    required Map<String, dynamic> act,
    required Map<String, dynamic> scope,
  }) {
    final rawRoute = scope['route'] is Map ? Map<String, dynamic>.from(scope['route'] as Map) : const <String, dynamic>{};
    final state = scope['state'] is Map ? Map<String, dynamic>.from(scope['state'] as Map) : const <String, dynamic>{};
    final detail = state['detail'] is Map ? Map<String, dynamic>.from(state['detail'] as Map) : const <String, dynamic>{};
    final item = scope['item'] is Map ? Map<String, dynamic>.from(scope['item'] as Map) : const <String, dynamic>{};

    final cleanRoute = unwrapRouteParams({
      ...rawRoute,
      if (_str(rawRoute['title']).isEmpty && _str(act['title']).isNotEmpty) 'title': _str(act['title']),
      if (_str(rawRoute['cover']).isEmpty && _str(detail['cover']).isNotEmpty) 'cover': _str(detail['cover']),
      if (_str(act['mediaType']).isNotEmpty) 'mediaType': _str(act['mediaType']),
      if (_str(item['kwRid']).isNotEmpty) 'kwRid': _str(item['kwRid']),
      if (_str(item['wyId']).isNotEmpty) 'wyId': _str(item['wyId']),
      if (_str(item['artist']).isNotEmpty || _str(act['episodeTitle']).isNotEmpty)
        'artist': _str(item['artist']).isNotEmpty ? _str(item['artist']) : _str(act['episodeTitle']),
    });
    final detailUri = buildDetailUri(pkg.id, cleanRoute);
    final coverUrl = _str(cleanRoute['cover']).isNotEmpty ? _str(cleanRoute['cover']) : _str(detail['cover']);
    final desc = _str(detail['description']).isNotEmpty ? _str(detail['description']) : _str(cleanRoute['description']);
    final resolvePipe = _str(act['resolvePlayPipeline']);

    final detailExtra = <String, dynamic>{
      if (coverUrl.isNotEmpty) '__coverUrl': coverUrl,
      if (desc.isNotEmpty) '__desc': desc,
      '__dslAppId': pkg.id,
      '__dslPage': 'detail',
      '__dslRoute': cleanRoute,
      if (resolvePipe.isNotEmpty) '__dslResolvePlayPipeline': resolvePipe,
      if (act['params'] is Map && (act['params'] as Map).isNotEmpty)
        '__dslResolvePlayParams': Map<String, dynamic>.from(act['params'] as Map),
    };
    final sourceRef = jsonEncode({
      'engine': 'deep-dsl-v1',
      'appId': pkg.id,
      'resolvePlayPipeline': resolvePipe.isNotEmpty ? resolvePipe : null,
      'params': act['params'] ?? const {},
      'route': cleanRoute,
      if (_str(item['flag']).isNotEmpty) 'flag': _str(item['flag']),
      if (_str(item['url']).isNotEmpty) 'itemUrl': _str(item['url']),
    });
    return (detailUri: detailUri, coverUrl: coverUrl, detailExtra: detailExtra, sourceRef: sourceRef);
  }

  /// 起播时立写一条初始历史（不覆盖同集已有断点进度，保证墨海「播放足迹」实时可见）
  static Future<void> recordInitialPlaybackHistory({
    required DeepAppPackage pkg,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUri,
    required String videoUrl,
    required String coverUrl,
    required String mediaType,
    required String sourceRef,
    required Map<String, dynamic> detailExtra,
    List<Map<String, String>>? episodes,
    int episodeIndex = 0,
  }) async {
    if (seriesTitle.trim().isEmpty && detailUri.trim().isEmpty) return;
    try {
      final extraJson = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: episodes,
        episodeIndex: episodeIndex,
        detailExtra: detailExtra,
      );
      await AppDatabase.instance.recordHistory(
        ruleTitle: pkg.name,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUri,
        videoUrl: videoUrl,
        picUrl: coverUrl.isNotEmpty ? coverUrl : null,
        mediaType: mediaType,
        sourceUrl: sourceRef,
        extraJson: extraJson,
        progress: 0,
        duration: 0,
      );
    } catch (_) {}
  }

  /// 从墨海「收藏与足迹」或历史回溯无缝打开 DeepApp 详情页（如影客）
  static Future<bool> tryOpenDslDetail(
    NavigatorState navigator, {
    required String detailUrl,
    String? sourceUrl,
    Map<String, dynamic>? extra,
    HikerRule? matchedRule,
    String? title,
    String? cover,
    String? autoPlayEpisodeTitle,
    int? progressSec,
  }) async {
    final ref = resolveDetailRef(
      detailUrl: detailUrl,
      sourceUrl: sourceUrl,
      extra: extra,
      matchedRule: matchedRule,
      title: title,
      cover: cover,
    );
    if (ref == null) return false;

    DeepAppPackage? pkg = await DslAppRepository.resolveAppById(ref.appId);
    if (pkg == null && matchedRule != null && matchedRule.isDeepApp) {
      var sourceJson = matchedRule.sourceJson;
      if (sourceJson == null || sourceJson.trim().isEmpty) {
        final fullRule = await AppDatabase.instance.getRuleById(matchedRule.id);
        sourceJson = fullRule?.sourceJson;
      }
      if (sourceJson != null && sourceJson.trim().isNotEmpty) {
        try {
          pkg = DeepAppPackage.fromJson(jsonDecode(sourceJson) as Map<String, dynamic>);
        } catch (_) {}
      }
    }
    if (pkg == null || !pkg.mobilePages.containsKey(ref.page)) return false;

    final routeParams = <String, dynamic>{
      ...ref.routeParams,
      if ((autoPlayEpisodeTitle ?? '').trim().isNotEmpty) 'autoPlayEpisodeTitle': autoPlayEpisodeTitle!.trim(),
      if ((progressSec ?? 0) > 3) 'initialProgress': progressSec,
    };
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(pkg: pkg!, initialPage: ref.page, routeParams: routeParams),
      ),
    );
    return true;
  }

  /// 墨海「我的收藏」统一点击入口：DeepApp 收藏回跳至 `DeepAppHostPage`，海阔收藏走 `/detail`
  static Future<void> openFavoriteEntry(
    BuildContext context,
    Map<String, dynamic> item, {
    required String title,
    required String ruleTitle,
    required String detailUrl,
    String? picUrl,
    HikerRule? matchedRule,
    int fallbackIndex = 0,
  }) async {
    final nav = Navigator.of(context);
    final openedDsl = await tryOpenDslDetail(
      nav,
      detailUrl: detailUrl,
      matchedRule: matchedRule,
      title: title,
      cover: picUrl,
    );
    if (openedDsl || !context.mounted) return;
    final effectiveRule = matchedRule ??
        HikerRule(id: 'fav_$fallbackIndex', title: ruleTitle, author: '', version: '1.0', url: detailUrl);
    await nav.pushNamed('/detail', arguments: {
      'rule': effectiveRule,
      'item': RuleItem(title: title, img: picUrl, url: detailUrl),
      'targetUrl': detailUrl,
    });
  }

  static String _resolveFavoriteId(String appId, Map<String, dynamic> step) {
    final explicit = _str(step['favoriteId']);
    if (explicit.startsWith('$scheme://')) return explicit;
    return buildDetailUri(appId, {
      'id': step['itemId'] ?? step['id'],
      'sourceId': step['sourceId'],
      'sourceType': step['sourceType'],
      'apiBase': step['apiBase'] ?? step['apiBaseUrl'],
      'detailUrl': step['detailUrl'] ?? step['url'],
      'title': step['title'],
    });
  }

  static List<String> _candidateFavoriteIds(String canonical, Map<String, dynamic> step) {
    final out = <String>[];
    for (final s in [canonical, _str(step['favoriteId']), _str(step['detailUrl'])]) {
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }
    return out;
  }

  static Future<String?> _findExistingFavoriteId(List<String> candidates) async {
    for (final id in candidates) {
      if (await AppDatabase.instance.isFavorite(id)) return id;
    }
    return null;
  }

  static Future<String> _resolveRuleTitle(String appId, {String? explicitName}) async {
    if ((explicitName ?? '').trim().isNotEmpty) return explicitName!.trim();
    final pkg = await DslAppRepository.resolveAppById(appId);
    if (pkg != null && pkg.name.trim().isNotEmpty) return pkg.name.trim();
    return appId;
  }

  static Future<Map<String, HikerRule>> _loadRuleLookup() async {
    try {
      final rules = await AppDatabase.instance.getAllRuleMetadata();
      return {for (final r in rules) r.title: r, for (final r in rules) r.id: r};
    } catch (_) {
      return const {};
    }
  }
}
