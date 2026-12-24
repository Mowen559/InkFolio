import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// WebDAV V2.1 传输辅助工具：
/// - Gzip 压缩/解压（`.json.gz`），同时兼容读取旧明文 `.json`；
/// - 有界并发执行器（坚果云默认 2，其他 WebDAV 默认 4，单任务异常隔离）；
/// - 历史快照裁剪（最多保留最近 5 份 `snapshots/manifest-<ts>.json`）。
class WebDavDomainTransferHelper {
  WebDavDomainTransferHelper._();

  static const int maxSnapshots = 5;

  /// 根据 WebDAV Host 选择保守并发度（坚果云限流严，默认 2）
  static int recommendedConcurrency(String rawUrl) {
    final lower = rawUrl.toLowerCase();
    if (lower.contains('jianguoyun.com') || lower.contains('dav.jianguoyun')) {
      return 2;
    }
    return 4;
  }

  /// 将 JSON 对象编码为 Gzip 字节
  static List<int> encodeGzipJson(Object payload) {
    final raw = utf8.encode(jsonEncode(payload));
    return gzip.encode(raw);
  }

  /// 解码远端响应字节：自动识别 Gzip 魔数（0x1F 0x8B）或旧明文 UTF-8 JSON
  static Map<String, dynamic>? decodeJsonBytes(List<int> bytes) {
    if (bytes.isEmpty) return null;
    try {
      final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
      final plainBytes = isGzip ? gzip.decode(bytes) : bytes;
      final text = utf8.decode(plainBytes, allowMalformed: true).trim();
      if (text.isEmpty) return null;
      final decoded = jsonDecode(text);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  /// 有界并发运行一组异步任务（单任务失败仅记录至结果，不中断其余任务）
  static Future<({int succeeded, List<String> errors})> runBounded<T>(
    List<T> items, {
    required int concurrency,
    required Future<void> Function(T item) task,
  }) async {
    if (items.isEmpty) return (succeeded: 0, errors: const <String>[]);
    final limit = concurrency < 1 ? 1 : concurrency;
    var cursor = 0;
    var succeeded = 0;
    final errors = <String>[];

    Future<void> worker() async {
      while (true) {
        final idx = cursor++;
        if (idx >= items.length) return;
        try {
          await task(items[idx]);
          succeeded++;
        } catch (e) {
          errors.add('$e');
        }
      }
    }

    await Future.wait(
      List<Future<void>>.generate(limit < items.length ? limit : items.length, (_) => worker()),
    );
    return (succeeded: succeeded, errors: errors);
  }

  /// 计算更新后的快照历史列表（只保留最新 [maxSnapshots] 条）
  static List<String> appendSnapshotEntry(List<String> existing, String relPath) {
    final next = <String>[
      relPath,
      ...existing.where((e) => e != relPath && e.trim().isNotEmpty),
    ];
    return next.length > maxSnapshots ? next.sublist(0, maxSnapshots) : next;
  }
}
