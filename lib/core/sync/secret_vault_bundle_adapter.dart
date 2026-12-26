import 'dart:convert';
import '../database/app_database.dart';
import '../toolkits/netdisk_account_store.dart';
import 'sync_models.dart';
import 'trakt_outbox_store.dart';

/// 端到端加密金库（`secret_vault_v1`）业务适配器：
/// - 仅采集用户真实外部私密凭据：网盘 Cookie/Token、Trakt 会话、WebDAV 配置；
/// - **严禁**包含本平台 JWT / RefreshToken / 设备 EC 私钥 / agentPairingToken；
/// - 恢复时严格按 `updatedAtMs` 执行 LWW 合并，绝不以旧凭据覆盖本机较新凭据。
class SecretVaultBundleAdapter {
  SecretVaultBundleAdapter._();

  static const Set<String> _forbiddenTopLevelKeys = {
    'cloud_token',
    'cloud_refresh_token',
    'cloud_device_ec_keypair',
    'agentPairingToken',
    '__setting_agent_pairing_token__',
  };

  /// 采集本机需要纳入 E2EE 同步的私密凭据包（纯测试可注入 override）
  static Future<Map<String, dynamic>> exportLocalSecrets({
    Future<Map<String, NetdiskAccountRecord>> Function()? netdiskLoader,
    Future<String?> Function(String key)? kvReader,
  }) async {
    final readKv = kvReader ?? AppDatabase.instance.getVar;
    final loadNetdisk = netdiskLoader ?? NetdiskAccountStore.loadAll;

    final netdiskMap = <String, dynamic>{};
    try {
      final all = await loadNetdisk();
      for (final entry in all.entries) {
        if (entry.value.isLoggedIn) {
          netdiskMap[entry.key] = {
            'cookie': entry.value.cookie,
            'accountName': entry.value.accountName,
            'updatedAtMs': entry.value.updatedAtMs,
          };
        }
      }
    } catch (_) {}

    Map<String, dynamic>? traktMap;
    try {
      final rawTrakt = await readKv(TraktOutboxStore.sessionStorageKey);
      if (rawTrakt != null && rawTrakt.trim().isNotEmpty) {
        final decoded = jsonDecode(rawTrakt);
        if (decoded is Map) {
          traktMap = Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}

    Map<String, dynamic>? webDavMap;
    try {
      final rawDav = await readKv('sys_webdav_config');
      if (rawDav != null && rawDav.trim().isNotEmpty) {
        final decoded = jsonDecode(rawDav);
        if (decoded is Map && '${decoded['url'] ?? ''}'.trim().isNotEmpty) {
          webDavMap = Map<String, dynamic>.from(decoded);
          webDavMap.putIfAbsent('updatedAtMs', () => 0);
        }
      }
    } catch (_) {}

    return <String, dynamic>{
      'schemaVersion': 1,
      if (netdiskMap.isNotEmpty) 'netdisk': netdiskMap,
      if (traktMap != null) 'trakt': traktMap,
      if (webDavMap != null) 'webdav': webDavMap,
    };
  }

  /// 将解密后的金库载荷安全 LWW 合入本机（绝不写入平台认证/设备私钥字段）
  static Future<({int netdiskRestored, bool traktRestored, bool webdavRestored})>
      mergeDecryptedSecrets(
    Map<String, dynamic> decrypted, {
    Future<Map<String, NetdiskAccountRecord>> Function()? netdiskLoader,
    Future<void> Function(String provider, String cookie, String accountName)? netdiskSaver,
    Future<String?> Function(String key)? kvReader,
    Future<void> Function(String key, String value)? kvWriter,
  }) async {
    final sanitized = Map<String, dynamic>.from(decrypted)
      ..removeWhere((k, _) => _forbiddenTopLevelKeys.contains(k));
    final readKv = kvReader ?? AppDatabase.instance.getVar;
    final writeKv = kvWriter ?? AppDatabase.instance.putVar;
    final loadNetdisk = netdiskLoader ?? NetdiskAccountStore.loadAll;
    final saveNetdisk = netdiskSaver ??
        (provider, cookie, accountName) async {
          await NetdiskAccountStore.saveAccount(provider, cookie, accountName: accountName);
        };

    var netdiskRestored = 0;
    final rawNetdisk = sanitized['netdisk'];
    if (rawNetdisk is Map) {
      final localAll = await loadNetdisk();
      for (final entry in rawNetdisk.entries) {
        final provider = '${entry.key}'.trim();
        final item = entry.value;
        if (provider.isEmpty || item is! Map) continue;
        final cookie = '${item['cookie'] ?? ''}'.trim();
        if (cookie.isEmpty) continue;
        final remoteTs = (item['updatedAtMs'] as num?)?.toInt() ?? 0;
        final localRec = localAll[provider];
        final localTs = localRec?.updatedAtMs ?? 0;
        if (localRec == null || !localRec.isLoggedIn || remoteTs > localTs) {
          await saveNetdisk(provider, cookie, '${item['accountName'] ?? ''}');
          netdiskRestored++;
        }
      }
    }

    var traktRestored = false;
    final rawTrakt = sanitized['trakt'];
    if (rawTrakt is Map) {
      final existingRaw = await readKv(TraktOutboxStore.sessionStorageKey);
      final remoteExp = (rawTrakt['expiresAtMs'] as num?)?.toInt() ?? 0;
      var shouldWrite = existingRaw == null || existingRaw.trim().isEmpty;
      if (!shouldWrite) {
        try {
          final localDec = jsonDecode(existingRaw);
          if (localDec is Map) {
            final localExp = (localDec['expiresAtMs'] as num?)?.toInt() ?? 0;
            shouldWrite = remoteExp > localExp;
          }
        } catch (_) {
          shouldWrite = true;
        }
      }
      if (shouldWrite) {
        await writeKv(TraktOutboxStore.sessionStorageKey, jsonEncode(rawTrakt));
        traktRestored = true;
      }
    }

    var webdavRestored = false;
    final rawDav = sanitized['webdav'];
    if (rawDav is Map && '${rawDav['url'] ?? ''}'.trim().isNotEmpty) {
      final existingRaw = await readKv('sys_webdav_config');
      final remoteTs = (rawDav['updatedAtMs'] as num?)?.toInt() ?? 0;
      var shouldWrite = existingRaw == null || existingRaw.trim().isEmpty;
      if (!shouldWrite) {
        try {
          final localDec = jsonDecode(existingRaw);
          if (localDec is Map) {
            final localUrl = '${localDec['url'] ?? ''}'.trim();
            final localTs = (localDec['updatedAtMs'] as num?)?.toInt() ?? 0;
            shouldWrite = localUrl.isEmpty || remoteTs > localTs;
          }
        } catch (_) {
          shouldWrite = true;
        }
      }
      if (shouldWrite) {
        final cfg = WebDavConfig.fromMap(Map<String, dynamic>.from(rawDav));
        final savedMap = cfg.toMap()..['updatedAtMs'] = remoteTs;
        await writeKv('sys_webdav_config', jsonEncode(savedMap));
        webdavRestored = true;
      }
    }

    return (
      netdiskRestored: netdiskRestored,
      traktRestored: traktRestored,
      webdavRestored: webdavRestored,
    );
  }
}
