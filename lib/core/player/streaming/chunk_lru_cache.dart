import 'dart:collection';
import 'dart:typed_data';

/// 有界字节块 LRU 缓存，供远程/盘片随机读取与流式解密共享复用
class ChunkLruCache {
  final int maxTotalBytes;
  final LinkedHashMap<String, Uint8List> _entries = LinkedHashMap();
  int _totalBytes = 0;

  ChunkLruCache({this.maxTotalBytes = 16 * 1024 * 1024});

  int get totalBytes => _totalBytes;
  int get entryCount => _entries.length;

  Uint8List? get(String key) {
    final hit = _entries.remove(key);
    if (hit == null) return null;
    _entries[key] = hit;
    return hit;
  }

  void put(String key, Uint8List data) {
    if (data.length > maxTotalBytes || maxTotalBytes <= 0) return;
    final old = _entries.remove(key);
    if (old != null) {
      _totalBytes -= old.length;
    }
    while (_totalBytes + data.length > maxTotalBytes && _entries.isNotEmpty) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey);
      if (removed != null) _totalBytes -= removed.length;
    }
    _entries[key] = data;
    _totalBytes += data.length;
  }

  void evictByPrefix(String prefix) {
    final keys = _entries.keys.where((k) => k.startsWith(prefix)).toList(growable: false);
    for (final k in keys) {
      final removed = _entries.remove(k);
      if (removed != null) _totalBytes -= removed.length;
    }
  }

  void clear() {
    _entries.clear();
    _totalBytes = 0;
  }
}
