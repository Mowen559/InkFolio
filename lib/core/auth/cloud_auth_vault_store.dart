import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';

/// 云端认证与设备私钥原子落盘保险箱 (CloudAuthVaultStore)
///
/// 作为 SQLite WAL (`hk_storage`) 的独立镜像备份层：
/// 1. 防止窗口关闭 / 强杀进程时 SQLite WAL 未 checkpoint 导致登录态或设备 ECDSA 私钥丢失；
/// 2. 防止异常重连或数据库迁移引发 `cloud_device_ec_keypair` 被静默重生成从而触发服务端 401 踢登；
/// 3. 采用 `.tmp` 写盘 + flush + 原子覆盖写入，确保任意时刻掉电或强退不产生半写损坏文件。
class CloudAuthVaultStore {
  CloudAuthVaultStore._();
  static final CloudAuthVaultStore instance = CloudAuthVaultStore._();

  static const String vaultFileName = 'deepcloud_auth_vault.json';
  static const List<String> sessionKeys = [
    'cloud_token',
    'cloud_refresh_token',
    'cloud_user_info',
    'cloud_ever_logged_in',
    'cloud_offline_mode',
  ];

  String? _vaultFilePath;
  bool _disableDefaultPathForTest = false;

  void setPersistentDirectory(String dirPath) {
    final clean = dirPath.trim();
    if (clean.isEmpty) return;
    _vaultFilePath = p.join(clean, vaultFileName);
    _disableDefaultPathForTest = false;
  }

  @visibleForTesting
  void setVaultPathForTesting(String? filePath, {bool disableDefault = true}) {
    _vaultFilePath = filePath;
    _disableDefaultPathForTest = disableDefault && filePath == null;
  }

  Future<String?> _resolvePath() async {
    if (_vaultFilePath != null && _vaultFilePath!.isNotEmpty) return _vaultFilePath;
    if (_disableDefaultPathForTest || kIsWeb) return null;
    try {
      final dir = await AppDirectoryResolver.resolveSupportDirectory();
      _vaultFilePath = p.join(dir.path, vaultFileName);
      return _vaultFilePath;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> readAll() async {
    final path = await _resolvePath();
    if (path == null) return const {};
    try {
      final file = File(path);
      if (!file.existsSync()) return const {};
      final raw = file.readAsStringSync();
      if (raw.trim().isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, String>{};
      decoded.forEach((k, v) {
        final key = k?.toString().trim() ?? '';
        final val = v?.toString() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) result[key] = val;
      });
      return result;
    } catch (e) {
      debugPrint('[CloudAuthVaultStore] 读取备份保险箱异常: $e');
      return const {};
    }
  }

  Future<String?> readKey(String key) async {
    final all = await readAll();
    final v = all[key];
    return (v != null && v.isNotEmpty) ? v : null;
  }

  Future<void> writeEntries(Map<String, String> entries) async {
    if (entries.isEmpty) return;
    final path = await _resolvePath();
    if (path == null) return;
    try {
      final merged = Map<String, String>.from(await readAll());
      entries.forEach((k, v) {
        if (v.isEmpty) {
          merged.remove(k);
        } else {
          merged[k] = v;
        }
      });
      await _atomicWriteJson(path, merged);
    } catch (e) {
      debugPrint('[CloudAuthVaultStore] 写入备份保险箱异常: $e');
    }
  }

  /// 仅清除云端登录会话键，严格保留设备 ECDSA 密钥对与硬件指纹
  Future<void> clearSessionEntries() async {
    await writeEntries({for (final k in sessionKeys) k: ''});
  }

  /// 双写云端会话至 SQLite 与原子保险箱，确保强杀进程/关窗不丢失登录态
  Future<void> persistSession({
    required Future<void> Function(String key, String value) putDbVar,
    required String token,
    required String refresh,
    String? userInfoJson,
  }) async {
    final entries = <String, String>{
      'cloud_token': token,
      'cloud_refresh_token': refresh,
      'cloud_ever_logged_in': '1',
      'cloud_offline_mode': '',
      if (userInfoJson != null) 'cloud_user_info': userInfoJson,
    };
    for (final e in entries.entries) {
      await putDbVar(e.key, e.value);
    }
    await writeEntries(entries);
  }

  /// 从 SQLite 与原子保险箱双向兜底恢复云端会话，并自动双向补齐缺失副本
  Future<({String token, String refresh, String userInfo, bool everLoggedIn, bool offlineGuestMode})> loadSessionWithFallback({
    required Future<String?> Function(String key) getDbVar,
    required Future<void> Function(String key, String value) putDbVar,
  }) async {
    String dbToken = '', dbRefresh = '', dbUser = '', dbEver = '', dbOffline = '';
    try {
      dbToken = (await getDbVar('cloud_token'))?.trim() ?? '';
      dbRefresh = (await getDbVar('cloud_refresh_token'))?.trim() ?? '';
      dbUser = (await getDbVar('cloud_user_info'))?.trim() ?? '';
      dbEver = (await getDbVar('cloud_ever_logged_in'))?.trim() ?? '';
      dbOffline = (await getDbVar('cloud_offline_mode'))?.trim() ?? '';
    } catch (e) {
      debugPrint('[CloudAuthVaultStore] 读取 SQLite 会话异常，降级读取保险箱: $e');
    }
    final vault = await readAll();
    final vToken = vault['cloud_token']?.trim() ?? '';
    final vRefresh = vault['cloud_refresh_token']?.trim() ?? '';
    final vUser = vault['cloud_user_info']?.trim() ?? '';
    final vEver = vault['cloud_ever_logged_in']?.trim() ?? '';
    final vOffline = vault['cloud_offline_mode']?.trim() ?? '';

    final token = dbToken.isNotEmpty ? dbToken : vToken;
    final refresh = dbRefresh.isNotEmpty ? dbRefresh : vRefresh;
    final userInfo = dbUser.isNotEmpty ? dbUser : vUser;
    final everLoggedIn = dbEver == '1' || vEver == '1' || token.isNotEmpty || refresh.isNotEmpty || userInfo.isNotEmpty;
    final offlineGuestMode = !everLoggedIn && (dbOffline == '1' || vOffline == '1');

    if (dbToken.isEmpty && token.isNotEmpty) {
      try {
        await putDbVar('cloud_token', token);
        if (refresh.isNotEmpty) await putDbVar('cloud_refresh_token', refresh);
        if (userInfo.isNotEmpty) await putDbVar('cloud_user_info', userInfo);
      } catch (_) {}
    }
    if (everLoggedIn && dbEver != '1') {
      try { await putDbVar('cloud_ever_logged_in', '1'); } catch (_) {}
    }
    if (offlineGuestMode && dbOffline != '1') {
      try { await putDbVar('cloud_offline_mode', '1'); } catch (_) {}
    }
    if (vToken.isEmpty && token.isNotEmpty) {
      await writeEntries({
        'cloud_token': token,
        if (refresh.isNotEmpty) 'cloud_refresh_token': refresh,
        if (userInfo.isNotEmpty) 'cloud_user_info': userInfo,
        if (everLoggedIn) 'cloud_ever_logged_in': '1',
      });
    } else if (everLoggedIn && vEver != '1') {
      await writeEntries({'cloud_ever_logged_in': '1'});
    } else if (offlineGuestMode && vOffline != '1') {
      await writeEntries({'cloud_offline_mode': '1'});
    }
    return (
      token: token,
      refresh: refresh,
      userInfo: userInfo,
      everLoggedIn: everLoggedIn,
      offlineGuestMode: offlineGuestMode,
    );
  }

  Future<void> _atomicWriteJson(String targetPath, Map<String, String> data) async {
    final target = File(targetPath);
    if (!target.parent.existsSync()) {
      target.parent.createSync(recursive: true);
    }
    final encoded = jsonEncode(data);
    final tmpPath = '$targetPath.tmp';
    final tmp = File(tmpPath);
    final raf = tmp.openSync(mode: FileMode.writeOnly);
    try {
      raf.writeStringSync(encoded);
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    try {
      tmp.renameSync(targetPath);
    } catch (_) {
      target.writeAsStringSync(encoded, flush: true);
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
    }
  }
}
