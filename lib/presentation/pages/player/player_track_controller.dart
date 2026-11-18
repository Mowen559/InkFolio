import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/hiker_media_action.dart';
import '../../../core/router/hiker_action_parser.dart';

/// 播放器多轨道切换与异常自愈中枢
///
/// 专职负责 M3U8 清晰度切轨、主备线路平滑故障切换 (Failover) 与短效凭据自动重新求值自愈。
class PlayerTrackController {
  PlayerTrackController._();

  /// 格式化原生底层播放报错为人类友好提示语
  static String formatPlaybackError(String rawErr, String? playUrl) {
    final trimmed = rawErr.trim();
    final lower = trimmed.toLowerCase();
    final urlLower = (playUrl ?? '').toLowerCase();
    if (lower.contains('.html') ||
        lower.contains('.htm') ||
        lower.contains('qkwplay') ||
        urlLower.contains('.html') ||
        urlLower.contains('.htm') ||
        urlLower.contains('qkwplay')) {
      return '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。';
    }
    if (lower.contains('source ip is forbidden') || lower.contains('ip is forbidden')) {
      return '播放源拒绝访问：当前网络出口 IP 受限或受节点风控，请尝试关闭代理/梯子后重试。';
    }
    if (lower.contains('403') || lower.contains('forbidden')) {
      return '播放源拒绝访问 (403)：鉴权已过期或受防盗链限制，请返回刷新详情页或切换其他片源。';
    }
    if (lower.contains('404') || lower.contains('not found')) {
      return '视频资源不存在 (404)，请尝试切换其他线路或片源。';
    }
    if (lower.startsWith('failed to open')) {
      return '源站视频文件不存在或临时直链已失效（加载受阻），建议重试加载或切换其他线路。';
    }
    if (lower.contains('timed out') || lower.contains('timeout') || lower.contains('connection')) {
      return '网络连接超时或被重置，请检查网络或切换其他片源。';
    }
    return trimmed.isNotEmpty ? trimmed : '媒体流加载失败';
  }

  /// 遭遇播放流受阻时自动重新求值 lazyRule 刷新凭据
  static Future<bool> trySelfHealWithFreshLazyUrl({
    required bool hasRetriedLazyResolve,
    required String? ruleTitle,
    required String? detailUrl,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required String defaultVideoUrl,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Completer<void>? episodeRequest,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool isMounted,
    required Future<void> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(String text, IconData? icon) showOsd,
    required bool Function(Completer<void> req) isCurrentEpisode,
  }) async {
    if (hasRetriedLazyResolve || ruleTitle == null) return false;

    String? originalTarget;
    if (episodes != null && currentEpIndex >= 0 && currentEpIndex < episodes.length) {
      originalTarget = episodes[currentEpIndex]['url'];
    } else {
      originalTarget = defaultVideoUrl;
    }

    if (originalTarget == null || originalTarget.isEmpty) return false;

    String evalTarget = originalTarget;
    final entries = HikerActionParser.parsePlaybackPayload(originalTarget);
    if (entries.isNotEmpty) {
      final trackIndex = (currentTrack != null) ? m3u8Tracks.indexOf(currentTrack) : 0;
      final safeIdx = (trackIndex >= 0 && trackIndex < entries.length) ? trackIndex : 0;
      evalTarget = entries[safeIdx].rawUrl ?? entries[safeIdx].url;
    }

    final scriptAction = HikerActionParser.parseScriptAction(evalTarget);
    if (scriptAction == null) return false;

    debugPrint('[PlayerTrackController] 触发短效凭据自动自愈刷新: $ruleTitle');
    if (isMounted) {
      showOsd('⚡ 检测到播放受阻，正在自动刷新凭证...', Icons.refresh_rounded);
    }

    try {
      final request = episodeRequest;
      if (request == null) return false;
      final resolved = await resolveHikerMediaAction(
        evalTarget,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        position: currentEpIndex,
        cancelled: request.future,
      );
      if (resolved != null && isCurrentEpisode(request)) {
        showOsd('⚡ 凭据刷新就绪，正在恢复播放', Icons.flash_on);
        final currentPos = position > Duration.zero ? position : pendingResumePosition;
        await initPlayer(resolved, inheritPosition: currentPos);
        return true;
      }
    } catch (e) {
      debugPrint('[PlayerTrackController] 凭据自动自愈异常: $e');
    }
    return false;
  }

  /// 尝试故障平滑切轨或切换至备用数据源
  static Future<bool> tryFailoverToBackup({
    required Completer<void>? episodeRequest,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<bool> Function(M3u8Track track, Completer<void> request) openAlternateTrack,
    required Future<void> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
  }) async {
    final request = episodeRequest;
    if (request == null || !isCurrentEpisode(request)) return false;
    if (currentTrack != null) failedTrackUrls.add(currentTrack.url);

    for (final track in List<M3u8Track>.of(m3u8Tracks)) {
      if (!failedTrackUrls.add(track.url)) continue;
      showOsd('⚡ 当前画质受阻，已切换至 ${track.label}', Icons.shuffle);
      if (await openAlternateTrack(track, request)) return true;
      if (!isCurrentEpisode(request)) return false;
    }

    if (episodes == null || currentEpIndex < 0 || currentEpIndex >= episodes.length) {
      return false;
    }

    final ep = episodes[currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final rawBackups = jsonDecode(ep['backupSources']!) as List;
        final backups = rawBackups.where((b) {
          final u = b['url']?.toString().trim() ?? '';
          return u.isNotEmpty && !failedTrackUrls.contains(u) && u != resolvedPlayUrl;
        }).toList();

        if (currentBackupIndex < backups.length) {
          final nextSource = backups[currentBackupIndex];
          final nextUrl = nextSource['url']?.toString() ?? '';
          if (nextUrl.isNotEmpty) {
            onBackupIndexChanged(currentBackupIndex + 1);
            final sourceName = nextSource['name'] ?? nextSource['title'] ?? '备用线路';
            showOsd('⚡ 主源受阻，已自动平滑切换至 $sourceName', Icons.shuffle);
            await Future.delayed(const Duration(milliseconds: 350));
            if (!isCurrentEpisode(request)) return false;
            final currentPos = position > Duration.zero ? position : pendingResumePosition;
            initPlayer(nextUrl, inheritPosition: currentPos);
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }
}
