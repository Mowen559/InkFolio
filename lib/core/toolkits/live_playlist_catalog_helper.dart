import 'dart:convert';
import 'package:dio/dio.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

/// 本地/在线 M3U/TXT 直播列表四段式目录辅助器
class LivePlaylistCatalogHelper {
  LivePlaylistCatalogHelper._();

  static Future<dynamic> handleStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required String itemId,
    required String title,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    var channels = entry.cachedChannels;
    if (channels.isEmpty && (entry.baseUrl.startsWith('http://') || entry.baseUrl.startsWith('https://'))) {
      final resp = await dio.get<String>(entry.baseUrl, cancelToken: cancelToken, options: Options(headers: _headers(entry.ext), validateStatus: (_) => true));
      if ((resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300 && resp.data != null) {
        channels = TvBoxLiveParser.parseLivePlaylistText(resp.data!);
      }
    }
    if (stage == 'categories') {
      final groups = <String>{for (final ch in channels) '${ch['group'] ?? '全部频道'}'};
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
              {'name': '立即播放', 'url': itemId, ..._itemPlayback(channels, itemId)}
            ],
          }
        ],
      };
    }
    final filtered = channels.where((ch) {
      if (stage == 'search' && keyword.isNotEmpty) {
        return '${ch['title'] ?? ''}'.toLowerCase().contains(keyword.toLowerCase());
      }
      if (category.isNotEmpty) return '${ch['group'] ?? ''}' == category;
      return true;
    });
    return filtered.map((ch) => {
      'id': '${ch['url'] ?? ''}',
      'title': '${ch['title'] ?? ''}',
      'cover': '${ch['cover'] ?? ''}',
      'banner': '${ch['cover'] ?? ''}',
      'badge': '${ch['group'] ?? '直播'}',
      'subtitle': '${ch['url'] ?? ''}',
      'url': '${ch['url'] ?? ''}',
      if (ch['altUrls'] is List) 'urls': ch['altUrls'],
      if (ch['headers'] is Map) 'headers': ch['headers'],
      'sourceId': entry.id,
      'sourceType': entry.kind,
    }).toList();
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

  static Map<String, dynamic> _itemPlayback(List<Map<String, dynamic>> channels, String url) {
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
