import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../../database/app_database.dart';
import '../sandbox/hiker_storage_bridge.dart';

typedef HikerBundleAssets = ({String crypto, String shims, String template});

/// Isolate 资源加载与串行化持久化队列管理器
class IsolateAssetsAndStorage {
  IsolateAssetsAndStorage._();

  static Future<void> _storageWrites = Future.value();
  static Future<bool>? vaultSync;
  static Future<HikerBundleAssets>? assetsFuture;
  static final Map<String, String> publicItemMemory = {};

  /// 规则变量变更单调版本号（用于父页面在子页面写回 setItem/putMyVar 后自动失效缓存并静默刷新）
  static int variableWriteRevision = 0;

  static Future<void> waitForPendingWrites({Duration? timeout}) {
    final future = _storageWrites;
    return timeout != null
        ? future.timeout(timeout, onTimeout: () {})
        : future;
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
    _storageWrites = _storageWrites.then((_) async {
      if (value == null) {
        await AppDatabase.instance.clearVar(key);
        if (scopedKey != null) await AppDatabase.instance.clearVar(scopedKey);
      } else {
        await AppDatabase.instance.putVar(key, value);
        if (scopedKey != null) {
          await AppDatabase.instance.putVar(scopedKey, value);
        }
      }
    }).catchError((Object error) {
      debugPrint('[HikerIsolateRunner] enqueueVarWrite 变量保存失败: $error');
    });
    return _storageWrites;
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
    _storageWrites = _storageWrites.then((_) async {
      if (ruleTitle.isNotEmpty) {
        await AppDatabase.instance.saveRuleConfig(ruleTitle, configMap);
      }
    }).catchError((Object error) {
      debugPrint('[HikerIsolateRunner] 配置落库失败：$error');
    });
    return _storageWrites;
  }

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
      final write = _storageWrites = _storageWrites.then((_) async {
        await AppDatabase.instance.putVar(storageKey, val);
      }).catchError((_) {});
      trackWrite(write);
      return 'ok';
    }
    if (op == 'clear') {
      variableWriteRevision++;
      publicItemMemory.remove(storageKey);
      final write = _storageWrites = _storageWrites.then((_) async {
        await AppDatabase.instance.clearVar(storageKey);
      }).catchError((_) {});
      trackWrite(write);
      return 'ok';
    }
    String? found = publicItemMemory[storageKey];
    if (found == null) {
      try {
        found = await AppDatabase.instance.getVar(storageKey);
        if (found != null) publicItemMemory[storageKey] = found;
      } catch (_) {}
    }
    return found ?? '';
  }

  static String? _resolveScopedKey(String key, String? ruleTitle) {
    if (ruleTitle == null || ruleTitle.isEmpty) return null;
    if (!key.contains('@')) return '$ruleTitle@$key';
    if (key.startsWith('$ruleTitle@')) {
      return key.substring('$ruleTitle@'.length);
    }
    return null;
  }

  static Future<HikerBundleAssets> loadAssets() async {
    Future<String> read(String name) async {
      try {
        return await rootBundle.loadString(name);
      } catch (_) {
        try {
          final file = File(name);
          if (file.existsSync()) return await file.readAsString();
        } catch (_) {}
        return '';
      }
    }

    final files = await Future.wait([
      read('assets/shims/crypto-js.js'),
      read('assets/shims/hiker-core-shim.bundle.js'),
      read('assets/rules/moban_q.json'),
    ]);
    return (crypto: files[0], shims: files[1], template: files[2]);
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
