import 'dart:convert';
import 'package:dio/dio.dart';
import 'dsl_resource_source_store.dart';
import 'live_playlist_channel_identity.dart';
import 'live_playlist_catalog_session.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';
import 'yingke_live_state_store.dart';

/// 本地/在线 M3U/TXT 直播列表四段式目录辅助器
class LivePlaylistCatalogHelper {
  LivePlaylistCatalogHelper._();
  static final LivePlaylistCatalogSession session =
      LivePlaylistCatalogSession();

  static Future<List<Map<String, dynamic>>> refreshAndPersist(
    ToolkitResourceEntry entry, {
    Dio? dio,
    String appId = '',
  }) async {
    return loadChannels(entry, dio: dio, appId: appId, force: true);
  }

  static Future<List<Map<String, dynamic>>> loadChannels(
    ToolkitResourceEntry entry, {
    Dio? dio,
    CancelToken? cancelToken,
    String appId = '',
    bool force = false,
  }) async {
    final savedStatus = entry.liveLoadStatus.isNotEmpty
        ? entry.liveLoadStatus
        : (entry.cachedChannels.isNotEmpty ? 'ready' : 'idle');
    await _saveSourceLoad(
      appId,
      entry.id,
      entry.cachedChannels.length,
      savedStatus,
      atMs: entry.liveLastLoadAtMs,
    );
    return session.load(
      sourceId: entry.id,
      cachedChannels: identifiedChannels(entry.id, entry.cachedChannels),
      cachedStatus: entry.liveLoadStatus,
      cachedAtMs: entry.liveLastLoadAtMs,
      force: force,
      fetch: () async {
        final url = entry.baseUrl.trim();
        if (!url.startsWith('http://') && !url.startsWith('https://')) {
          if (entry.cachedChannels.isNotEmpty) {
            return identifiedChannels(entry.id, entry.cachedChannels);
          }
          throw const FormatException('该直播源没有可刷新的网络地址。');
        }
        final loading = entry.copyWith(liveLoadStatus: 'loading');
        await DslResourceSourceStore.upsert(loading);
        try {
          final response = await (dio ?? Dio()).get<String>(
            url,
            cancelToken: cancelToken,
            options: Options(
              headers: _headers(entry.ext),
              sendTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              validateStatus: (_) => true,
            ),
          );
          final status = response.statusCode ?? 0;
          if (status < 200 || status >= 300 || response.data == null) {
            throw FormatException('直播列表加载失败（HTTP $status）。');
          }
          final channels = identifiedChannels(
            entry.id,
            TvBoxLiveParser.parseLivePlaylistText(response.data!),
          );
          await _persistResult(entry, channels);
          await _saveSourceLoad(
            appId,
            entry.id,
            channels.length,
            channels.isEmpty ? 'empty' : 'ready',
          );
          return channels;
        } catch (_) {
          await _saveSourceLoad(
            appId,
            entry.id,
            entry.cachedChannels.length,
            'failed',
          );
          await DslResourceSourceStore.upsert(entry.copyWith(
            liveLoadStatus: 'failed',
            liveLastLoadAtMs: DateTime.now().millisecondsSinceEpoch,
          ));
          rethrow;
        }
      },
    );
  }

  static Future<void> _persistResult(
    ToolkitResourceEntry entry,
    List<Map<String, dynamic>> channels,
  ) =>
      DslResourceSourceStore.upsert(entry.copyWith(
        cachedChannels: identifiedChannels(entry.id, channels),
        liveLoadStatus: channels.isEmpty ? 'empty' : 'ready',
        liveLastLoadAtMs: DateTime.now().millisecondsSinceEpoch,
      ));

  static Future<dynamic> handleStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required String itemId,
    required String title,
    required Dio dio,
    String appId = '',
    CancelToken? cancelToken,
  }) async {
    final channels = await loadChannels(
      entry,
      dio: dio,
      appId: appId,
      cancelToken: cancelToken,
    );
    if (stage == 'categories') {
      final groups = <String>{
        for (final ch in channels) '${ch['group'] ?? '全部频道'}'
      };
      return [
        const {'label': '全部频道', 'value': ''},
        for (final g in groups) {'label': g, 'value': g},
      ];
    }
    if (stage == 'detail') {
      return {
        'id': itemId,
        'title': title,
        'playlists': [
          {
            'name': '直播线路',
            'episodes': [
              {
                'name': '立即播放',
                'url': itemId,
                ..._itemPlayback(channels, itemId)
              }
            ],
          }
        ],
      };
    }
    final items = channels
        .map((ch) => {
              'id':
                  '${ch['channelKey'] ?? LivePlaylistChannelIdentity.stableKey(entry.id, ch)}',
              'channelKey':
                  '${ch['channelKey'] ?? LivePlaylistChannelIdentity.stableKey(entry.id, ch)}',
              'title': '${ch['title'] ?? ''}',
              'cover': '${ch['cover'] ?? ''}',
              'banner': '${ch['cover'] ?? ''}',
              'badge': '${ch['group'] ?? '直播'}',
              'group': '${ch['group'] ?? '全部频道'}',
              'subtitle': '${ch['url'] ?? ''}',
              'url': '${ch['url'] ?? ''}',
              if (ch['tvgId'] != null) 'tvgId': ch['tvgId'],
              if (ch['altUrls'] is List) 'urls': ch['altUrls'],
              if (ch['headers'] is Map) 'headers': ch['headers'],
              'sourceId': entry.id,
              'sourceType': entry.kind,
            })
        .toList(growable: false);
    if (stage == 'snapshot') return items;
    final filtered = items.where((ch) {
      if (stage == 'search' && keyword.isNotEmpty) {
        return '${ch['title'] ?? ''}'
            .toLowerCase()
            .contains(keyword.toLowerCase());
      }
      if (category.isNotEmpty) return '${ch['group'] ?? ''}' == category;
      return true;
    });
    return filtered.toList(growable: false);
  }

  static List<Map<String, dynamic>> identifiedChannels(
    String sourceId,
    List<Map<String, dynamic>> channels,
  ) =>
      channels
          .map((channel) => {
                ...channel,
                'channelKey':
                    LivePlaylistChannelIdentity.stableKey(sourceId, channel),
              })
          .toList(growable: false);

  static Future<void> _saveSourceLoad(
    String appId,
    String sourceId,
    int count,
    String status, {
    int atMs = 0,
  }) async {
    if (appId.trim().isEmpty || status == 'idle') return;
    await YingkeLiveStateStore.recordSourceLoad(
      appId,
      sourceId,
      count,
      status,
      atMs: atMs > 0 ? atMs : null,
    );
  }

  static Map<String, String> _headers(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final headers = decoded['headers'] ?? decoded['header'];
        if (headers is Map) return headers.map((k, v) => MapEntry('$k', '$v'));
      }
    } catch (_) {}
    return const {};
  }

  static Map<String, dynamic> _itemPlayback(
      List<Map<String, dynamic>> channels, String url) {
    for (final channel in channels) {
      if ('${channel['url'] ?? ''}' != url) continue;
      return {
        if (channel['altUrls'] is List) 'urls': channel['altUrls'],
        if (channel['headers'] is Map) 'headers': channel['headers'],
      };
    }
    return const {};
  }
}
