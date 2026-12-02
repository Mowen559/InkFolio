import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:dio/dio.dart';

/// 云空间上传阶段
enum CloudUploadStage { compressing, uploading }

/// 上传进度与速率快照
class CloudUploadProgress {
  final CloudUploadStage stage;
  final int sentBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final int minRateBytesPerSec;
  final int maxRateBytesPerSec;

  const CloudUploadProgress({
    required this.stage,
    required this.sentBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
    this.minRateBytesPerSec = CloudShareUploadStreamHelper.defaultMinBytesPerSecond,
    this.maxRateBytesPerSec = CloudShareUploadStreamHelper.defaultMaxBytesPerSecond,
  });

  double get fraction {
    if (stage == CloudUploadStage.compressing) return 0.0;
    if (totalBytes <= 0) return 0.0;
    return (sentBytes / totalBytes).clamp(0.0, 1.0);
  }

  int? get estimatedRemainingSeconds {
    if (stage != CloudUploadStage.uploading || totalBytes <= sentBytes || bytesPerSecond < 100) {
      return null;
    }
    return ((totalBytes - sentBytes) / bytesPerSecond).ceil();
  }
}

/// 分块流式上传限速与速率平滑工具（由云端管理员统一下发，默认 256~512 KB/s 动态波动）
class CloudShareUploadStreamHelper {
  CloudShareUploadStreamHelper._();

  /// 默认客户端上传波动下限：256 KB/s
  static const int defaultMinBytesPerSecond = 256 * 1024;

  /// 默认客户端上传波动上限：512 KB/s
  static const int defaultMaxBytesPerSecond = 512 * 1024;

  static const int defaultChunkSize = 32 * 1024;

  /// 将内存字节切片为在 [minBytesPerSecond, maxBytesPerSecond] 区间波动节流的异步流
  static Stream<List<int>> paceByteStream(
    Uint8List bytes, {
    int minBytesPerSecond = defaultMinBytesPerSecond,
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    int chunkSize = defaultChunkSize,
    math.Random? random,
  }) async* {
    if (bytes.isEmpty) return;
    final effectiveChunk = chunkSize > 0 ? chunkSize : defaultChunkSize;
    final rng = random ?? math.Random();
    final stopwatch = Stopwatch()..start();
    var cumulativeExpectedMicros = 0.0;

    final effectiveMax = maxBytesPerSecond;
    final effectiveMin = (minBytesPerSecond > 0 && minBytesPerSecond <= effectiveMax)
        ? minBytesPerSecond
        : effectiveMax;

    for (var offset = 0; offset < bytes.length; offset += effectiveChunk) {
      final end = (offset + effectiveChunk < bytes.length) ? offset + effectiveChunk : bytes.length;
      final chunkLen = end - offset;
      yield Uint8List.sublistView(bytes, offset, end);

      if (effectiveMax > 0) {
        final chunkRate = (effectiveMin >= effectiveMax)
            ? effectiveMax
            : effectiveMin + rng.nextInt(effectiveMax - effectiveMin + 1);
        cumulativeExpectedMicros += (chunkLen * 1000000.0) / chunkRate;
        final waitMicros = cumulativeExpectedMicros.round() - stopwatch.elapsedMicroseconds;
        if (waitMicros >= 1000) {
          await Future<void>.delayed(Duration(microseconds: waitMicros));
        }
      }
    }
  }

  /// 构造可安全重试的 MultipartFormData 构建器（401 刷新重放时可重新生成单次流）
  static FormData Function() buildMultipartDataBuilder({
    required Uint8List bytes,
    required String filename,
    required String fileType,
    int minBytesPerSecond = defaultMinBytesPerSecond,
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    String? title,
    String? summary,
    String? password,
    int? expireDays,
  }) {
    return () => FormData.fromMap({
          'file': MultipartFile.fromStream(
            () => paceByteStream(
              bytes,
              minBytesPerSecond: minBytesPerSecond,
              maxBytesPerSecond: maxBytesPerSecond,
            ),
            bytes.length,
            filename: filename,
          ),
          'fileType': fileType,
          if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
          if (summary != null && summary.trim().isNotEmpty) 'summary': summary.trim(),
          if (password != null && password.trim().isNotEmpty) 'password': password.trim(),
          if (expireDays != null && expireDays > 0) 'expireDays': expireDays,
        });
  }

  static FormData Function() buildReplaceMultipartDataBuilder({
    required Uint8List bytes,
    required String filename,
    String? fileType,
    int minBytesPerSecond = defaultMinBytesPerSecond,
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    String? title,
    String? summary,
  }) {
    return () => FormData.fromMap({
          'file': MultipartFile.fromStream(
            () => paceByteStream(
              bytes,
              minBytesPerSecond: minBytesPerSecond,
              maxBytesPerSecond: maxBytesPerSecond,
            ),
            bytes.length,
            filename: filename,
          ),
          if (fileType != null && fileType.trim().isNotEmpty) 'fileType': fileType.trim(),
          if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
          if (summary != null && summary.trim().isNotEmpty) 'summary': summary.trim(),
        });
  }

  static String formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '0 KB/s';
    if (bytesPerSec < 1024) return '${bytesPerSec.toStringAsFixed(0)} B/s';
    if (bytesPerSec < 1024 * 1024) return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

/// 滑动窗口采样计算上传即时速率（避免 UI 数字频繁抖动）
class CloudUploadSpeedTracker {
  final Stopwatch _totalWatch = Stopwatch();
  int _lastSampleMs = 0;
  int _lastSampleBytes = 0;
  double _currentBytesPerSec = 0;

  double sample(int sentBytes) {
    if (!_totalWatch.isRunning) {
      _totalWatch.start();
    }
    final nowMs = _totalWatch.elapsedMilliseconds;
    final deltaMs = nowMs - _lastSampleMs;
    if (deltaMs >= 250 && sentBytes > _lastSampleBytes) {
      _currentBytesPerSec = ((sentBytes - _lastSampleBytes) * 1000.0) / deltaMs;
      _lastSampleMs = nowMs;
      _lastSampleBytes = sentBytes;
    } else if (_currentBytesPerSec <= 0 && nowMs > 40 && sentBytes > 0) {
      _currentBytesPerSec = (sentBytes * 1000.0) / nowMs;
    }
    return _currentBytesPerSec;
  }
}
