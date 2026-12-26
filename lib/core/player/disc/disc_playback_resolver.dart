import 'dart:io';
import 'package:flutter/foundation.dart';
import '../local_media_proxy_service.dart';
import 'disc_proxy_handler.dart';

/// 盘片（ISO / BDMV / VIDEO_TS）目标识别与选片播放清单构建助手
class DiscPlaybackResolver {
  DiscPlaybackResolver._();

  static bool isDiscTarget(String rawUrl, {String? fileNameHint}) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final hint = (fileNameHint ?? '').trim().split('#').first.split('?').first.toLowerCase();
    if (hint.endsWith('.iso')) return true;
    final cleanPath = trimmed.split('#').first.split('?').first.toLowerCase();
    if (cleanPath.endsWith('.iso')) return true;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) return false;
    try {
      final dir = Directory(trimmed);
      if (!dir.existsSync()) return false;
      return Directory('${dir.path}/BDMV/PLAYLIST').existsSync() ||
          Directory('${dir.path}/VIDEO_TS').existsSync();
    } catch (_) {
      return false;
    }
  }

  static Future<({String primaryUrl, List<Map<String, String>> episodes})?> openAsPlaylist(
    String target, {
    Map<String, String> headers = const {},
  }) async {
    try {
      if (!LocalMediaProxyService.instance.isRunning) {
        await LocalMediaProxyService.instance.start();
      }
      final port = LocalMediaProxyService.instance.port;
      final session = await DiscProxyHandler.openTarget(target, headers: headers);
      if (session.titles.isEmpty) return null;

      final episodes = <Map<String, String>>[
        for (var i = 0; i < session.titles.length; i++)
          {
            'title': '${session.titles[i].name} (${_formatSec(session.titles[i].durationSeconds)})',
            'url': 'http://127.0.0.1:$port/disc/${session.sessionId}/title/$i.ts',
            if (session.titles[i].audioLanguages.isNotEmpty)
              'audioLanguages': session.titles[i].audioLanguages.join(','),
            if (session.titles[i].subtitleLanguages.isNotEmpty)
              'subtitleLanguages': session.titles[i].subtitleLanguages.join(','),
          },
      ];
      return (primaryUrl: episodes.first['url']!, episodes: episodes);
    } catch (e) {
      debugPrint('[DiscPlaybackResolver] 打开盘片失败: $e');
      return null;
    }
  }

  static String _formatSec(double sec) {
    final total = sec.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) return '${h}h${m.toString().padLeft(2, '0')}m';
    return '${m}m${s.toString().padLeft(2, '0')}s';
  }
}
