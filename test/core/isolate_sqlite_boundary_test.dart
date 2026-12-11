import 'dart:io';
import 'dart:isolate';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    HybridCookieBridge.setWorkerIsolateModeForTesting(false);
    HybridCookieBridge.instance.clear();
    await AppDatabase.invalidateAndResetDatabase();
    AppDatabase.releasePrimaryIsolateForTesting();
  });

  test('主 Isolate 持有所有权时，子 Isolate 访问 AppDatabase 被立即拦截且不破坏主库句柄', () async {
    AppDatabase.claimPrimaryIsolate();
    AppDatabase.ensureFfiInitialized();
    final tempDir = await Directory.systemTemp.createTemp('dc_db_guard_');
    addTearDown(() => tempDir.delete(recursive: true));
    final dbPath = '${tempDir.path}${Platform.pathSeparator}guard.db';

    final mainDb = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('CREATE TABLE hk_storage (storage_key TEXT PRIMARY KEY, storage_value TEXT, update_time INTEGER)');
      },
    );
    AppDatabase.instance.setDatabaseForTesting(mainDb);

    final blocked = await Isolate.run(() async {
      try {
        await AppDatabase.instance.database;
        return 'allowed';
      } on StateError catch (e) {
        return 'blocked:${e.message}';
      }
    });
    expect(blocked, startsWith('blocked:'));

    await AppDatabase.instance.putVar('health_check', 'ok');
    expect(await AppDatabase.instance.getVar('health_check'), 'ok');
    await mainDb.close();
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  test('Worker Isolate 启用 Cookie 隔离后不触发 SQLite，由宿主统一落库', () async {
    AppDatabase.claimPrimaryIsolate();
    AppDatabase.ensureFfiInitialized();
    final mainDb = await openDatabase(
      inMemoryDatabasePath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('CREATE TABLE hk_storage (storage_key TEXT PRIMARY KEY, storage_value TEXT, update_time INTEGER)');
      },
    );
    AppDatabase.instance.setDatabaseForTesting(mainDb);

    final workerResult = await Isolate.run(() async {
      AppDatabase.markWorkerIsolate();
      HybridCookieBridge.enableWorkerIsolateMode();
      HybridCookieBridge.instance.saveCookie(
        'www.qkw1.com',
        'PHPSESSID=abc123; path=/',
        ruleTitle: '全看网',
      );
      HybridCookieBridge.instance.saveHostUa('www.qkw1.com', 'MockAgent/1.0');
      var dbBlocked = false;
      try {
        await AppDatabase.instance.putVar('illegal', '1');
      } on StateError {
        dbBlocked = true;
      }
      return (
        dbBlocked: dbBlocked,
        cookies: HybridCookieBridge.instance.snapshot,
        ua: HybridCookieBridge.instance.getBoundUaForHost('www.qkw1.com'),
      );
    });

    expect(workerResult.dbBlocked, isTrue);
    expect(workerResult.cookies['www.qkw1.com'], contains('PHPSESSID=abc123'));
    expect(workerResult.ua, 'MockAgent/1.0');
    expect(await AppDatabase.instance.getVar('www.qkw1.com@cookie'), isNull);

    HikerNetworkBridge.restoreCookies(workerResult.cookies, ruleTitle: '全看网');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(await AppDatabase.instance.getVar('www.qkw1.com@cookie'), contains('PHPSESSID=abc123'));
    expect(await AppDatabase.instance.getVar('全看网@cookie'), contains('PHPSESSID=abc123'));
    await mainDb.close();
    AppDatabase.instance.setDatabaseForTesting(null);
  });
}
