import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../../database/app_database.dart';
import '../../network/hiker_virtual_protocol_resolver.dart';
import '../sandbox/hiker_storage_bridge.dart';

typedef HikerBundleAssets = ({
  String crypto,
  String shims,
  String template,
  String cryptoJava,
});

/// Isolate 资源加载与串行化持久化队列管理器
class IsolateAssetsAndStorage {
  IsolateAssetsAndStorage._();

  static Future<void> _storageWrites = Future.value();
  static int _writeSeq = 0;
  static int _completedWriteSeq = 0;
  static Future<bool>? vaultSync;
  static Future<HikerBundleAssets>? assetsFuture;
  static final Map<String, String> publicItemMemory = {};

  static bool get hasPendingWrites => _completedWriteSeq < _writeSeq;

  /// 规则变量变更单调版本号（用于父页面在子页面写回 setItem/putMyVar 后自动失效缓存并静默刷新）
  static int variableWriteRevision = 0;

  static Future<void> waitForPendingWrites({Duration? timeout}) {
    if (!hasPendingWrites) return Future.value();
    final future = _storageWrites;
    return timeout != null
        ? future.timeout(timeout, onTimeout: () {})
        : future;
  }

  static Future<void> _trackStorageWrite(Future<void> Function() task) {
    final ticket = ++_writeSeq;
    _storageWrites = _storageWrites
        .then((_) => task())
        .catchError((Object error) {
      debugPrint('[HikerIsolateRunner] 存储队列写入失败: $error');
    }).whenComplete(() {
      if (ticket > _completedWriteSeq) _completedWriteSeq = ticket;
    });
    return _storageWrites;
  }

  /// 异步入队变量存储任务，保证线程安全与时钟有序
  static Future<void> enqueueVarWrite(
    String key,
    String? value, [
    String? ruleTitle,
  ]) {
    variableWriteRevision++;
    if (value == null) {
      HikerStorageBridge.clearVarMemoryCache(key, ruleTitle);
    } else {
      HikerStorageBridge.updateVarMemoryCache(key, value, ruleTitle ?? '');
    }
    final scopedKey = _resolveScopedKey(key, ruleTitle);
    return _trackStorageWrite(() async {
      if (value == null) {
        await AppDatabase.instance.clearVar(key);
        if (scopedKey != null) await AppDatabase.instance.clearVar(scopedKey);
      } else {
        await AppDatabase.instance.putVar(key, value);
        if (scopedKey != null) {
          await AppDatabase.instance.putVar(scopedKey, value);
        }
      }
    });
  }

  /// 清理规则内存变量（clearMyVar）时同时清除历史版本误写入 SQLite 的同名键，
  /// 防止下次 initSandbox 通过 loadAndPurgeScopedVariables 把旧搜索 url/page 复活。
  static Future<void> clearVariableMemoryAndPersistent(
    String key,
    String? ruleTitle,
  ) {
    variableWriteRevision++;
    final cleanKey = key.trim();
    if (cleanKey.isEmpty) return Future.value();
    final cleanTitle = ruleTitle?.trim() ?? '';
    final keys = <String>{cleanKey};
    if (cleanTitle.isNotEmpty) {
      final prefix = '$cleanTitle@';
      if (cleanKey.startsWith(prefix)) {
        keys.add(cleanKey.substring(prefix.length));
      } else if (!cleanKey.contains('@')) {
        keys.add('$cleanTitle@$cleanKey');
      }
    }
    HikerStorageBridge.removeMemoryKeys(keys);
    if (cleanTitle.isNotEmpty) {
      HikerStorageBridge.clearVarMemoryCache(cleanKey, cleanTitle);
    }
    return _trackStorageWrite(() async {
      for (final k in keys) {
        if (k.isEmpty) continue;
        await AppDatabase.instance.clearVar(k);
      }
    });
  }

  static Future<void> drainStorageWrites() async {
    try {
      await _storageWrites;
    } catch (_) {}
  }

  static Future<void> persistRuleConfig(
    String ruleTitle,
    Map<String, dynamic> configMap,
  ) {
    return _trackStorageWrite(() async {
      if (ruleTitle.isNotEmpty) {
        await AppDatabase.instance.saveRuleConfig(ruleTitle, configMap);
      }
    });
  }

  static final Set<String> _checkedPublicDbKeys = {};
  static final Map<String, int> _lastMissingPollMs = {};

  static Future<String> handlePublicItem({
    required String op,
    required String key,
    required String? value,
    required void Function(Future<void> write) trackWrite,
  }) async {
    final storageKey = '__public__@$key';
    if (op == 'set') {
      variableWriteRevision++;
      final val = value ?? '';
      publicItemMemory[storageKey] = val;
      _checkedPublicDbKeys.add(storageKey);
      _lastMissingPollMs.remove(storageKey);
      final write = _trackStorageWrite(() => AppDatabase.instance.putVar(storageKey, val));
      trackWrite(write);
      return 'ok';
    }
    if (op == 'clear') {
      variableWriteRevision++;
      publicItemMemory.remove(storageKey);
      _checkedPublicDbKeys.remove(storageKey);
      _lastMissingPollMs.remove(storageKey);
      final write = _trackStorageWrite(() => AppDatabase.instance.clearVar(storageKey));
      trackWrite(write);
      return 'ok';
    }
    String? found = publicItemMemory[storageKey];
    if (found == null) {
      if (!_checkedPublicDbKeys.contains(storageKey)) {
        _checkedPublicDbKeys.add(storageKey);
        try {
          found = await AppDatabase.instance.getVar(storageKey);
          if (found != null) publicItemMemory[storageKey] = found;
        } catch (_) {}
      }
      if (found == null) {
        final now = DateTime.now().millisecondsSinceEpoch;
        final lastPoll = _lastMissingPollMs[storageKey];
        _lastMissingPollMs[storageKey] = now;
        // 避免跨 Isolate getVar 自旋轮询（如 while(!getVar(gateKey,''))）打满 CPU 与 FFI 通道
        if (lastPoll != null && now - lastPoll < 250) {
          await Future.delayed(const Duration(milliseconds: 12));
        }
      }
    }
    return found ?? '';
  }

  static String? _resolveScopedKey(String key, String? ruleTitle) {
    if (ruleTitle == null || ruleTitle.isEmpty) return null;
    if (key.startsWith('__') || key.startsWith('hiker://') || key.startsWith('file://')) {
      return null;
    }
    if (!key.contains('@')) return '$ruleTitle@$key';
    return null;
  }

  static Future<HikerBundleAssets> loadAssets() async {
    Future<String> read(String name) async {
      try {
        final file = File(name);
        if (file.existsSync()) return await file.readAsString();
      } catch (_) {}
      try {
        return await rootBundle.loadString(name, cache: false);
      } catch (_) {}
      return '';
    }

    final files = await Future.wait([
      read('assets/shims/crypto-js.js'),
      read('assets/shims/hiker-core-shim.bundle.js'),
      read('assets/rules/moban_q.json'),
      read('assets/shims/crypto-java.js'),
    ]);
    if (files[3].trim().isNotEmpty) {
      HikerVirtualProtocolResolver.registerCryptoJavaSource(files[3]);
    }
    return (
      crypto: files[0],
      shims: files[1],
      template: files[2],
      cryptoJava: files[3],
    );
  }

  /// 读取并合并作用域变量快照，同步剔除历史大体积 __fetchCache_* 变量避免 init 序列化膨胀
  static Future<Map<String, String>> loadAndPurgeScopedVariables(String ruleTitle) async {
    Map<String, String> variables = {};
    try {
      variables = await AppDatabase.instance.getScopedVars(ruleTitle);
    } catch (error) {
      debugPrint('[HikerIsolateRunner] 作用域变量预读失败：$error');
    }
    final merged = <String, String>{
      ...variables,
      ...HikerStorageBridge.scopedSnapshot(ruleTitle),
    };
    final legacyKeys = <String>[];
    merged.removeWhere((k, v) {
      final isLegacyBig =
          (k.startsWith('__fetchCache_') || k.contains('@__fetchCache_')) &&
          v.length > 2048;
      if (isLegacyBig) legacyKeys.add(k);
      return isLegacyBig;
    });
    for (final lk in legacyKeys) {
      AppDatabase.instance.clearVar(lk).ignore();
    }
    for (final e in merged.entries) {
      if (e.key.startsWith('__public__@') || e.key.startsWith('__public__:')) {
        publicItemMemory[e.key] = e.value;
      }
    }
    return merged;
  }

  static Future<void> removeRepliesDirectory(Directory directory) async {
    try {
      await for (final file in directory.list(followLinks: false)) {
        if (file is File) {
          try {
            await file.delete();
          } on FileSystemException {
            // The worker may have already consumed this reply.
          }
        }
      }
      await directory.delete();
    } on FileSystemException {
      // A worker may have consumed the same file.
    }
  }
}
