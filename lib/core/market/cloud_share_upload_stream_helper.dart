import 'dart:async';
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
  final int rateLimitBytesPerSec;

  const CloudUploadProgress({
    required this.stage,
    required this.sentBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
    required this.rateLimitBytesPerSec,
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

/// 分块流式上传限速与速率平滑工具
class CloudShareUploadStreamHelper {
  CloudShareUploadStreamHelper._();

  /// 默认客户端上传速率上限：512 KB/s（避免占满低配云主机带宽）
  static const int defaultMaxBytesPerSecond = 512 * 1024;
  static const int defaultChunkSize = 32 * 1024;

  static const List<({int bytesPerSec, String label})> ratePresets = [
    (bytesPerSec: 256 * 1024, label: '256 KB/s (省带宽)'),
    (bytesPerSec: 512 * 1024, label: '512 KB/s (推荐)'),
    (bytesPerSec: 1024 * 1024, label: '1 MB/s (均衡)'),
    (bytesPerSec: 2 * 1024 * 1024, label: '2 MB/s (高速)'),
  ];

  /// 将内存字节切片为受速率限制的异步流；maxBytesPerSecond <= 0 表示不限速
  static Stream<List<int>> paceByteStream(
    Uint8List bytes, {
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    int chunkSize = defaultChunkSize,
  }) async* {
    if (bytes.isEmpty) return;
    final effectiveChunk = chunkSize > 0 ? chunkSize : defaultChunkSize;
    final stopwatch = Stopwatch()..start();
    var sent = 0;

    for (var offset = 0; offset < bytes.length; offset += effectiveChunk) {
      final end = (offset + effectiveChunk < bytes.length) ? offset + effectiveChunk : bytes.length;
      yield Uint8List.sublistView(bytes, offset, end);
      sent += (end - offset);

      if (maxBytesPerSecond > 0) {
        final expectedMicros = (sent * 1000000) ~/ maxBytesPerSecond;
        final waitMicros = expectedMicros - stopwatch.elapsedMicroseconds;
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
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    String? title,
    String? summary,
    String? password,
    int? expireDays,
  }) {
    return () => FormData.fromMap({
          'file': MultipartFile.fromStream(
            () => paceByteStream(bytes, maxBytesPerSecond: maxBytesPerSecond),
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
    int maxBytesPerSecond = defaultMaxBytesPerSecond,
    String? title,
    String? summary,
  }) {
    return () => FormData.fromMap({
          'file': MultipartFile.fromStream(
            () => paceByteStream(bytes, maxBytesPerSecond: maxBytesPerSecond),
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
