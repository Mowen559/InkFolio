import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'cloud_sync_doc_models.dart';
import 'e2ee_sync_key_service.dart';

/// 端到端加密的 `secret_vault_v1`（网盘凭据 / Trakt / WebDAV 配置）双向同步助手
class CloudSyncDocVault {
  CloudSyncDocVault._();

  static const String docVault = 'secret_vault_v1';
  static String _metaKey(String uid) => 'cloud_sync_doc_meta_${uid}_$docVault';

  /// 从云端读取并解密金库；无密钥或未开启时直接跳过，密码错误抛出 [E2eeDecryptException]
  static Future<({bool ok, bool exists, Map<String, dynamic>? secrets, int version})> pullAndDecrypt({
    required String uid,
    required E2eeSyncKeyService keyService,
    SyncDocRequestFn? requestOverride,
    E2eeKvReader? kvReadOverride,
    E2eeKvWriter? kvWriteOverride,
    String? passphraseForUnlock,
  }) async {
    final req = requestOverride ??
        (method, path, {data, headers}) => CloudAuthService.instance.executeAuthorizedRequest(
              method, path, data: data, extraHeaders: headers,
            );
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;

    final res = await req('GET', '/api/v1/media/sync/docs/$docVault');
    if (res == null || (res.statusCode ?? 0) < 200 || (res.statusCode ?? 0) >= 300) {
      return (ok: false, exists: false, secrets: null, version: 0);
    }
    final vo = CloudSyncDocCodec.unwrapData(res.data);
    if (vo is! Map || vo['exists'] != true) {
      return (ok: true, exists: false, secrets: null, version: 0);
    }
    final version = (vo['version'] as num?)?.toInt() ?? 0;
    final envelope = CloudSyncDocCodec.decodeJsonMap(vo['payload']);
    if (!E2eeSyncKeyService.isEncryptedEnvelope(envelope)) {
      return (ok: true, exists: false, secrets: null, version: version);
    }
    if (passphraseForUnlock != null && passphraseForUnlock.isNotEmpty) {
      final unlocked = E2eeSyncKeyService.unlockEnvelopeWithPassphrase(
        envelope!,
        passphrase: passphraseForUnlock,
      );
      await keyService.saveLocalKey(
        uid,
        key: unlocked.key,
        salt: unlocked.salt,
        iterations: unlocked.iterations,
        kvWriteOverride: writeKv,
      );
      await writeKv(_metaKey(uid), jsonEncode({'version': version, 'hash': '${vo['contentHash'] ?? ''}'}));
      return (ok: true, exists: true, secrets: unlocked.payload, version: version);
    }
    final localKey = await keyService.loadLocalKey(uid, kvReadOverride: readKv);
    if (localKey == null) {
      throw const E2eeDecryptException('请先输入同步密码以解锁云端私密金库');
    }
    final plain = E2eeSyncKeyService.decryptEnvelope(envelope!, key: localKey.key);
    await writeKv(_metaKey(uid), jsonEncode({'version': version, 'hash': '${vo['contentHash'] ?? ''}'}));
    return (ok: true, exists: true, secrets: plain, version: version);
  }

  /// 加密并上传网盘/Trakt/WebDAV 私密凭据至 `secret_vault_v1`（仅在开关开启且本地有密钥时执行）
  static Future<bool> encryptAndPush({
    required String uid,
    required Map<String, dynamic> secrets,
    required E2eeSyncKeyService keyService,
    SyncDocRequestFn? requestOverride,
    E2eeKvReader? kvReadOverride,
    E2eeKvWriter? kvWriteOverride,
  }) async {
    final readKv = kvReadOverride ?? AppDatabase.instance.getVar;
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    if (!await keyService.isEnabled(uid, kvReadOverride: readKv)) return false;
    final localKey = await keyService.loadLocalKey(uid, kvReadOverride: readKv);
    if (localKey == null) return false;

    final req = requestOverride ??
        (method, path, {data, headers}) => CloudAuthService.instance.executeAuthorizedRequest(
              method, path, data: data, extraHeaders: headers,
            );
    final meta = CloudSyncDocCodec.parseMeta(await readKv(_metaKey(uid)));
    final envelope = E2eeSyncKeyService.encryptJson(
      secrets,
      key: localKey.key,
      salt: localKey.salt,
      iterations: localKey.iterations,
    );
    try {
      final res = await req(
        'PUT',
        '/api/v1/media/sync/docs/$docVault',
        data: {'payload': envelope, 'expectedVersion': meta.version},
      );
      if (res != null && (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300) {
        final vo = CloudSyncDocCodec.unwrapData(res.data);
        final nextVer = vo is Map ? ((vo['version'] as num?)?.toInt() ?? meta.version + 1) : meta.version + 1;
        final nextHash = vo is Map ? '${vo['contentHash'] ?? ''}' : '';
        await writeKv(_metaKey(uid), jsonEncode({'version': nextVer, 'hash': nextHash}));
        return true;
      }
    } catch (e) {
      debugPrint('[CloudSyncDocVault] push degraded silently: $e');
    }
    return false;
  }

  /// 物理清空云端私密金库与历史密文
  static Future<bool> clearAllEncryptedDocs({
    required String uid,
    SyncDocRequestFn? requestOverride,
    E2eeKvWriter? kvWriteOverride,
  }) async {
    final req = requestOverride ??
        (method, path, {data, headers}) => CloudAuthService.instance.executeAuthorizedRequest(
              method, path, data: data, extraHeaders: headers,
            );
    final writeKv = kvWriteOverride ?? AppDatabase.instance.putVar;
    try {
      final r1 = await req('DELETE', '/api/v1/media/sync/docs/$docVault');
      final r2 = await req('DELETE', '/api/v1/media/sync/docs/recent_history_v1');
      final ok = (r1?.statusCode ?? 0) >= 200 && (r1?.statusCode ?? 0) < 300 &&
          (r2?.statusCode ?? 0) >= 200 && (r2?.statusCode ?? 0) < 300;
      if (uid.trim().isNotEmpty) {
        await writeKv(_metaKey(uid.trim()), '');
        await writeKv('cloud_sync_doc_meta_${uid.trim()}_recent_history_v1', '');
        await writeKv('cloud_sync_doc_cache_${uid.trim()}_recent_history_v1', '');
      }
      return ok;
    } catch (_) {
      return false;
    }
  }
}
