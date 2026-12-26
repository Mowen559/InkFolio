import 'dart:convert';
import 'package:flutter/material.dart';
import '../engine/python/tvbox_spider_adapter.dart';
import '../player/hiker_media_action.dart';
import '../toolkits/netdisk_share_resolver.dart';
import 'dsl_episode_play_resolver.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_hiker_interop_helper.dart';

/// DeepPage DSL 播放载荷打包、`resolvePlay` 归一化与抽屉剧集上下文提取助手
class DslPlayPayloadHelper {
  DslPlayPayloadHelper._();

  /// 解析 `playMedia` 剧名与集名：优先尊重显式 `seriesTitle`，防止 `act['title']` 传集名时锁死播放器左上角标题
  static ({String seriesTitle, String episodeTitle, String fullTitle}) resolveMediaTitles({
    required Map<String, dynamic> act,
    required Map<String, dynamic> scope,
    required String fallbackName,
  }) {
    final explicitSeries = '${act['seriesTitle'] ?? ''}'.trim();
    final explicitEp = '${act['episodeTitle'] ?? ''}'.trim();
    final rawTitle = '${act['title'] ?? ''}'.trim();
    final detailMap = scope['state'] is Map && (scope['state'] as Map)['detail'] is Map
        ? (scope['state'] as Map)['detail'] as Map
        : const {};
    final detailTitle = '${detailMap['title'] ?? ''}'.trim();
    final routeTitle = scope['route'] is Map ? '${(scope['route'] as Map)['title'] ?? ''}'.trim() : '';

    final String series;
    if (explicitSeries.isNotEmpty) {
      series = explicitSeries;
    } else if (explicitEp.isNotEmpty && rawTitle.isNotEmpty) {
      series = rawTitle;
    } else if (detailTitle.isNotEmpty) {
      series = detailTitle;
    } else if (routeTitle.isNotEmpty && routeTitle != rawTitle) {
      series = routeTitle;
    } else if (rawTitle.isNotEmpty) {
      series = rawTitle;
    } else {
      series = fallbackName.trim();
    }

    final String ep;
    if (explicitEp.isNotEmpty) {
      ep = explicitEp;
    } else if (rawTitle.isNotEmpty && rawTitle != series) {
      ep = rawTitle;
    } else {
      ep = '';
    }
    final full = (ep.isNotEmpty && ep != series) ? '$series $ep'.trim() : series;
    return (seriesTitle: series, episodeTitle: ep, fullTitle: full);
  }

  static String encodeMultiSourcePayload(
    dynamic rawUrls,
    String fallbackUrl, {
    Map<String, String> fallbackHeaders = const {},
    bool prependFallback = false,
    String removeRawUrl = '',
  }) {
    final urls = <String>[];
    final names = <String>[];
    final cleanRemove = removeRawUrl.trim();
    if (rawUrls is List) {
      for (final entry in rawUrls) {
        final rawU =
            entry is Map ? '${entry['url'] ?? ''}'.trim() : '$entry'.trim();
        if (rawU.isEmpty ||
            (prependFallback &&
                cleanRemove.isNotEmpty &&
                rawU == cleanRemove)) {
          continue;
        }
        final mergedHdrs = <String, String>{
          ...fallbackHeaders,
          if (entry is Map)
            ...DslHikerInteropHelper.coerceHeaderMap(
                entry['headers'] ?? entry['header']),
        };
        final packed =
            DslHikerInteropHelper.packHeadersIntoUrl(rawU, mergedHdrs);
        if (packed.isEmpty || urls.contains(packed)) continue;
        final rawName = entry is Map
            ? '${entry['name'] ?? entry['label'] ?? ''}'.trim()
            : '';
        urls.add(packed);
        names.add(rawName.isNotEmpty ? rawName : '优选源 ${urls.length}');
      }
    }
    final packedFallback = DslHikerInteropHelper.packHeadersIntoUrl(
        fallbackUrl.trim(), fallbackHeaders);
    if (packedFallback.isNotEmpty) {
      if (prependFallback) {
        final existingIdx = urls.indexOf(packedFallback);
        if (existingIdx > 0) {
          final existingName = names.removeAt(existingIdx);
          urls.removeAt(existingIdx);
          urls.insert(0, packedFallback);
          names.insert(0, existingName);
        } else if (existingIdx < 0) {
          urls.insert(0, packedFallback);
          names.insert(0, urls.length == 1 ? '默认' : '优选直连');
        }
      } else if (urls.isEmpty) {
        urls.add(packedFallback);
        names.add('默认');
      }
    }
    if (urls.isEmpty) return '';
    if (urls.length == 1 &&
        (names.first == '默认' || names.first.startsWith('优选源')))
      return urls.first;
    return jsonEncode({'names': names, 'urls': urls});
  }

  /// 归一化 `resolvePlay` 返回载荷，兼容 `{ok, data}`、`url` 配对列表与 `toast://` / `msg` 错误提取
  static ({
    String streamUrl,
    dynamic candidateUrls,
    Map<String, String> headers,
    String error,
  }) applyResolvedPlayOutcome({
    required dynamic resolvedData,
    required String initialUrl,
    required dynamic candidateUrls,
    required Map<String, String> headers,
  }) {
    var outUrl = initialUrl;
    var outCandidates = candidateUrls;
    var outHeaders = Map<String, String>.from(headers);
    var outErr = '';

    if (resolvedData is Map) {
      var effective = Map<String, dynamic>.from(resolvedData);
      if (effective['ok'] == true &&
          effective.containsKey('data') &&
          effective['url'] == null &&
          effective['urls'] == null) {
        final norm = TvBoxSpiderAdapter.normalizePlayerContent(effective);
        if (norm.isNotEmpty) effective = {...effective, ...norm};
      } else if (effective['url'] is List ||
          '${effective['url'] ?? ''}'
              .trim()
              .toLowerCase()
              .startsWith('toast://')) {
        effective = {
          ...effective,
          ...TvBoxSpiderAdapter.normalizePlayerContent(effective)
        };
      }
      if (effective['urls'] is List && (effective['urls'] as List).isNotEmpty) {
        outCandidates = effective['urls'];
      }
      if (effective['url'] != null) outUrl = effective['url'].toString();
      outHeaders = {
        ...outHeaders,
        ...DslHikerInteropHelper.coerceHeaderMap(
            effective['headers'] ?? effective['header'])
      };
      outErr =
          '${effective['error'] ?? effective['msg'] ?? effective['message'] ?? ''}'
              .trim();
    } else if (resolvedData is String) {
      final trimmed = resolvedData.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        try {
          return applyResolvedPlayOutcome(
            resolvedData: jsonDecode(trimmed),
            initialUrl: initialUrl,
            candidateUrls: candidateUrls,
            headers: headers,
          );
        } catch (_) {}
      }
      outUrl = resolvedData;
    }

    if (outUrl.trim().toLowerCase().startsWith('toast://')) {
      final msg = outUrl.trim().substring(8).trim();
      if (outErr.isEmpty && msg.isNotEmpty) outErr = msg;
      outUrl = '';
    } else if (isInvalidResolvedMediaUrl(outUrl)) {
      outUrl = '';
    }

    if (outUrl.trim().isEmpty &&
        outErr.isEmpty &&
        (outCandidates is! List || outCandidates.isEmpty) &&
        NetdiskShareResolver.detectProvider(initialUrl) != null) {
      outUrl = initialUrl;
    }
    return (
      streamUrl: outUrl,
      candidateUrls: outCandidates,
      headers: outHeaders,
      error: outErr
    );
  }

  static void showPlayErrorSnackBar(BuildContext context, String message) {
    if (!context.mounted || message.trim().isEmpty) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message.trim())));
  }

  static Map? pickActivePlaylist(
      List rawPlaylists, Map<String, dynamic> scope) {
    final clicked = scope['item'] is Map ? scope['item'] as Map : null;
    final itemId = '${clicked?['id'] ?? ''}'.trim();
    final itemUrl = '${clicked?['url'] ?? ''}'.trim();
    final itemFlag = '${clicked?['flag'] ?? ''}'.trim();
    final itemName = '${clicked?['name'] ?? ''}'.trim();
    Map? fallback;
    for (final pl in rawPlaylists) {
      if (pl is! Map ||
          pl['episodes'] is! List ||
          (pl['episodes'] as List).isEmpty) continue;
      fallback ??= pl;
      if (clicked == null) break;
      final plName = '${pl['sourceName'] ?? ''}'.trim();
      for (final ep in (pl['episodes'] as List).whereType<Map>()) {
        if (itemId.isNotEmpty && '${ep['id'] ?? ''}'.trim() == itemId)
          return pl;
        if (itemUrl.isNotEmpty && '${ep['url'] ?? ''}'.trim() == itemUrl)
          return pl;
        if (itemFlag.isNotEmpty &&
            ('${ep['flag'] ?? plName}'.trim() == itemFlag) &&
            itemName.isNotEmpty &&
            '${ep['name'] ?? ''}'.trim() == itemName) {
          return pl;
        }
      }
    }
    return fallback;
  }

  static List<Map<String, String>>? extractDrawerEpisodes(
      Map<String, dynamic> scope) {
    final rawPlaylists =
        DslExpressionAndExtractors.readPath(scope, 'state.detail.playlists') ??
            DslExpressionAndExtractors.readPath(scope, 'route.playlists') ??
            DslExpressionAndExtractors.readPath(scope, 'item.playlists');
    if (rawPlaylists is! List || rawPlaylists.isEmpty) return null;
    final activePl = pickActivePlaylist(rawPlaylists, scope);
    final eps = activePl?['episodes'];
    if (eps is! List || eps.isEmpty) return null;
    final plFlag = '${activePl?['sourceName'] ?? ''}'.trim();
    final out = <Map<String, String>>[];
    for (var i = 0; i < eps.length; i++) {
      final ep = eps[i];
      if (ep is! Map) continue;
      final rawUrl = '${ep['url'] ?? ''}'.trim();
      final payload = encodeMultiSourcePayload(ep['urls'], rawUrl);
      if (payload.isEmpty) continue;
      final epFlag = '${ep['flag'] ?? plFlag}'.trim();
      final urlFlags = <String, String>{};
      if (ep['urlFlags'] is Map) {
        (ep['urlFlags'] as Map).forEach((k, v) {
          final key = '$k'.trim();
          final val = '$v'.trim();
          if (key.isNotEmpty && val.isNotEmpty) urlFlags[key] = val;
        });
      }
      if (rawUrl.isNotEmpty &&
          epFlag.isNotEmpty &&
          !urlFlags.containsKey(rawUrl)) {
        urlFlags[rawUrl] = epFlag;
      }
      out.add(DslEpisodePlayResolver.buildDrawerEpisodeEntry(
        ep,
        index: i,
        payload: payload,
        flag: epFlag,
        urlFlags: urlFlags,
      ));
    }
    return out.isNotEmpty ? out : null;
  }

  static List<Map<String, String>> buildLiveChannelEpisodes(
      dynamic rawChannels) {
    if (rawChannels is! List) {
      return const [];
    }
    final out = <Map<String, String>>[];
    for (final raw in rawChannels) {
      if (raw is! Map) {
        continue;
      }
      final row = Map<String, dynamic>.from(raw);
      final rawUrl = '${row['url'] ?? ''}'.trim();
      final headers = DslHikerInteropHelper.coerceHeaderMap(
          row['headers'] ?? row['header']);
      final payload = encodeMultiSourcePayload(row['urls'], rawUrl,
          fallbackHeaders: headers, prependFallback: true);
      if (payload.isEmpty) {
        continue;
      }
      final title = '${row['title'] ?? row['name'] ?? '未命名频道'}'.trim();
      final channelKey = '${row['channelKey'] ?? row['id'] ?? ''}'.trim();
      final params = <String, dynamic>{
        if (row['params'] is Map)
          ...Map<String, dynamic>.from(row['params'] as Map),
        for (final key in const ['sourceId', 'sourceType', 'apiBase', 'id'])
          if ('${row[key] ?? ''}'.trim().isNotEmpty) key: row[key],
        'url': rawUrl,
        'urls': row['urls'] ?? const [],
        'headers': headers,
      };
      final item = <String, dynamic>{
        'title': title,
        'name': title,
        if (channelKey.isNotEmpty) 'channelKey': channelKey,
        for (final key in const [
          'sourceId',
          'sourceType',
          'group',
          'logo',
          'cover',
          'pic'
        ])
          if ('${row[key] ?? ''}'.trim().isNotEmpty) key: row[key],
      };
      out.add({
        'title': title,
        'url': payload,
        'dslItem': jsonEncode(item),
        'dslParams': jsonEncode(params),
      });
    }
    return out;
  }

  static int resolveLiveChannelIndex(
    List<Map<String, String>>? episodes,
    String channelKey,
  ) {
    if (episodes == null || episodes.isEmpty || channelKey.trim().isEmpty) {
      return 0;
    }
    for (var index = 0; index < episodes.length; index++) {
      try {
        final item = jsonDecode(episodes[index]['dslItem'] ?? '');
        if (item is Map && '${item['channelKey'] ?? ''}' == channelKey) {
          return index;
        }
      } catch (_) {}
    }
    return 0;
  }
}
