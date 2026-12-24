import 'dart:convert';

/// 同步抓取响应分块中转站
///
/// 背景：QuickJS 的 `sendMessage` 返回值在部分引擎/平台上存在单次字符串长度上限，
/// 超限时会**静默截断**（实测约 256 KiB），导致规则拿到的 HTML/JSON 尾部丢失。
///
/// 方案：Dart 侧不再把整段正文一次性回传，而是切成不超过 [chunkBytes] 的片段暂存，
/// JS 侧按 `token` 逐块取回后拼接，并在末尾自校验长度（`len` / `parts`），
/// 任何不一致都显式报错，绝不静默丢数据。
class SyncFetchChunkStore {
  SyncFetchChunkStore._();

  /// 单块字符数上限：远低于 256 KiB，确保任何引擎都不触发截断
  static const int chunkBytes = 64 * 1024;

  /// 超过该长度才走分块通道；短响应继续走单次返回，保持兼容与性能
  static const int inlineThreshold = 96 * 1024;

  /// 最多保留的响应数（避免大正文长期占用内存）
  static const int maxEntries = 6;

  static final Map<String, _ChunkedPayload> _entries = <String, _ChunkedPayload>{};
  static int _seq = 0;

  /// 收纳一段正文，返回分块信封（可直接作为 `sendMessage` 返回值）
  static Map<String, dynamic> enqueue(String body, {Map<String, dynamic>? meta}) {
    final token = 'syncfun_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
    final parts = <String>[];
    for (var start = 0; start < body.length; start += chunkBytes) {
      final end = (start + chunkBytes < body.length) ? start + chunkBytes : body.length;
      parts.add(body.substring(start, end));
    }
    if (parts.isEmpty) parts.add('');
    _entries[token] = _ChunkedPayload(body.length, parts);
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    return <String, dynamic>{
      '__syncChunked': true,
      'token': token,
      'len': body.length,
      'parts': parts.length,
      'chunkBytes': chunkBytes,
      if (meta != null) ...meta,
    };
  }

  /// 是否需要走分块通道
  static bool needsChunking(String body) => body.length > inlineThreshold;

  /// 取回第 [index] 块；越界或 token 失效返回 null（由 JS 侧报错）
  static String? slice(String token, int index) {
    final entry = _entries[token];
    if (entry == null) return null;
    if (index < 0 || index >= entry.parts.length) return null;
    return entry.parts[index];
  }

  /// 分块元信息（长度/块数），供诊断自证
  static Map<String, dynamic>? describe(String token) {
    final entry = _entries[token];
    if (entry == null) return null;
    return {'len': entry.totalLength, 'parts': entry.parts.length};
  }

  static void remove(String token) => _entries.remove(token);

  static void clear() => _entries.clear();

  /// 供测试/自检：把分块完整拼回
  static String? reassemble(String token) {
    final entry = _entries[token];
    if (entry == null) return null;
    final buffer = StringBuffer();
    for (final part in entry.parts) {
      buffer.write(part);
    }
    final joined = buffer.toString();
    if (joined.length != entry.totalLength) return null;
    return joined;
  }

  /// 解析 JS 侧传来的分块请求（`{"token":"..","index":0}`）
  static ({String? token, int index}) parseRequest(Object? args) {
    dynamic raw = args;
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return (token: null, index: -1);
      }
    }
    if (raw is Map) {
      final token = raw['token']?.toString();
      final index = raw['index'] is num ? (raw['index'] as num).toInt() : int.tryParse('${raw['index'] ?? ''}') ?? -1;
      return (token: token, index: index);
    }
    return (token: null, index: -1);
  }
}

class _ChunkedPayload {
  final int totalLength;
  final List<String> parts;

  const _ChunkedPayload(this.totalLength, this.parts);
}
