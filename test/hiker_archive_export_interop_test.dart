import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_archive_export_service.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_import_service.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempRoot;
  late Directory srcSandbox;
  late Directory dstSandbox;
  late Database appDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openFreshInMemoryDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: DatabaseSchemaMigrator.createDB,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    return db;
  }

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('dc_export_interop_');
    srcSandbox = Directory(p.join(tempRoot.path, 'src_sandbox'));
    dstSandbox = Directory(p.join(tempRoot.path, 'dst_sandbox'));
    await srcSandbox.create(recursive: true);
    await dstSandbox.create(recursive: true);
    appDb = await openFreshInMemoryDb();
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('exports proprietary .dcbackup incompatible with HikerView and restores losslessly in Flutter', () async {
    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule(
        id: HikerRule.generateStableId('Flutter互导测试源'),
        title: 'Flutter互导测试源',
        author: 'MobileDev',
        version: '7',
        url: 'https://example.com/mobile',
        colType: 'movie_3',
        findRule: 'js:setResult([]);',
        searchUrl: 'https://example.com/s?q=**',
        searchFind: 'js:setResult([]);',
        detailFindRule: 'js:setResult([]);',
        preRule: 'var mobileReady = true;',
        group: '影视',
      ),
    );
    await AppDatabase.instance.recordHistory(
      ruleTitle: 'Flutter互导测试源',
      seriesTitle: '灵笼',
      episodeTitle: '第08集',
      detailUrl: 'https://example.com/vod/88',
      videoUrl: 'https://cdn.example.com/ep8.m3u8',
      picUrl: 'https://example.com/linglong.jpg',
      progress: 420,
      duration: 1500,
    );
    await AppDatabase.instance.addFavorite(
      id: HikerRule.generateStableId('fav_linglong'),
      ruleTitle: 'Flutter互导测试源',
      title: '灵笼收藏',
      detailUrl: 'https://example.com/vod/88',
      picUrl: 'https://example.com/linglong.jpg',
    );
    await AppDatabase.instance.putVar('my:Flutter互导测试源:token', 'tok_abc');
    await AppDatabase.instance.putVar('global_pref', 'enabled');
    await AppDatabase.instance.putVar('hiker_bigtext:notes_1', 'hello bigtext');
    await AppDatabase.instance.putVar('sysUa', 'should-not-export');
    await AppDatabase.instance.putVar('danmaku_match_cache_v1:ep8', 'ephemeral');

    File(p.join(srcSandbox.path, 'rules', 'Flutter互导测试源', 'entry.js'))
      ..createSync(recursive: true)
      ..writeAsStringSync('exports.v = 1;');
    File(p.join(srcSandbox.path, 'data', 'Flutter互导测试源', 'store.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"page":2}');
    File(p.join(srcSandbox.path, 'libs', 'util.js'))
      ..createSync(recursive: true)
      ..writeAsStringSync('function u(){}');

    final defaultName = HikerArchiveExportService.buildDefaultBackupFileName(DateTime(2026, 11, 26));
    expect(defaultName, 'deepcloud_backup_20261126.dcbackup');

    final dcBackupPath = p.join(tempRoot.path, defaultName);
    final exportRes = await HikerArchiveExportService.instance.exportToFile(
      dcBackupPath,
      sandboxRootOverride: srcSandbox.path,
    );

    expect(exportRes.success, isTrue);
    expect(exportRes.format, HikerArchiveExportService.deepCloudBackupFormat);
    expect(exportRes.ruleCount, 1);
    expect(exportRes.historyCount, 1);
    expect(exportRes.favoriteCount, 1);
    expect(exportRes.assetCount, 3);
    expect(exportRes.prefCount, 2);
    expect(exportRes.byteSize, greaterThan(0));

    // Verify proprietary .dcbackup layout and strict incompatibility with HikerView restore
    final archive = ZipDecoder().decodeBytes(await File(dcBackupPath).readAsBytes());
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, containsAll(['deepcloud_manifest.json', 'payload.dcsnap']));
    expect(names.any((n) => n.startsWith('dc_vfs/rules/')), isTrue);
    expect(names.any((n) => n.startsWith('dc_vfs/data/')), isTrue);
    expect(names.any((n) => n.startsWith('dc_vfs/libs/')), isTrue);

    // Must NEVER expose HikerView DB / nested zip / plaintext rule files
    for (final forbidden in const [
      'hiker.db',
      'hiker_53.db',
      'hiker_54.db',
      'rules.zip',
      'data.zip',
      'libs.zip',
      'shared_prefs.zip',
      'rules.json',
      'user_data.json',
      'rule.json',
    ]) {
      expect(names.contains(forbidden), isFalse, reason: '不应该包含原版海阔可恢复条目: $forbidden');
    }
    expect(names.any((n) => n.endsWith('.db') || n.endsWith('.hiker')), isFalse);

    final manifest = jsonDecode(
      utf8.decode(archive.findFile('deepcloud_manifest.json')!.content as List<int>),
    ) as Map<String, dynamic>;
    expect(manifest['format'], 'deepcloud-full-backup-v2');
    expect(manifest['hikerCompatibleRestore'], isFalse);

    final snapBytes = archive.findFile('payload.dcsnap')!.content as List<int>;
    expect(utf8.decode(snapBytes.sublist(0, 8)), 'DCBKV201');

    // Restore .dcbackup into a fresh DB & sandbox
    await appDb.close();
    appDb = await openFreshInMemoryDb();

    final importRes = await HikerArchiveImportService.instance.importFile(
      dcBackupPath,
      sandboxRootOverride: dstSandbox.path,
    );
    expect(importRes.success, isTrue);
    expect(importRes.kind, HikerArchiveKind.deepcloudFullBackup);
    expect(importRes.ruleCount, 1);
    expect(importRes.historyCount, 1);
    expect(importRes.favoriteCount, 1);
    expect(importRes.varCount, 2);

    final restoredRules = await AppDatabase.instance.getAllRules();
    expect(restoredRules.first.title, 'Flutter互导测试源');
    expect(restoredRules.first.group, '影视');

    final restoredHistory = await AppDatabase.instance.getHistoryList();
    expect(restoredHistory.first['series_title'], '灵笼');
    expect(restoredHistory.first['episode_title'], '第08集');
    expect(restoredHistory.first['progress'], 420);

    final restoredFavs = await AppDatabase.instance.getAllFavorites();
    expect(restoredFavs.first['title'], '灵笼收藏');

    expect(await AppDatabase.instance.getVar('my:Flutter互导测试源:token'), 'tok_abc');
    expect(await AppDatabase.instance.getVar('global_pref'), 'enabled');
    expect(await AppDatabase.instance.getVar('hiker_bigtext:notes_1'), 'hello bigtext');
    expect(await File(p.join(dstSandbox.path, 'rules', 'Flutter互导测试源', 'entry.js')).readAsString(), 'exports.v = 1;');
    expect(await File(p.join(dstSandbox.path, 'data', 'Flutter互导测试源', 'store.json')).readAsString(), '{"page":2}');
    expect(await File(p.join(dstSandbox.path, 'libs', 'util.js')).readAsString(), 'function u(){}');
  });

  test('imports real Electron-exported .dcbackup when HIKER_CROSS_END_ZIP is provided', () async {
    final externalBackup = Platform.environment['HIKER_CROSS_END_ZIP'];
    if (externalBackup == null || externalBackup.isEmpty || !await File(externalBackup).exists()) {
      return;
    }
    final res = await HikerArchiveImportService.instance.importFile(
      externalBackup,
      sandboxRootOverride: dstSandbox.path,
    );
    expect(res.success, isTrue);
    expect(res.kind, HikerArchiveKind.deepcloudFullBackup);
    expect(res.ruleCount, 1);
  });
}
