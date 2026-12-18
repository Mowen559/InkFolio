import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'models/music_track.dart';
import 'player_recovery_coordinator.dart';

/// 音频流媒体代理适配、Live 电台指数退避重连、ICY 节目单解析与视频纯听抽音助手
class AudioStreamResilienceHelper {
  AudioStreamResilienceHelper._();

  static const int maxLiveReconnectAttempts = 3;

  /// 按需通过统一 [LocalMediaProxyService] 包装音频直链（复用 Range CENC / HLS 去广告 / 防盗链头）
  static Future<({String url, Map<String, String> headers, bool proxied})> prepareAudioTarget(
    String rawUrl, {
    required AudioTrack track,
    Map<String, String> headers = const {},
    bool forceProxy = false,
  }) async {
    return PlayerRecoveryCoordinator.prepareMediaTarget(
      rawUrl,
      headers: headers,
      ruleTitle: track.ruleTitle,
      forceProxy: forceProxy,
      autoCleanM3u8: !track.isLive,
    );
  }

  /// 为被误杀的本地 M3U8 代理地址生成 `no_clean=1` 直通回退链接
  static String? buildNoCleanFallbackUrl(String activeUrl) {
    if (!PlayerRecoveryCoordinator.isLoopbackProxyUrl(activeUrl)) return null;
    final uri = Uri.tryParse(activeUrl);
    if (uri == null || uri.queryParameters['no_clean'] == '1') return null;
    final qp = Map<String, String>.from(uri.queryParameters)..['no_clean'] = '1';
    return uri.replace(queryParameters: qp).toString();
  }

  /// 计算 Live 电台断流退避重连延时（1s -> 2s -> 4s），超限返回 `null`
  static Duration? computeLiveReconnectDelay(int attemptZeroBased) {
    if (attemptZeroBased < 0 || attemptZeroBased >= maxLiveReconnectAttempts) return null;
    final sec = 1 << attemptZeroBased;
    return Duration(seconds: sec);
  }

  /// 提取 ICY `StreamTitle='...'` 或原样清洗直播实时节目名称
  static String parseLiveProgramTitle(String rawMeta) {
    final trimmed = rawMeta.trim();
    if (trimmed.isEmpty) return '';
    final icyMatch = RegExp(r"StreamTitle='([^']*)'", caseSensitive: false).firstMatch(trimmed);
    if (icyMatch != null) return icyMatch.group(1)?.trim() ?? '';
    return trimmed;
  }

  /// 为纯听抽取或直播音频流启用 `vid=no`，免除视频解码/窗口创建开销实现后台连播
  static Future<void> applyAudioOnlyDriverProperties(
    Player? player, {
    required bool extractAudioOnly,
    required bool isLive,
  }) async {
    if (player == null || (!extractAudioOnly && !isLive)) return;
    try {
      final dynamic platform = player.platform;
      if (extractAudioOnly) {
        await platform.setProperty('vid', 'no');
      }
    } catch (e) {
      debugPrint('[AudioStreamResilience] 设置纯音抽音属性跳过: $e');
    }
  }
}
