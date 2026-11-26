import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/module_loader/module_resolver_api_script.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_extract_utils.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_import_service.dart';
import 'package:deepcloud_mobile/core/market/import/hiker_archive_models.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

List<int> _encodeZip(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    archive.addFile(ArchiveFile(e.key, e.value.length, e.value));
  }
  return ZipEncoder().encode(archive)!;
}

void main() {
  late Directory tempRoot;
  late Directory sandboxDir;
  late Database appDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('hiker_archive_test_');
    sandboxDir = Directory(p.join(tempRoot.path, 'sandbox'));
    await sandboxDir.create(recursive: true);

    appDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: DatabaseSchemaMigrator.createDB,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(appDb);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await appDb.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('imports HikerView single mini-program package (.hkzip) with libs/data/require', () async {
    final ruleJson = jsonEncode({
      'title': '测试小程序包',
      'author': 'Tester',
      'version': 3,
      'url': 'hiker://empty',
      'col_type': 'movie_3',
      'find_rule': 'js:\nsetResult([]);',
      'group': '影音',
    });
    final libsZip = _encodeZip({'helper.js': utf8.encode('function hi(){return 1;}')});
    final dataZip = _encodeZip({'config.json': utf8.encode('{"theme":"dark"}')});
    final data2Zip = _encodeZip({'extra.txt': utf8.encode('extra-data')});

    final pkgZip = _encodeZip({
      'rule.json': utf8.encode(ruleJson),
      'require.json': utf8.encode('[{"url":"https://example.com/helper.js"}]'),
      'libs.zip': libsZip,
      'data.zip': dataZip,
      'data2.zip': data2Zip,
    });

    final pkgFile = File(p.join(tempRoot.path, '测试小程序包.hk小程序.zip'));
    await pkgFile.writeAsBytes(pkgZip);

    final res = await HikerArchiveImportService.instance.importFile(
      pkgFile.path,
      sandboxRootOverride: sandboxDir.path,
    );

    expect(res.success, isTrue);
    expect(res.kind, HikerArchiveKind.hkZipPackage);
    expect(res.ruleCount, 1);
    expect(res.importedRules.first.title, '测试小程序包');
    expect(await File(p.join(sandboxDir.path, 'libs', 'helper.js')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'data', '测试小程序包', 'config.json')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'rules', '测试小程序包', 'config.json')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'rules', '测试小程序包', 'require.json')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'data2', '测试小程序包', 'extra.txt')).exists(), isTrue);
  });

  test('imports HikerView collection package (.hkpkg) containing nested .hkzip and .hiker', () async {
    final innerPkg = _encodeZip({
      'rule.json': utf8.encode(jsonEncode({
        'title': '合集子包A',
        'version': 1,
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([]);',
      })),
      'libs.zip': _encodeZip({'a.js': utf8.encode('var a=1;')}),
    });
    final ruleBJson = jsonEncode({
      'title': '合集规则B',
      'version': 2,
      'url': 'https://example.com/b',
      'find_rule': 'js:setResult([]);',
    });
    final hikerCommand =
        '海阔视界规则分享，当前分享的是：小程序￥home_rule_v2￥base64://@合集规则B@${base64Encode(utf8.encode(ruleBJson))}';

    final collectionZip = _encodeZip({
      '合集子包A.hkzip': innerPkg,
      '合集规则B.hiker': utf8.encode(hikerCommand),
    });
    final pkgFile = File(p.join(tempRoot.path, '我的精选.hkpkg'));
    await pkgFile.writeAsBytes(collectionZip);

    final res = await HikerArchiveImportService.instance.importFile(
      pkgFile.path,
      sandboxRootOverride: sandboxDir.path,
    );

    expect(res.success, isTrue);
    expect(res.kind, HikerArchiveKind.hkCollectionPackage);
    expect(res.ruleCount, 2);
    expect(res.importedRules.map((r) => r.title), containsAll(['合集子包A', '合集规则B']));
    expect(await File(p.join(sandboxDir.path, 'libs', 'a.js')).exists(), isTrue);
  });

  test('imports full HikerView backup zip (hikerV*.zip) with SQLite, rules.zip, data.zip, shared_prefs.zip', () async {
    final hikerDbPath = p.join(tempRoot.path, 'hiker_54.db');
    final srcDb = await databaseFactoryFfi.openDatabase(
      hikerDbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE articlelistrule (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT, author TEXT, version INTEGER, url TEXT,
              col_type TEXT, find_rule TEXT, search_url TEXT, searchfind TEXT,
              detail_find_rule TEXT, prerule TEXT, pages TEXT, group_lpcolumn TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE playerposhis (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              playurl TEXT, pos INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE viewhistory (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              title TEXT, url TEXT, videourl TEXT, picurl TEXT,
              group_lpcolumn TEXT, lastclick TEXT, type TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE viewcollection (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              mtitle TEXT, mititle TEXT, curl TEXT, videourl TEXT,
              picurl TEXT, group_lpcolumn TEXT
            )
          ''');
          await db.insert('articlelistrule', {
            'title': '备份测试源',
            'author': 'HikerUser',
            'version': 5,
            'url': 'https://example.com/list',
            'col_type': 'movie_3',
            'find_rule': 'js:setResult([]);',
            'group_lpcolumn': '影视',
          });
          await db.insert('playerposhis', {
            'playurl': 'https://cdn.example.com/ep1.m3u8',
            'pos': 185000, // 185s in ms
          });
          await db.insert('viewhistory', {
            'title': '三体',
            'url': 'https://example.com/vod/1',
            'videourl': 'https://cdn.example.com/ep1.m3u8',
            'picurl': 'https://example.com/cover.jpg',
            'group_lpcolumn': '备份测试源',
            'lastclick': '第01集',
            'type': '二级列表',
          });
          await db.insert('viewcollection', {
            'mtitle': '流浪地球',
            'curl': 'https://example.com/vod/2',
            'picurl': 'https://example.com/cover2.jpg',
            'group_lpcolumn': '备份测试源',
          });
        },
      ),
    );
    await srcDb.close();

    final rulesZip = _encodeZip({'common.js': utf8.encode('exports.ok = true;')});
    final dataZip = _encodeZip({'备份测试源/state.json': utf8.encode('{"v":1}')});
    final sharedPrefsZip = _encodeZip({
      'hiker_custom.json': utf8.encode('{"myRule@token":"abc123","sysUa":"ignored"}'),
      'legacy.xml': utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?><map><string name="foo@bar">hello</string><int name="count" value="7"/></map>',
      ),
    });

    final backupZip = _encodeZip({
      'hiker_54.db': await File(hikerDbPath).readAsBytes(),
      'rules.zip': rulesZip,
      'data.zip': dataZip,
      'shared_prefs.zip': sharedPrefsZip,
    });
    final backupFile = File(p.join(tempRoot.path, 'hikerV8.5.zip'));
    await backupFile.writeAsBytes(backupZip);

    final res = await HikerArchiveImportService.instance.importFile(
      backupFile.path,
      sandboxRootOverride: sandboxDir.path,
    );

    expect(res.success, isTrue);
    expect(res.kind, HikerArchiveKind.hikerFullBackup);
    expect(res.ruleCount, 1);
    expect(res.historyCount, 1);
    expect(res.favoriteCount, 1);
    expect(res.varCount, 3);

    final rules = await AppDatabase.instance.getAllRules();
    expect(rules.any((r) => r.title == '备份测试源' && r.group == '影视'), isTrue);

    final history = await AppDatabase.instance.getHistoryList();
    expect(history.length, 1);
    expect(history.first['series_title'], '三体');
    expect(history.first['episode_title'], '第01集');
    expect(history.first['progress'], 185);

    final favs = await AppDatabase.instance.getAllFavorites();
    expect(favs.length, 1);
    expect(favs.first['title'], '流浪地球');

    expect(await File(p.join(sandboxDir.path, 'rules', 'common.js')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'data', '备份测试源', 'state.json')).exists(), isTrue);
    expect(await AppDatabase.instance.getVar('my:myRule:token'), 'abc123');
    expect(await AppDatabase.instance.getVar('my:foo:bar'), 'hello');
    expect(await AppDatabase.instance.getVar('count'), '7');
    expect(await AppDatabase.instance.getVar('sysUa'), isNull);
  });

  test('rejects malicious Zip-Slip path traversal archives safely', () async {
    final evilZip = _encodeZip({
      '../../escape.txt': utf8.encode('pwned'),
    });
    final evilFile = File(p.join(tempRoot.path, 'evil.hkzip'));
    await evilFile.writeAsBytes(evilZip);

    final res = await HikerArchiveImportService.instance.importFile(
      evilFile.path,
      sandboxRootOverride: sandboxDir.path,
    );
    expect(res.success, isFalse);
    expect(res.message, contains('Zip-Slip'));
    expect(
      () => HikerArchiveExtractUtils.validateArchiveEntryPath('../secret.txt'),
      throwsFormatException,
    );
  });

  test('handles Android/UNIX directory entries, GBK filenames, wrapped data.zip and require.json mapping', () async {
    const depUrl = 'https://example.com/lib/my_helper.js';
    final depMd5 = md5.convert(utf8.encode(depUrl)).toString();

    // Manually build a ZIP containing a directory entry whose isFile defaults to true (trailing '/')
    final archive = Archive();
    final dirEntry = ArchiveFile('rules/dzHouse/', 0, const <int>[]);
    archive.addFile(dirEntry);
    archive.addFile(ArchiveFile('rules/dzHouse/cfg.js', 9, utf8.encode('var x=1;')));
    // GBK-encoded Latin-1 mojibake filename
    final gbkBytes = gbk.encode('测试中文目录/说明.txt');
    final gbkLatin1Name = String.fromCharCodes(gbkBytes);
    archive.addFile(ArchiveFile(gbkLatin1Name, 2, utf8.encode('ok')));
    await HikerArchiveExtractUtils.extractZipBytesToDir(
      ZipEncoder().encode(archive)!,
      p.join(tempRoot.path, 'unix_dir_test'),
    );
    expect(
      await File(p.join(tempRoot.path, 'unix_dir_test', 'rules', 'dzHouse', 'cfg.js')).exists(),
      isTrue,
    );
    expect(
      await File(p.join(tempRoot.path, 'unix_dir_test', '测试中文目录', '说明.txt')).exists(),
      isTrue,
    );

    // Build an original .hk小程序.zip where data.zip already wraps <ruleTitle>/ and libs.zip uses md5 name
    final pkgZip = _encodeZip({
      'rule.json': utf8.encode(jsonEncode({
        'title': '原版小程序',
        'version': 1,
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([]);',
      })),
      'require.json': utf8.encode(jsonEncode([
        {'url': depUrl, 'file': '/storage/emulated/0/HikerView/rules/libs/$depMd5.js'},
      ])),
      'libs.zip': _encodeZip({'$depMd5.js': utf8.encode('exports.ok = 42;')}),
      'data.zip': _encodeZip({'原版小程序/inner.json': utf8.encode('{"a":1}')}),
    });
    final pkgFile = File(p.join(tempRoot.path, '原版小程序.hk小程序.zip'));
    await pkgFile.writeAsBytes(pkgZip);

    final res = await HikerArchiveImportService.instance.importFile(
      pkgFile.path,
      sandboxRootOverride: sandboxDir.path,
    );
    expect(res.success, isTrue);
    expect(await File(p.join(sandboxDir.path, 'libs', '$depMd5.js')).exists(), isTrue);
    expect(await File(p.join(sandboxDir.path, 'libs', 'require_map.json')).exists(), isTrue);
    // Double-nesting prevented: data/原版小程序/inner.json instead of data/原版小程序/原版小程序/inner.json
    expect(await File(p.join(sandboxDir.path, 'data', '原版小程序', 'inner.json')).exists(), isTrue);
    expect(
      await File(p.join(sandboxDir.path, 'data', '原版小程序', '原版小程序', 'inner.json')).exists(),
      isFalse,
    );
    expect(ModuleResolverApiScript.build(), contains('_tryLoadOfflineLib'));
  });

  test('patches WAL header bytes on backup DB and batch-imports real hiker_54.db quickly', () async {
    final walDbPath = p.join(tempRoot.path, 'wal_backup.db');
    final db = await databaseFactoryFfi.openDatabase(
      walDbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('CREATE TABLE articlelistrule (id INTEGER PRIMARY KEY, title TEXT, url TEXT, find_rule TEXT)');
          await db.insert('articlelistrule', {'title': 'WAL规则', 'url': 'hiker://empty', 'find_rule': 'js:setResult([]);'});
        },
      ),
    );
    await db.close();
    final dbBytes = await File(walDbPath).readAsBytes();
    dbBytes[18] = 2;
    dbBytes[19] = 2;
    await File(walDbPath).writeAsBytes(dbBytes, flush: true);

    final walRes = await HikerArchiveImportService.instance.importFile(
      walDbPath,
      sandboxRootOverride: sandboxDir.path,
    );
    expect(walRes.success, isTrue);
    expect(walRes.importedRules.any((r) => r.title == 'WAL规则'), isTrue);

    final realFixture = File(p.join(Directory.current.parent.path, 'backend', 'engine-service', 'hikerV8.66(1)', 'hiker_54.db')).absolute;
    if (realFixture.existsSync()) {
      final sw = Stopwatch()..start();
      final res = await HikerArchiveImportService.instance.importFile(
        realFixture.path,
        sandboxRootOverride: sandboxDir.path,
      );
      sw.stop();
      expect(res.success, isTrue);
      expect(res.ruleCount, greaterThanOrEqualTo(400));
      expect(sw.elapsedMilliseconds, lessThan(10000));
    }
  });
}
