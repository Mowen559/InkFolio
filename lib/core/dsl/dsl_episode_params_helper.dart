import 'dart:convert';

/// 抽屉选集元数据打包、真实下标定位与 `pageParams` 单集参数合并辅助器
class DslEpisodeParamsHelper {
  DslEpisodeParamsHelper._();

  /// 构建抽屉选集条目，保留多线载荷、flag 及单集扩展定位参数（如 fid/stoken/shareFidToken/pwd 等）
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
      if (k.isEmpty || ignored.contains(k) || v == null || v is List) return;
      final s = v.toString().trim();
      if (s.isNotEmpty) itemMeta[k] = v is bool || v is num ? v : s;
    });
    final name = '${ep['name'] ?? ''}'.trim();
    if (name.isNotEmpty && itemMeta.isNotEmpty) itemMeta['name'] = name;
    return {
      'title': '${ep['name'] ?? "第 ${index + 1} 集"}',
      'url': payload,
      if (flag.isNotEmpty) 'flag': flag,
      if (urlFlags.isNotEmpty) 'dslUrlFlags': jsonEncode(urlFlags),
      if (itemMeta.isNotEmpty) 'dslItem': jsonEncode(itemMeta),
    };
  }

  /// 根据点击作用域项与抽屉集数列表匹配真实选集下标（支持 fid 与标题精准定位）
  static int resolveEpisodeIndex({
    required Map<String, dynamic> scope,
    required List<Map<String, String>>? drawerEpisodes,
    required String epTitle,
  }) {
    final epIndex = scope['index'] is int ? scope['index'] as int : 0;
    if (drawerEpisodes == null || drawerEpisodes.isEmpty) return 0;
    final item = scope['item'] is Map ? scope['item'] as Map : null;
    final itemFid = '${item?['fid'] ?? ''}'.trim();
    final itemName = '${item?['name'] ?? ''}'.trim();
    final targetTitle = epTitle.isNotEmpty ? epTitle : itemName;
    final hitIdx = drawerEpisodes.indexWhere((e) {
      if (itemFid.isNotEmpty &&
          (e['dslItem'] ?? '').contains('"fid":"$itemFid"')) return true;
      return targetTitle.isNotEmpty && e['title'] == targetTitle;
    });
    return (hitIdx >= 0 ? hitIdx : epIndex).clamp(0, drawerEpisodes.length - 1);
  }

  /// 将目标剧集的 `flag`、`dslUrlFlags` 与单集扩展定位字段（`dslItem`）合并进 `pageParams`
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
    Map<String, dynamic>? decodedItem;
    final rawItem = '${rawEp['dslItem'] ?? ''}'.trim();
    if (rawItem.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawItem);
        if (parsed is Map && parsed.isNotEmpty) {
          decodedItem = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {}
    }
    Map<String, dynamic>? decodedParams;
    final rawParams = '${rawEp['dslParams'] ?? ''}'.trim();
    if (rawParams.isNotEmpty) {
      try {
        final parsed = jsonDecode(rawParams);
        if (parsed is Map && parsed.isNotEmpty) {
          decodedParams = Map<String, dynamic>.from(parsed);
        }
      } catch (_) {}
    }
    if (epFlag.isEmpty &&
        (decodedFlags == null || decodedFlags.isEmpty) &&
        (decodedItem == null || decodedItem.isEmpty) &&
        (decodedParams == null || decodedParams.isEmpty)) {
      return baseParams;
    }
    final resolveParams = baseParams?['__dslResolvePlayParams'] is Map
        ? Map<String, dynamic>.from(
            baseParams!['__dslResolvePlayParams'] as Map)
        : <String, dynamic>{};
    return {
      if (baseParams != null) ...baseParams,
      if (decodedParams != null && decodedParams.isNotEmpty)
        '__dslResolvePlayParams': {...resolveParams, ...decodedParams},
      if (epFlag.isNotEmpty) '__dslCurrentFlag': epFlag,
      if (decodedFlags != null && decodedFlags.isNotEmpty)
        '__dslUrlFlags': decodedFlags,
      if (decodedItem != null && decodedItem.isNotEmpty)
        '__dslTrackItem': decodedItem,
    };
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
}
