import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_archive_export_service.dart';
import 'package:deepcloud_mobile/core/market/export/hiker_sqlite_backup_writer.dart';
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
    tempRoot = await Directory.systemTemp.createTemp('hiker_export_interop_');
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

  test('exports HikerView V8.81 (db53) compatible archive and round-trips cleanly in Flutter', () async {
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
    expect(defaultName, 'hikerV8.81_20261126.zip');

    final zipPath = p.join(tempRoot.path, defaultName);
    final exportRes = await HikerArchiveExportService.instance.exportToFile(
      zipPath,
      sandboxRootOverride: srcSandbox.path,
    );

    expect(exportRes.success, isTrue);
    expect(exportRes.ruleCount, 1);
    expect(exportRes.historyCount, 1);
    expect(exportRes.favoriteCount, 1);
    expect(exportRes.assetCount, 3);
    expect(exportRes.prefCount, 2);
    expect(exportRes.byteSize, greaterThan(0));

    // Verify outer archive entries conform to HikerView V8.81 spec
    final archive = ZipDecoder().decodeBytes(await File(zipPath).readAsBytes());
    final names = archive.files.map((f) => f.name).toSet();
    expect(
      names,
      containsAll([
        HikerSqliteBackupWriter.hikerDbFileName,
        'rules.zip',
        'data.zip',
        'libs.zip',
        'shared_prefs.zip',
        'rules.json',
        'user_data.json',
      ]),
    );

    // Verify hiker_53.db user_version & playerposhis ms encoding
    final dbEntry = archive.findFile(HikerSqliteBackupWriter.hikerDbFileName)!;
    final extractedDbFile = File(p.join(tempRoot.path, 'check_53.db'));
    await extractedDbFile.writeAsBytes(dbEntry.content as List<int>);
    final checkDb = await databaseFactoryFfi.openDatabase(
      extractedDbFile.path,
      options: OpenDatabaseOptions(readOnly: true),
    );
    try {
      final verRows = await checkDb.rawQuery('PRAGMA user_version');
      expect(verRows.first.values.first, 53);
      final posRows = await checkDb.query('playerposhis');
      expect(posRows.length, 1);
      expect(posRows.first['pos'], 420000);
    } finally {
      await checkDb.close();
    }

    // Verify shared_prefs.zip contents & exclusions
    final prefsEntry = archive.findFile('shared_prefs.zip')!;
    final prefsArchive = ZipDecoder().decodeBytes(prefsEntry.content as List<int>);
    final hikerJson = prefsArchive.findFile('hiker.json')!;
    final prefsMap = jsonDecode(utf8.decode(hikerJson.content as List<int>)) as Map<String, dynamic>;
    expect(prefsMap['Flutter互导测试源@token'], 'tok_abc');
    expect(prefsMap['global_pref'], 'enabled');
    expect(prefsMap.containsKey('sysUa'), isFalse);
    expect(prefsMap.containsKey('danmaku_match_cache_v1:ep8'), isFalse);

    // Strip DeepCloud JSON snapshots to prove pure HikerView V8.81 restore works identically
    final pureHikerArchive = Archive();
    for (final file in archive.files) {
      if (file.name == 'rules.json' || file.name == 'user_data.json') continue;
      pureHikerArchive.addFile(ArchiveFile(file.name, file.size, file.content));
    }
    final pureZipPath = p.join(tempRoot.path, 'hikerV8.81_pure.zip');
    await File(pureZipPath).writeAsBytes(ZipEncoder().encode(pureHikerArchive)!);

    // Switch to clean DB & sandbox and import the pure HikerView-format zip
    await appDb.close();
    appDb = await openFreshInMemoryDb();

    final importRes = await HikerArchiveImportService.instance.importFile(
      pureZipPath,
      sandboxRootOverride: dstSandbox.path,
    );
    expect(importRes.success, isTrue);
    expect(importRes.kind, HikerArchiveKind.hikerFullBackup);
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
    expect(await File(p.join(dstSandbox.path, 'rules', 'Flutter互导测试源', 'entry.js')).readAsString(), 'exports.v = 1;');
    expect(await File(p.join(dstSandbox.path, 'data', 'Flutter互导测试源', 'store.json')).readAsString(), '{"page":2}');
    expect(await File(p.join(dstSandbox.path, 'libs', 'util.js')).readAsString(), 'function u(){}');

    // Also verify importing the complete full bundle (with BOTH hiker_53.db and JSON snapshots)
    // does NOT double-count rules/history/favorites
    final fullDstSandbox = Directory(p.join(tempRoot.path, 'full_dst_sandbox'));
    await fullDstSandbox.create(recursive: true);
    await appDb.close();
    appDb = await openFreshInMemoryDb();

    final fullImportRes = await HikerArchiveImportService.instance.importFile(
      zipPath,
      sandboxRootOverride: fullDstSandbox.path,
    );
    expect(fullImportRes.success, isTrue);
    expect(fullImportRes.ruleCount, 1);
    expect(fullImportRes.historyCount, 1);
    expect(fullImportRes.favoriteCount, 1);
    expect(fullImportRes.varCount, 2);
  });

  test('imports real Electron-exported archive when HIKER_CROSS_END_ZIP is provided', () async {
    final externalZip = Platform.environment['HIKER_CROSS_END_ZIP'];
    if (externalZip == null || externalZip.isEmpty || !await File(externalZip).exists()) {
      return;
    }
    final res = await HikerArchiveImportService.instance.importFile(
      externalZip,
      sandboxRootOverride: dstSandbox.path,
    );
    expect(res.success, isTrue);
    expect(res.kind, HikerArchiveKind.hikerFullBackup);
    expect(res.ruleCount, 1);
    expect(res.historyCount, 1);
    expect(res.favoriteCount, 1);
    expect(res.varCount, 2);

    final rules = await AppDatabase.instance.getAllRules();
    expect(rules.first.title, '跨端真包互导源');
    final history = await AppDatabase.instance.getHistoryList();
    expect(history.first['series_title'], '跨端剧集');
    expect(history.first['episode_title'], '第05集');
    expect(history.first['progress'], 245);
    expect(await AppDatabase.instance.getVar('my:跨端真包互导源:ck'), 'v=99');
    expect(await File(p.join(dstSandbox.path, 'rules', '跨端真包互导源', 'r.js')).readAsString(), 'ok-r');
    expect(await File(p.join(dstSandbox.path, 'data', '跨端真包互导源', 'd.json')).readAsString(), '{"d":1}');
    expect(await File(p.join(dstSandbox.path, 'libs', 'l.js')).readAsString(), 'ok-l');

    final reExportPath = Platform.environment['HIKER_CROSS_END_REEXPORT_ZIP'];
    if (reExportPath != null && reExportPath.isNotEmpty) {
      final exp = await HikerArchiveExportService.instance.exportToFile(
        reExportPath,
        sandboxRootOverride: dstSandbox.path,
      );
      expect(exp.success, isTrue);
    }
  });
}
