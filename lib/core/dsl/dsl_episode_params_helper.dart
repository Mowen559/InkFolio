import 'dart:convert';
import 'dsl_expression_and_extractors.dart';

/// 抽屉选集元数据打包、真实下标定位与 `pageParams` 单集参数合并辅助器
class DslEpisodeParamsHelper {
  DslEpisodeParamsHelper._();

  static final RegExp _directMediaExtPattern = RegExp(
    r'\.(?:m3u8|mp4|flv|mkv|ts|mpd|webm|mov|m4s|mp3|m4a|flac|aac|ogg|wav)(?:$|[?#])',
    caseSensitive: false,
  );

  /// 判断 HTTP(S) URL 是否已经具备直接媒体流/文件特征（用于避免对已解析直链重复调用 resolvePlay）
  static bool isLikelyDirectMediaHttpUrl(String cleanUrl) {
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null) return false;
    final path = uri.path;
    if (_directMediaExtPattern.hasMatch(path) ||
        _directMediaExtPattern.hasMatch(cleanUrl)) {
      return true;
    }
    return false;
  }

  /// 构建抽屉选集条目，保留多线载荷、flag 及单集扩展定位参数（如 fid/stoken/shareFidToken/pwd/headers 等）
  static Map<String, String> buildDrawerEpisodeEntry(
    Map<dynamic, dynamic> ep, {
    required int index,
    required String payload,
    required String flag,
    required Map<String, String> urlFlags,
  }) {
    const ignored = {
      'title',
      'name',
      'url',
      'urls',
      'flag',
      'urlFlags',
      'backupSources'
    };
    final itemMeta = <String, dynamic>{};
    ep.forEach((rawKey, v) {
      final k = '$rawKey'.trim();
      if (k.isEmpty || ignored.contains(k) || v == null) return;
      if (v is Map) {
        if (v.isNotEmpty) itemMeta[k] = Map<String, dynamic>.from(v);
        return;
      }
      if (v is List) return;
      final s = v.toString().trim();
      if (s.isNotEmpty) itemMeta[k] = v is bool || v is num ? v : s;
    });
    final name = '${ep['name'] ?? ''}'.trim();
    if (name.isNotEmpty) itemMeta['name'] = name;
    final rawUrl = '${ep['url'] ?? ''}'.trim();
    if (rawUrl.isNotEmpty) itemMeta['url'] = rawUrl;
    if (flag.isNotEmpty) itemMeta['flag'] = flag;
    return {
      'title': '${ep['name'] ?? "第 ${index + 1} 集"}',
      'url': payload,
      if (flag.isNotEmpty) 'flag': flag,
      if (urlFlags.isNotEmpty) 'dslUrlFlags': jsonEncode(urlFlags),
      if (itemMeta.isNotEmpty) 'dslItem': jsonEncode(itemMeta),
    };
  }

  /// 根据点击作用域项与抽屉集数列表匹配真实选集下标（支持 fid、url 与标题精准定位）
  static int resolveEpisodeIndex({
    required Map<String, dynamic> scope,
    required List<Map<String, String>>? drawerEpisodes,
    required String epTitle,
  }) {
    final epIndex = scope['index'] is int ? scope['index'] as int : 0;
    if (drawerEpisodes == null || drawerEpisodes.isEmpty) return 0;
    final item = scope['item'] is Map ? scope['item'] as Map : null;
    final itemFid = '${item?['fid'] ?? ''}'.trim();
    final itemUrl = '${item?['url'] ?? ''}'.trim();
    final itemName = '${item?['name'] ?? ''}'.trim();
    final targetTitle = epTitle.isNotEmpty ? epTitle : itemName;
    final hitIdx = drawerEpisodes.indexWhere((e) {
      if (itemFid.isNotEmpty &&
          (e['dslItem'] ?? '').contains('"fid":"$itemFid"')) return true;
      if (itemUrl.isNotEmpty &&
          (e['url'] == itemUrl ||
              (e['dslItem'] ?? '').contains('"url":${jsonEncode(itemUrl)}'))) {
        return true;
      }
      return targetTitle.isNotEmpty && e['title'] == targetTitle;
    });
    return (hitIdx >= 0 ? hitIdx : epIndex).clamp(0, drawerEpisodes.length - 1);
  }

  /// 将目标剧集的 `flag`、`dslUrlFlags`、单集扩展定位字段（`dslItem`）与海阔 `itemExtra` 合并进 `pageParams`
  static Map<String, dynamic>? withEpisodeParams(
    Map<String, dynamic>? baseParams,
    List<dynamic>? episodes,
    int epIndex,
  ) {
    if (episodes == null || epIndex < 0 || epIndex >= episodes.length) {
      return baseParams;
    }
    final rawEp = episodes[epIndex];
    if (rawEp is! Map) return baseParams;
    final epFlag = '${rawEp['flag'] ?? ''}'.trim();
    final rawUrlFlags = '${rawEp['dslUrlFlags'] ?? ''}'.trim();
    Map<String, String>? decodedFlags;
    if (rawUrlFlags.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawUrlFlags);
        if (parsed is Map) {
          decodedFlags = {
            for (final e in parsed.entries)
              if ('${e.key}'.trim().isNotEmpty &&
                  '${e.value}'.trim().isNotEmpty)
                '${e.key}'.trim(): '${e.value}'.trim(),
          };
        }
      } catch (_) {}
    }
    Map<String, dynamic>? decodedItem = _decodeJsonMap(rawEp['dslItem']);
    Map<String, dynamic>? decodedParams = _decodeJsonMap(rawEp['dslParams']);
    Map<String, dynamic>? decodedItemExtra = _decodeJsonMap(rawEp['itemExtra']);

    if (epFlag.isEmpty &&
        decodedFlags == null &&
        decodedItem == null &&
        decodedParams == null &&
        decodedItemExtra == null) {
      return baseParams;
    }
    final resolveParams = baseParams?['__dslResolvePlayParams'] is Map
        ? Map<String, dynamic>.from(
            baseParams!['__dslResolvePlayParams'] as Map)
        : <String, dynamic>{};
    return {
      if (baseParams != null) ...baseParams,
      if (decodedItemExtra != null) ...decodedItemExtra,
      if (decodedParams != null)
        '__dslResolvePlayParams': {...resolveParams, ...decodedParams},
      if (epFlag.isNotEmpty) '__dslCurrentFlag': epFlag,
      if (decodedFlags != null) '__dslUrlFlags': decodedFlags,
      if (decodedItem != null) '__dslTrackItem': decodedItem,
    };
  }

  /// 为当前切集目标动态构造 `resolvePlay` 的 `item` 与 `params`（彻底消除首集静态参数残留）
  static ({Map<String, dynamic> item, Map<String, dynamic> params})
      buildResolvePlayInputs({
    required Map<String, dynamic> pageParams,
    required String rawUrl,
    required String flag,
    required Map<String, dynamic> route,
  }) {
    final trackItem = pageParams['__dslTrackItem'] is Map
        ? Map<String, dynamic>.from(pageParams['__dslTrackItem'] as Map)
        : <String, dynamic>{};
    trackItem['url'] = rawUrl;
    if (flag.isNotEmpty) trackItem['flag'] = flag;

    final baseParams = pageParams['__dslResolvePlayParams'] is Map
        ? Map<String, dynamic>.from(pageParams['__dslResolvePlayParams'] as Map)
        : <String, dynamic>{};
    final template = pageParams['__dslResolvePlayParamsTemplate'];
    if (template is Map && template.isNotEmpty) {
      final evalScope = <String, dynamic>{
        'item': trackItem,
        if (pageParams['__dslState'] is Map)
          'state': Map<String, dynamic>.from(pageParams['__dslState'] as Map),
        'route': route,
        'url': rawUrl,
        if (flag.isNotEmpty) 'flag': flag,
      };
      final evaluated = DslExpressionAndExtractors.evaluate(template, evalScope);
      if (evaluated is Map) {
        final merged = <String, dynamic>{...baseParams};
        evaluated.forEach((k, v) {
          final key = '$k';
          if (v != null && ('$v'.trim().isNotEmpty || !merged.containsKey(key))) {
            merged[key] = v;
          }
        });
        return (item: trackItem, params: merged);
      }
    }

    // 兼容无模板的历史快照：同步刷新常见集级参数键，防止仍指向首集 URL/ID/Flag
    final synced = <String, dynamic>{...baseParams};
    if (synced.containsKey('url')) synced['url'] = rawUrl;
    if (synced.containsKey('id') && !route.containsValue(synced['id'])) {
      synced['id'] = rawUrl;
    }
    if (synced.containsKey('episodeId')) synced['episodeId'] = rawUrl;
    if (flag.isNotEmpty && synced.containsKey('flag')) synced['flag'] = flag;
    if (synced.containsKey('urls')) synced.remove('urls');
    return (item: trackItem, params: synced);
  }

  static String resolveFlagForUrl(
      String rawUrl, Map<String, dynamic>? pageParams) {
    final trimmed = rawUrl.trim();
    final rawFlags = pageParams?['__dslUrlFlags'];
    if (rawFlags is Map) {
      final hit = rawFlags[trimmed] ?? rawFlags[rawUrl];
      if (hit != null && '$hit'.trim().isNotEmpty) return '$hit'.trim();
    }
    return '${pageParams?['__dslCurrentFlag'] ?? ''}'.trim();
  }

  static Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    final str = '${raw ?? ''}'.trim();
    if (str.isEmpty) return null;
    try {
      final parsed = jsonDecode(str);
      if (parsed is Map && parsed.isNotEmpty) {
        return Map<String, dynamic>.from(parsed);
      }
    } catch (_) {}
    return null;
  }
}
