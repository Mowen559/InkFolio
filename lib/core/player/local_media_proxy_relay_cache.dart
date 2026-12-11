import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'local_media_proxy_fast_range_helper.dart';
import 'multi_line_racing_engine.dart';
import 'player_stall_watchdog.dart';

class _RelayEntry {
  final Uint8List bytes;
  final String contentType;
  final bool consumeOnce;
  final DateTime expiresAt;
  const _RelayEntry({
    required this.bytes,
    required this.contentType,
    required this.consumeOnce,
    required this.expiresAt,
  });
}

/// 预热/探测与本地媒体代理之间的有界单次消费内存接力池
///
/// 仅在严格容量与 TTL 约束下缓存非直播、非一次性高敏 Token 的 M3U8 清单及完整小分片，
/// 供紧随其后的 `libmpv -> 127.0.0.1/proxy` 零等待秒吐并即刻释放内存。
class LocalMediaProxyRelayCache {
  LocalMediaProxyRelayCache._();

  static const int maxTotalBytes = 6 * 1024 * 1024;
  static const int maxEntryBytes = 2 * 1024 * 1024;
  static const Duration defaultTtl = Duration(seconds: 30);

  static final LinkedHashMap<String, _RelayEntry> _entries = LinkedHashMap();
  static int _totalBytes = 0;

  @visibleForTesting
  static int get totalBytes => _totalBytes;

  @visibleForTesting
  static int get entryCount => _entries.length;

  static String normalizeKey(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.path == '/proxy') {
      final inner = uri.queryParameters['url']?.trim();
      if (inner != null && inner.isNotEmpty) return inner;
    }
    return trimmed;
  }

  static void put({
    required String url,
    required Uint8List bytes,
    required String contentType,
    bool consumeOnce = true,
    Duration ttl = defaultTtl,
    DateTime? now,
  }) {
    final key = normalizeKey(url);
    if (key.isEmpty || bytes.isEmpty || bytes.length > maxEntryBytes) return;
    if (MultiLineRacingEngine.hasSensitiveAuthToken(key) ||
        PlayerStallWatchdog.isLikelyLiveUrl(key)) {
      return;
    }
    final ts = now ?? DateTime.now();
    _purgeExpired(ts);
    final old = _entries.remove(key);
    if (old != null) _totalBytes -= old.bytes.length;

    while (_totalBytes + bytes.length > maxTotalBytes && _entries.isNotEmpty) {
      final evictedKey = _entries.keys.first;
      final evicted = _entries.remove(evictedKey);
      if (evicted != null) _totalBytes -= evicted.bytes.length;
    }
    if (_totalBytes + bytes.length > maxTotalBytes) return;

    _entries[key] = _RelayEntry(
      bytes: bytes,
      contentType: contentType,
      consumeOnce: consumeOnce,
      expiresAt: ts.add(ttl),
    );
    _totalBytes += bytes.length;
  }

  static ({Uint8List bytes, String contentType})? take(String url, {DateTime? now}) {
    final key = normalizeKey(url);
    if (key.isEmpty) return null;
    final entry = _entries[key];
    if (entry == null) return null;
    final ts = now ?? DateTime.now();
    if (ts.isAfter(entry.expiresAt)) {
      _entries.remove(key);
      _totalBytes -= entry.bytes.length;
      return null;
    }
    if (entry.consumeOnce) {
      _entries.remove(key);
      _totalBytes -= entry.bytes.length;
    } else {
      _entries.remove(key);
      _entries[key] = entry;
    }
    return (bytes: entry.bytes, contentType: entry.contentType);
  }

  static void clear() {
    _entries.clear();
    _totalBytes = 0;
  }

  /// 直接从内存接力命中向本地播放器响应完整 200 或对齐 Range 206 切片
  static Future<void> serveHttpHit(
    HttpRequest request,
    ({Uint8List bytes, String contentType}) hit,
  ) async {
    final res = request.response;
    final total = hit.bytes.length;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', '*');
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (hit.contentType.isNotEmpty) {
      res.headers.set(HttpHeaders.contentTypeHeader, hit.contentType);
    }
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final parsed = LocalMediaProxyFastRangeHelper.parseRangeRequestHeader(rangeHeader);
      final start = parsed.start;
      final end = (parsed.end ?? (total - 1)).clamp(start, total - 1);
      if (start < total && start <= end) {
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
        res.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
        res.add(Uint8List.sublistView(hit.bytes, start, end + 1));
        await res.close();
        return;
      }
    }
    res.statusCode = HttpStatus.ok;
    res.headers.set(HttpHeaders.contentLengthHeader, '$total');
    res.add(hit.bytes);
    await res.close();
  }

  static void _purgeExpired(DateTime now) {
    final expiredKeys = <String>[];
    for (final e in _entries.entries) {
      if (now.isAfter(e.value.expiresAt)) expiredKeys.add(e.key);
    }
    for (final k in expiredKeys) {
      final removed = _entries.remove(k);
      if (removed != null) _totalBytes -= removed.bytes.length;
    }
  }
}
