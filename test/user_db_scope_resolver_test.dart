import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/auth/cloud_auth_vault_store.dart';
import 'package:deepcloud_mobile/core/database/user_db_scope_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('deepcloud_scope_test_');
    UserDbScopeResolver.instance.setMetaPathForTesting(p.join(tempDir.path, 'account_meta.json'));
    CloudAuthVaultStore.instance.setVaultPathForTesting(p.join(tempDir.path, 'auth_vault.json'));
  });

  tearDown(() {
    UserDbScopeResolver.instance.setMetaPathForTesting(null);
    CloudAuthVaultStore.instance.setVaultPathForTesting(null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('always-offline user stays on legacy db', () async {
    expect(await UserDbScopeResolver.instance.resolveAndPersistForUser(null), 'deepcloud_mobile.db');
    expect(await UserDbScopeResolver.instance.readLegacyOwnerUserId(), isNull);
  });

  test('first login claims legacy db, second user gets isolated db, logout gets guest db', () async {
    final resolver = UserDbScopeResolver.instance;

    // 首次登录 User A：无感认领存量库
    expect(await resolver.resolveAndPersistForUser('1001'), 'deepcloud_mobile.db');
    expect(await resolver.readLegacyOwnerUserId(), '1001');

    // 再次登录 User A：继续使用存量库
    expect(await resolver.resolveAndPersistForUser('1001'), 'deepcloud_mobile.db');

    // 切换登录 User B：完全隔离独立库
    expect(await resolver.resolveAndPersistForUser('2002'), 'deepcloud_u_2002.db');

    // 退出登录：进入访客隔离库，避免暴露 A 或 B 的本地数据
    expect(await resolver.resolveAndPersistForUser(null), 'deepcloud_guest.db');

    // 切回 User A：恢复存量库
    expect(await resolver.resolveAndPersistForUser('1001'), 'deepcloud_mobile.db');
  });

  test('sanitizes special characters in userId to block path traversal', () {
    expect(
      UserDbScopeResolver.resolveDbFileName(activeUserId: '../evil/id', legacyOwnerUserId: '1001'),
      'deepcloud_u____evil_id.db',
    );
  });

  test('resolveForStartup reads active user from auth vault', () async {
    await UserDbScopeResolver.instance.resolveAndPersistForUser('1001');
    await CloudAuthVaultStore.instance.writeEntries({
      'cloud_user_info': jsonEncode({'id': '2002', 'username': 'bob'}),
    });
    expect(await UserDbScopeResolver.instance.resolveForStartup(), 'deepcloud_u_2002.db');
  });
}
