/// `drpy2` / FongMi JS 源按 `sourceId` 严格隔离的本地键值存储助手
///
/// 使用 `<sourceId>::<rule>::<key>` 命名空间隔离，防止多源之间相互读写或污染全局状态；
/// 支持可选异步持久化回调与预热加载（不阻塞 JS 同步 `local.get`/`set` 调用）。
class DrpyStorageHelper {
  DrpyStorageHelper._();

  static final Map<String, String> _store = <String, String>{};
  static const int maxValueChars = 512 * 1024;
  static void Function(String scopedKey, String? value)? onPersist;

  static String _scopedKey(String sourceId, String rule, String key) =>
      '${sourceId.trim()}::${rule.trim()}::${key.trim()}';

  static String get(String sourceId, String rule, String key) =>
      _store[_scopedKey(sourceId, rule, key)] ?? '';

  static String set(String sourceId, String rule, String key, String value) {
    if (value.length > maxValueChars) return 'err:payload_too_large';
    final k = _scopedKey(sourceId, rule, key);
    _store[k] = value;
    onPersist?.call(k, value);
    return 'ok';
  }

  static String delete(String sourceId, String rule, String key) {
    final k = _scopedKey(sourceId, rule, key);
    _store.remove(k);
    onPersist?.call(k, null);
    return 'ok';
  }

  static void hydrate(Map<String, String> snapshot) => _store.addAll(snapshot);

  static Map<String, String> exportSource(String sourceId) {
    final prefix = '${sourceId.trim()}::';
    final out = <String, String>{};
    _store.forEach((k, v) {
      if (k.startsWith(prefix)) out[k] = v;
    });
    return out;
  }

  static void clearSource(String sourceId) {
    final prefix = '${sourceId.trim()}::';
    final keys = _store.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      _store.remove(k);
      onPersist?.call(k, null);
    }
  }

  static void clearAll() => _store.clear();
}
