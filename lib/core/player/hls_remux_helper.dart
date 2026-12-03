import 'dart:async';

/// HLS 重封装与分片断流自愈辅助器
///
/// 职责：
/// 1. 为上游分片拉取提供有限次指数退避重试（覆盖网络异常及 403/408/429/5xx 瞬态错误）；
/// 2. 统一判定媒体分片是否需要执行伪装图片头剥离（png2Ts）。
class HlsRemuxHelper {
  HlsRemuxHelper._();

  static const List<Duration> defaultRetryDelays = [
    Duration(milliseconds: 150),
    Duration(milliseconds: 350),
  ];

  static bool isRetryableStatus(int status) =>
      status == 403 || status == 408 || status == 429 || (status >= 500 && status < 600);

  /// 自动判定是否应尝试剥离伪装图片头
  static bool shouldAutoStripFakeImage({
    required bool explicitPng2Ts,
    required String targetUrl,
    required String contentType,
  }) {
    if (explicitPng2Ts) return true;
    final ct = contentType.toLowerCase();
    if (ct.startsWith('image/') || ct.contains('octet-stream')) return true;
    final cleanPath = targetUrl.split('?').first.split('#').first.toLowerCase();
    return cleanPath.endsWith('.png') ||
        cleanPath.endsWith('.jpg') ||
        cleanPath.endsWith('.jpeg') ||
        cleanPath.endsWith('.gif') ||
        cleanPath.endsWith('.bmp') ||
        cleanPath.endsWith('.webp');
  }

  /// 对瞬态失败的上游响应执行受控重试
  static Future<T> openWithTransientRetry<T>({
    required Future<T> Function() open,
    required int Function(T) statusCodeOf,
    required void Function(T) discard,
    List<Duration> retryDelays = defaultRetryDelays,
  }) async {
    Object? lastError;
    T? lastResponse;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      try {
        final res = await open();
        lastResponse = res;
        if (!isRetryableStatus(statusCodeOf(res))) {
          return res;
        }
        if (attempt < retryDelays.length) {
          discard(res);
          await Future.delayed(retryDelays[attempt]);
        }
      } catch (err) {
        lastError = err;
        if (attempt < retryDelays.length) {
          await Future.delayed(retryDelays[attempt]);
        }
      }
    }
    if (lastResponse != null) return lastResponse;
    throw lastError ?? StateError('Upstream segment fetch failed');
  }
}
