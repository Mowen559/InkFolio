import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../toolkits/netdisk_account_store.dart';

/// CatVod / 猫源 Worker `data/wexfnwconfig.json` 本机网盘凭据非覆盖同步器
///
/// 仅读取本机 `NetdiskAccountStore`（含 `LocalCredentialVaultService`）凭据并按 CatVod 标准
/// `/pan/<provider>/...` 路径增量合入 `wexfnwconfig.json`，通过 `_meta._deepcloudSynced`
/// 追踪由宿主托管的键值，避免覆盖用户在猫源配置中心手工填入的自有凭据，且绝不上云。
class CatVodCredentialSyncHelper {
  CatVodCredentialSyncHelper._();

  static const String _syncedMetaKey = '_deepcloudSynced';

  /// 将本机已登录网盘凭据非覆盖地同步到 [dirPath]/data/wexfnwconfig.json，返回当前有效凭据摘要
  static Future<String> syncCredentialsToDir(
    String dirPath, {
    Map<String, NetdiskAccountRecord>? accountsOverride,
  }) async {
    final cleanDir = dirPath.trim();
    if (cleanDir.isEmpty) return '';

    final all = accountsOverride ?? await NetdiskAccountStore.loadAll();
    final desired = _collectDesiredPaths(all);
    final digest = _computeDigest(desired);

    final configFile = File(p.join(cleanDir, 'data', 'wexfnwconfig.json'));
    final exists = await configFile.exists();
    final hasAnyNonEmpty = desired.values.any((v) => v.isNotEmpty);
    if (!exists && !hasAnyNonEmpty) {
      return digest;
    }

    final root = exists ? _readJsonMapSafely(await configFile.readAsString()) : <String, dynamic>{};
    final meta = root['_meta'] is Map
        ? Map<String, dynamic>.from(root['_meta'] as Map)
        : <String, dynamic>{};
    final synced = meta[_syncedMetaKey] is Map
        ? Map<String, dynamic>.from(meta[_syncedMetaKey] as Map)
        : <String, dynamic>{};

    var changed = false;
    for (final entry in desired.entries) {
      final dotPath = entry.key;
      final newVal = entry.value;
      final curVal = _getAtPath(root, dotPath);
      final prevSynced = synced[dotPath]?.toString();

      if (newVal.isNotEmpty) {
        if (curVal.isEmpty || (prevSynced != null && curVal == prevSynced)) {
          if (curVal != newVal) {
            _setAtPath(root, dotPath, newVal);
            changed = true;
          }
          if (prevSynced != newVal) {
            synced[dotPath] = newVal;
            changed = true;
          }
        }
      } else if (prevSynced != null) {
        if (curVal == prevSynced) {
          _deleteAtPath(root, dotPath);
          changed = true;
        }
        synced.remove(dotPath);
        changed = true;
      }
    }

    if (!changed) return digest;

    if (synced.isEmpty) {
      meta.remove(_syncedMetaKey);
    } else {
      meta[_syncedMetaKey] = synced;
    }
    meta['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    root['_meta'] = meta;

    await configFile.parent.create(recursive: true);
    const encoder = JsonEncoder.withIndent('  ');
    await configFile.writeAsString('${encoder.convert(root)}\n', flush: true);
    return digest;
  }

  static Map<String, String> _collectDesiredPaths(Map<String, NetdiskAccountRecord> all) {
    String cred(String provider) => (all[provider]?.cookie ?? '').trim();
    final out = <String, String>{
      'pan.quark.cookie': cred('quark'),
      'pan.baidu.cookie': cred('baidu'),
      'pan.pan115.cookie': cred('pan115'),
      'pan.ali.token': cred('alipan'),
    };
    _applyStructuredOrRaw(out, 'pan.uc', cred('uc'), defaultKey: 'cookie', extraKeys: const ['token', 'refreshToken', 'ut']);
    _applyStructuredOrRaw(out, 'pan.pan189', cred('tianyi'), defaultKey: 'cookie', extraKeys: const ['account', 'password']);
    _applyStructuredOrRaw(out, 'pan.pan123', cred('pan123'), defaultKey: 'auth', extraKeys: const ['account', 'password']);
    return out;
  }

  static void _applyStructuredOrRaw(
    Map<String, String> out,
    String prefix,
    String raw, {
    required String defaultKey,
    required List<String> extraKeys,
  }) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          for (final key in [defaultKey, ...extraKeys]) {
            final v = '${decoded[key] ?? ''}'.trim();
            if (v.isNotEmpty || key == defaultKey) {
              out['$prefix.$key'] = v;
            }
          }
          return;
        }
      } catch (_) {}
    }
    out['$prefix.$defaultKey'] = trimmed;
  }

  static String _computeDigest(Map<String, String> desired) {
    final nonEmpty = desired.entries.where((e) => e.value.isNotEmpty).toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return nonEmpty.map((e) => '${e.key}=${e.value}').join('|');
  }

  static Map<String, dynamic> _readJsonMapSafely(String raw) {
    var text = raw;
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      text = text.substring(1);
    }
    if (text.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  static String _getAtPath(Map<String, dynamic> root, String dotPath) {
    dynamic cur = root;
    for (final seg in dotPath.split('.')) {
      if (cur is! Map) return '';
      cur = cur[seg];
    }
    return cur == null ? '' : '$cur'.trim();
  }

  static void _setAtPath(Map<String, dynamic> root, String dotPath, String value) {
    final segs = dotPath.split('.');
    Map<String, dynamic> cur = root;
    for (var i = 0; i < segs.length - 1; i++) {
      final key = segs[i];
      final next = cur[key];
      if (next is Map<String, dynamic>) {
        cur = next;
      } else if (next is Map) {
        final converted = Map<String, dynamic>.from(next);
        cur[key] = converted;
        cur = converted;
      } else {
        final created = <String, dynamic>{};
        cur[key] = created;
        cur = created;
      }
    }
    cur[segs.last] = value;
  }

  static void _deleteAtPath(Map<String, dynamic> root, String dotPath) {
    final segs = dotPath.split('.');
    Map<String, dynamic> cur = root;
    for (var i = 0; i < segs.length - 1; i++) {
      final next = cur[segs[i]];
      if (next is! Map) return;
      if (next is! Map<String, dynamic>) {
        final converted = Map<String, dynamic>.from(next);
        cur[segs[i]] = converted;
        cur = converted;
      } else {
        cur = next;
      }
    }
    cur.remove(segs.last);
  }
}
