import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../auth/cloud_auth_token_helper.dart';
import '../auth/cloud_auth_vault_store.dart';
import '../config/app_directory_resolver.dart';

/// 本地按用户分库解析器（零迁移弹窗、零数据丢失、离线无感）
///
/// 核心规则：
/// 1. 一直离线 / 未登录且从未被认领 -> 继续使用 `deepcloud_mobile.db`（存量数据无感保留）
/// 2. 升级后首个登录账号 -> 自动认领 `deepcloud_mobile.db`（写入 `legacyOwnerUserId`），零复制零弹窗
/// 3. 后续同一 `legacyOwnerUserId` 登录 -> 继续使用 `deepcloud_mobile.db`
/// 4. 其他不同 `userId` 登录 -> 使用独立空库 `deepcloud_u_<safeUserId>.db`
/// 5. 已被认领后退出登录/切回离线 -> 使用独立访客库 `deepcloud_guest.db`，杜绝读取前账号数据
class UserDbScopeResolver {
  UserDbScopeResolver._();
  static final UserDbScopeResolver instance = UserDbScopeResolver._();

  static const String metaFileName = 'deepcloud_account_meta.json';
  static const String legacyDbFileName = 'deepcloud_mobile.db';
  static const String guestDbFileName = 'deepcloud_guest.db';

  String? _metaFilePathOverride;

  @visibleForTesting
  void setMetaPathForTesting(String? path) => _metaFilePathOverride = path;

  static String sanitizeUserId(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (cleaned.isEmpty) return 'unknown';
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  /// 纯函数：根据当前用户与存量库归属计算目标 SQLite 文件名
  static String resolveDbFileName({
    required String? activeUserId,
    required String? legacyOwnerUserId,
  }) {
    final user = activeUserId?.trim() ?? '';
    final owner = legacyOwnerUserId?.trim() ?? '';
    if (user.isEmpty) {
      return owner.isEmpty ? legacyDbFileName : guestDbFileName;
    }
    if (owner.isEmpty || owner == user) {
      return legacyDbFileName;
    }
    return 'deepcloud_u_${sanitizeUserId(user)}.db';
  }

  Future<String?> _resolveMetaPath() async {
    if (_metaFilePathOverride != null && _metaFilePathOverride!.isNotEmpty) {
      return _metaFilePathOverride;
    }
    if (kIsWeb) return null;
    try {
      final dir = await AppDirectoryResolver.resolveSupportDirectory();
      return p.join(dir.path, metaFileName);
    } catch (_) {
      return null;
    }
  }

  Future<String?> readLegacyOwnerUserId() async {
    final path = await _resolveMetaPath();
    if (path == null) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final raw = file.readAsStringSync().trim();
      if (raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final v = decoded['legacyOwnerUserId']?.toString().trim();
        return (v != null && v.isNotEmpty) ? v : null;
      }
    } catch (e) {
      debugPrint('[UserDbScopeResolver] 读取归属元数据异常: $e');
    }
    return null;
  }

  Future<void> _writeLegacyOwnerUserId(String userId) async {
    final path = await _resolveMetaPath();
    if (path == null) return;
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      final tmp = File('$path.tmp');
      final raf = tmp.openSync(mode: FileMode.write);
      try {
        raf.writeStringSync(jsonEncode({'legacyOwnerUserId': userId}));
        raf.flushSync();
      } finally {
        raf.closeSync();
      }
      if (file.existsSync()) file.deleteSync();
      tmp.renameSync(path);
    } catch (e) {
      debugPrint('[UserDbScopeResolver] 写入归属元数据异常: $e');
    }
  }

  /// 计算并按需认领存量库归属（首次登录账号自动接管 `deepcloud_mobile.db`）
  Future<String> resolveAndPersistForUser(String? activeUserId) async {
    final user = activeUserId?.trim() ?? '';
    final owner = await readLegacyOwnerUserId();
    if (user.isNotEmpty && (owner == null || owner.isEmpty)) {
      await _writeLegacyOwnerUserId(user);
      return legacyDbFileName;
    }
    return resolveDbFileName(activeUserId: user, legacyOwnerUserId: owner);
  }

  /// 冷启动前依据独立保险箱 `deepcloud_auth_vault.json` 预判目标数据库文件（免二次关库重启）
  Future<String> resolveForStartup() async {
    try {
      final vault = await CloudAuthVaultStore.instance.readAll();
      String? userId;
      final rawUser = vault['cloud_user_info'] ?? '';
      if (rawUser.isNotEmpty) {
        try {
          final map = jsonDecode(rawUser);
          if (map is Map) {
            userId = map['id']?.toString() ?? map['userId']?.toString();
          }
        } catch (_) {}
      }
      if ((userId == null || userId.trim().isEmpty) && (vault['cloud_token']?.isNotEmpty ?? false)) {
        userId = CloudAuthTokenHelper.extractJwtIdentity(vault['cloud_token']!).userId;
      }
      return await resolveAndPersistForUser(userId);
    } catch (_) {
      return legacyDbFileName;
    }
  }
}
