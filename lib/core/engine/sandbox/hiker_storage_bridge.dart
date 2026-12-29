import 'dart:async';
import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import '../../database/app_database.dart';

/// 海阔视界变量与状态存储桥接中枢 (HikerStorageBridge)
///
/// 专职负责：
/// 1. 全局常驻变量内存缓存 (对齐 PC 端 HostAdapter 内存单例，消除 SQLite 异步写竞态，实现 0ms 跨沙箱即时继承)；
/// 2. 分段大变量分块传输 (Chunked Transfer) 与还原；
/// 3. 本地 SQLite 双写异步持久化通道；
/// 4. 变量变更监听与 UI 回调触发。
class HikerStorageBridge {
  /// 全局常驻内存变量缓存
  static final Map<String, String> _globalVarCache = {};

  /// 合集规则与其动态子站点前缀映射（用于跨引擎加载如 `稀饭动漫NextAPP@sessiontoken`）
  static final Map<String, Set<String>> _collectionSubRules = {};

  static bool _recordSubRulePrefix(String key, String? ruleTitle) {
    final cleanHost = ruleTitle?.trim() ?? '';
    if (cleanHost.isEmpty) return false;
    if (key == '__subrules__:$cleanHost') {
      try {
        final decoded = jsonDecode(_globalVarCache[key] ?? '[]');
        if (decoded is List) {
          final set = _collectionSubRules.putIfAbsent(cleanHost, () => <String>{});
          for (final e in decoded) {
            final s = e.toString().trim();
            if (s.isNotEmpty) set.add(s);
          }
        }
      } catch (_) {}
      return false;
    }
    final atIdx = key.indexOf('@');
    if (atIdx <= 0) return false;
    final subTitle = key.substring(0, atIdx).trim();
    if (subTitle.isEmpty ||
        subTitle == cleanHost ||
        subTitle.startsWith('__public__') ||
        key.startsWith('hiker://') ||
        key.startsWith('file://')) {
      return false;
    }
    return _collectionSubRules.putIfAbsent(cleanHost, () => <String>{}).add(subTitle);
  }

  /// 实时更新常驻内存变量缓存 (用于 UI 输入框、WebView 回传等即时同步，消除写库延迟)
  static void updateVarMemoryCache(String key, String value, [String? ruleTitle]) {
    _recordSubRulePrefix(key, ruleTitle);
    if (ruleTitle != null &&
        ruleTitle.isNotEmpty &&
        !key.contains('@') &&
        !key.startsWith('__') &&
        !key.startsWith('hiker://') &&
        !key.startsWith('file://')) {
      _globalVarCache['$ruleTitle@$key'] = value;
      return;
    }
    _globalVarCache[key] = value;
  }

  static bool _hasScopedOwner(String bareKey) {
    final suffix = '@$bareKey';
    return _globalVarCache.keys.any(
      (k) => k.endsWith(suffix) && !k.startsWith('__public__@') && !k.startsWith('hiker://') && !k.startsWith('file://'),
    );
  }

  /// 获取指定键的变量值
  static String getMyVar(String key, [String defaultVal = '', String? ruleTitle]) {
    if (ruleTitle != null && ruleTitle.isNotEmpty && !key.contains('@') && !key.startsWith('__')) {
      final prefixed = '$ruleTitle@$key';
      if (_globalVarCache.containsKey(prefixed)) {
        return _globalVarCache[prefixed]!;
      }
      if (_hasScopedOwner(key)) {
        return defaultVal;
      }
    }
    if (_globalVarCache.containsKey(key)) {
      return _globalVarCache[key]!;
    }
    return defaultVal;
  }

  /// 写入变量（`persist == false` 时仅写入会话内存缓存，对齐海阔 `putMyVar` 语义）
  static void putMyVar({
    required String key,
    required String value,
    String? ruleTitle,
    bool persist = true,
    Future<void> Function(String, String?)? persistVariable,
    void Function(String, String?)? memoryVariableHandler,
    void Function(String, String)? onVarChanged,
  }) {
    updateVarMemoryCache(key, value, ruleTitle);
    onVarChanged?.call(key, value);
    final addedSub = _recordSubRulePrefix(key, ruleTitle);
    if (!persist) {
      memoryVariableHandler?.call(key, value);
      return;
    }
    if (persistVariable != null) {
      unawaited(persistVariable(key, value));
      if (addedSub && ruleTitle != null && ruleTitle.trim().isNotEmpty) {
        final subKey = '__subrules__:${ruleTitle.trim()}';
        final subJson = jsonEncode(_collectionSubRules[ruleTitle.trim()]!.toList());
        _globalVarCache[subKey] = subJson;
        unawaited(persistVariable(subKey, subJson));
      }
    } else {
      try {
        unawaited(AppDatabase.instance.putVar(key, value));
        if (addedSub && ruleTitle != null && ruleTitle.trim().isNotEmpty) {
          final subKey = '__subrules__:${ruleTitle.trim()}';
          final subJson = jsonEncode(_collectionSubRules[ruleTitle.trim()]!.toList());
          _globalVarCache[subKey] = subJson;
          unawaited(AppDatabase.instance.putVar(subKey, subJson));
        }
      } catch (_) {}
    }
  }

  /// 仅清理常驻内存变量缓存（不触发 DB 写入，避免与 enqueueVarWrite 重复）
  static void clearVarMemoryCache(String key, [String? ruleTitle]) {
    _globalVarCache.remove(key);
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final prefix = '$ruleTitle@';
      if (key.startsWith(prefix)) {
        _globalVarCache.remove(key.substring(prefix.length));
      } else if (!key.contains('@')) {
        _globalVarCache.remove('$prefix$key');
      }
    }
  }

  /// 清除变量（`persist == false` 时仅清理会话内存缓存）
  static void clearMyVar({
    required String key,
    String? ruleTitle,
    bool persist = true,
    Future<void> Function(String, String?)? persistVariable,
    void Function(String, String?)? memoryVariableHandler,
  }) {
    clearVarMemoryCache(key, ruleTitle);
    if (!persist) {
      memoryVariableHandler?.call(key, null);
      return;
    }
    if (persistVariable != null) {
      unawaited(persistVariable(key, null));
    } else {
      try {
        unawaited(AppDatabase.instance.clearVar(key));
      } catch (_) {}
    }
  }

  /// 获取当前缓存快照
  static Map<String, String> get snapshot => Map.unmodifiable(_globalVarCache);

  /// 按当前规则作用域过滤内存缓存快照，避免跨规则泄漏大变量
  static Map<String, String> scopedSnapshot(
    String ruleTitle, {
    int maxUnscopedBytes = 65536,
  }) {
    final cleanTitle = ruleTitle.trim();
    final prefix = cleanTitle.isNotEmpty ? '$cleanTitle@' : '';
    final cfgKey = cleanTitle.isNotEmpty ? '__rule_config__:$cleanTitle' : '';
    final subKey = cleanTitle.isNotEmpty ? '__subrules__:$cleanTitle' : '';
    final subRules = cleanTitle.isNotEmpty ? (_collectionSubRules[cleanTitle] ?? const <String>{}) : const <String>{};
    final scopedOwnedBareKeys = <String>{};
    for (final k in _globalVarCache.keys) {
      final atIdx = k.indexOf('@');
      if (atIdx > 0 && !k.startsWith('__public__@') && !k.startsWith('hiker://') && !k.startsWith('file://')) {
        scopedOwnedBareKeys.add(k.substring(atIdx + 1));
      }
    }
    final filtered = <String, String>{};
    for (final e in _globalVarCache.entries) {
      final k = e.key;
      if (k.contains('hiker://') || k.contains('file://')) continue;
      if (k.startsWith('__public__@') || k.startsWith('__public__:')) {
        filtered[k] = e.value;
      } else if (prefix.isNotEmpty && (k.startsWith(prefix) || k == cfgKey || k == subKey)) {
        filtered[k] = e.value;
      } else if (subRules.isNotEmpty &&
          e.value.length <= maxUnscopedBytes &&
          subRules.any((s) => k.startsWith('$s@'))) {
        filtered[k] = e.value;
      } else if (!k.contains('@') &&
          !k.startsWith('__rule_config__:') &&
          !k.startsWith('__subrules__:') &&
          !scopedOwnedBareKeys.contains(k) &&
          e.value.length <= maxUnscopedBytes) {
        filtered[k] = e.value;
      }
    }
    return filtered;
  }

  /// 清空内存缓存 (通常用于单测或特定隔离沙箱)
  static void clearMemoryCache() {
    _globalVarCache.clear();
    _collectionSubRules.clear();
  }

  /// 从内存缓存中批量移除指定键（用于温热 Isolate 差量同步）
  static void removeMemoryKeys(Iterable<String> keys) {
    for (final k in keys) {
      _globalVarCache.remove(k);
    }
  }

  /// 按前缀批量移除内存变量（确保 clearVarsByPrefix 后 Isolate 不再命中残留缓存）
  static void clearVarsByPrefix(String prefix) {
    if (prefix.isEmpty) return;
    _globalVarCache.removeWhere((k, _) => k.startsWith(prefix));
  }

  /// 删除规则时清理该规则作用域的全部常驻内存状态（title@*、my:title:*、storage0:my:title:*、config、子规则集合）
  static void clearRuleScopedMemory(String ruleTitle) {
    final cleanTitle = ruleTitle.trim();
    if (cleanTitle.isEmpty) return;
    _globalVarCache.removeWhere((k, _) =>
        k.startsWith('$cleanTitle@') ||
        k.startsWith('my:$cleanTitle:') ||
        k.startsWith('storage0:my:$cleanTitle:') ||
        k == '__rule_config__:$cleanTitle' ||
        k == '__subrules__:$cleanTitle');
    _collectionSubRules.remove(cleanTitle);
  }

  /// 按规则作用域与值关键字移除内存变量（清理失效果断的短效播放链接缓存）
  static List<String> clearRuleVarsMatching(String ruleTitle, Iterable<String> needles) {
    final cleanTitle = ruleTitle.trim();
    final validNeedles = needles.where((n) => n.length >= 12).toList();
    if (cleanTitle.isEmpty || validNeedles.isEmpty) return const [];
    final atPrefix = '$cleanTitle@';
    final myPrefix = 'my:$cleanTitle:';
    final storagePrefix = 'storage0:my:$cleanTitle:';
    final removed = <String>[];
    _globalVarCache.removeWhere((k, v) {
      final inScope = k.startsWith(atPrefix) || k.startsWith(myPrefix) || k.startsWith(storagePrefix);
      if (!inScope) return false;
      final hit = validNeedles.any((n) => v.contains(n));
      if (hit) removed.add(k);
      return hit;
    });
    return removed;
  }

  /// 全局公共变量 (getPublicItem / setPublicItem) 默认单例处理器 (双向兼容 __public__: 与 __public__@)
  static String defaultPublicItemHandler(String op, String key, String? val) {
    final cleanKey = key.trim();
    if (cleanKey.isEmpty) return '';
    final storageKeyColon = '__public__:$cleanKey';
    final storageKeyAt = '__public__@$cleanKey';
    if (op == 'get') {
      final v1 = getMyVar(storageKeyColon, '');
      if (v1.isNotEmpty) return v1;
      final v2 = getMyVar(storageKeyAt, '');
      if (v2.isNotEmpty) return v2;
      final v3 = getMyVar(cleanKey, '');
      if (v3.isNotEmpty) return v3;
      return val ?? '';
    } else if (op == 'set') {
      final valueToSet = val ?? '';
      putMyVar(key: storageKeyColon, value: valueToSet);
      putMyVar(key: storageKeyAt, value: valueToSet);
      return valueToSet;
    } else if (op == 'clear') {
      clearMyVar(key: storageKeyColon);
      clearMyVar(key: storageKeyAt);
      return '';
    }
    return '';
  }

  /// 注册原生存储通道到 QuickJS 运行时
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required String ruleTitle,
    bool Function()? isDisposed,
    Future<void> Function(String, String?)? persistVariable,
    void Function(String, String?)? memoryVariableHandler,
    void Function(String, String)? onVarChanged,
  }) {
    final Map<String, List<String?>> chunkBuffers = {};

    jsRuntime.onMessage('__native_putMyVar', (dynamic args) {
      if (isDisposed?.call() == true) return null;
      final map = _safeMap(args);
      if (map != null) {
        final k = map['key']?.toString();
        final v = map['value']?.toString();
        if (k != null && v != null) {
          putMyVar(
            key: k,
            value: v,
            ruleTitle: ruleTitle,
            persist: map['persist'] != false,
            persistVariable: persistVariable,
            memoryVariableHandler: memoryVariableHandler,
            onVarChanged: onVarChanged,
          );
        }
      }
      return null;
    });

    jsRuntime.onMessage('__native_putMyVar_chunk', (dynamic args) {
      if (isDisposed?.call() == true) return null;
      final map = _safeMap(args);
      if (map == null) return null;

      final k = map['key']?.toString();
      final idx = map['index'] as int?;
      final total = map['total'] as int?;
      final data = map['data']?.toString();

      if (k != null && idx != null && total != null && data != null) {
        chunkBuffers.putIfAbsent(k, () => List<String?>.filled(total, null));
        final buf = chunkBuffers[k]!;
        if (idx >= 0 && idx < total) {
          buf[idx] = data;
          if (buf.every((c) => c != null)) {
            final fullVal = buf.cast<String>().join('');
            chunkBuffers.remove(k);
            putMyVar(
              key: k,
              value: fullVal,
              ruleTitle: ruleTitle,
              persist: map['persist'] != false,
              persistVariable: persistVariable,
              memoryVariableHandler: memoryVariableHandler,
              onVarChanged: onVarChanged,
            );
          }
        }
      }
      return null;
    });

    jsRuntime.onMessage('__native_clearMyVar', (dynamic args) {
      if (isDisposed?.call() == true) return null;
      final map = _safeMap(args);
      if (map != null) {
        final k = map['key']?.toString();
        if (k != null) {
          clearMyVar(
            key: k,
            ruleTitle: ruleTitle,
            persist: map['persist'] != false,
            persistVariable: persistVariable,
            memoryVariableHandler: memoryVariableHandler,
          );
        }
      }
      return null;
    });

    jsRuntime.onMessage('__native_getMyVar', (dynamic args) {
      if (isDisposed?.call() == true) return '';
      final map = _safeMap(args);
      if (map == null) return '';
      final k = map['key']?.toString() ?? '';
      final rawKey = map['rawKey']?.toString() ?? '';
      String? val;
      if (k.isNotEmpty && _globalVarCache.containsKey(k)) {
        val = _globalVarCache[k];
      } else if (rawKey.isNotEmpty && _globalVarCache.containsKey(rawKey)) {
        val = _globalVarCache[rawKey];
      } else if (ruleTitle.isNotEmpty && rawKey.isNotEmpty && _globalVarCache.containsKey('$ruleTitle@$rawKey')) {
        val = _globalVarCache['$ruleTitle@$rawKey'];
      }
      if (val == null) return '';
      return jsonEncode({'found': true, 'value': val});
    });

    jsRuntime.onMessage('__native_listMyVarKeys', (dynamic args) {
      if (isDisposed?.call() == true) return '[]';
      final prefix = '$ruleTitle@';
      final keys = <String>{};
      for (final k in _globalVarCache.keys) {
        if (k.startsWith(prefix)) {
          keys.add(k.substring(prefix.length));
        }
      }
      return jsonEncode(keys.toList());
    });
  }

  static Map<String, dynamic>? _safeMap(dynamic args) {
    if (args == null) return null;
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String) {
      try {
        final d = jsonDecode(args);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return null;
  }
}
