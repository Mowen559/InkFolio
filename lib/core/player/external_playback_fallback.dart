import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// 内置播放器无法解码时的外部播放器兜底
///
/// 覆盖两类实测高频失败：
/// 1. PNG 伪装的 m3u8 / TS 分片（`.png` 结尾、`index.png` 清单、`C-000.png` 分片）：
///    libmpv 会把分片当图片解，表现为「只播开头几秒」或直接黑屏；
/// 2. libmpv 不支持或解不动的容器/编码（RMVB、某些 HEVC 变种、加密 CENC 等）。
///
/// 兜底策略：把原始（或已解析的）直链交给系统外部播放器，由用户设备上的播放器接管。
class ExternalPlaybackFallback {
  ExternalPlaybackFallback._();

  /// PNG 伪装流判定
  static bool isPngDisguisedStream(String? url) {
    final lower = (url ?? '').trim().toLowerCase();
    if (lower.isEmpty) return false;
    final path = lower.split(RegExp(r'[?#;]')).first;
    if (path.endsWith('.png')) return true;
    return path.contains('index.png') || path.contains('/hls/') && path.contains('.png');
  }

  /// 扩展名判定：内置 libmpv 内核吃不下的容器
  static bool isLikelyUnsupportedContainer(String? url) {
    final lower = (url ?? '').trim().toLowerCase();
    if (lower.isEmpty) return false;
    final path = lower.split(RegExp(r'[?#;]')).first;
    const unsupported = ['.rmvb', '.rm', '.wmv', '.asf', '.vob', '.m2ts', '.iso', '.bdmv'];
    for (final ext in unsupported) {
      if (path.endsWith(ext)) return true;
    }
    return false;
  }

  /// 需要外部播放器接管的信号
  static bool shouldHandOff({String? url, bool playbackFailed = false}) {
    if (playbackFailed) return true;
    return isPngDisguisedStream(url) || isLikelyUnsupportedContainer(url);
  }

  /// 交给系统外部播放器打开
  ///
  /// [headers] 仅在桌面端以 `mpv --http-header-fields` 之外的形态无法传递，
  /// 因此这里优先保证「能播」，需要鉴权的流由调用方传入已带签名/参数的直链。
  static Future<bool> open({
    required String url,
    Map<String, String>? headers,
    String? title,
  }) async {
    final target = url.trim();
    if (target.isEmpty) return false;
    final uri = Uri.tryParse(target);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'javascript' || scheme == 'data' || scheme == 'vbscript') {
      return false;
    }

    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        debugPrint('[ExternalPlaybackFallback] 已交给外部播放器: $target');
        return true;
      }
    } catch (e) {
      debugPrint('[ExternalPlaybackFallback] externalApplication 打开失败: $e');
    }

    // 桌面端兜底：通过系统 shell 调用默认关联播放器
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', target], runInShell: true);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [target]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [target]);
        return true;
      }
    } catch (e) {
      debugPrint('[ExternalPlaybackFallback] 系统打开失败: $e');
    }
    return false;
  }

  /// 播放彻底失败后的最终兜底：能开就开，开不了返回 false 让上层提示错误
  static Future<bool> handOffOnExhausted({
    required String? url,
    Map<String, String>? headers,
    String? title,
  }) async {
    if (!shouldHandOff(url: url, playbackFailed: true)) return false;
    return open(url: url ?? '', headers: headers, title: title);
  }
}
