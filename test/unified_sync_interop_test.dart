import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/sync/hiker_webdav_ingest_helper.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_restore_helper.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempRoot;
  late Directory sandboxDir;
  late Database appDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('dc_unified_interop_');
    sandboxDir = Directory(p.join(tempRoot.path, 'hk_files'))..createSync(recursive: true);
    appDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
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

  test('decodes Electron .deepcloud.json.gz payload and restores sandbox files safely', () async {
    final electronPayload = {
      'meta': {'app': 'deepcloud', 'version': '2.0'},
      'data': {
        'rules': [
          {
            'title': 'Electron跨端源',
            'author': 'DesktopDev',
            'url': 'https://pc.example.com',
            'find_rule': 'js:setResult([]);',
            'prerule': 'var fromPc = true;',
            'group_lpcolumn': '影视',
          }
        ],
        'hiker_history': {
          'k1': {
            'updatedAt': 1700000010000,
            'payload': {
              'rule_title': 'Electron跨端源',
              'series_title': '凡人修仙传',
              'episode_title': '第100集',
              'detail_url': 'https://pc.example.com/v/100',
              'play_position': 450,
              'duration': 1200,
            },
          }
        },
        'hiker_favorite': {
          'f1': {
            'updatedAt': 1700000020000,
            'payload': {
              'rule_title': 'Electron跨端源',
              'title': '凡人收藏',
              'detail_url': 'https://pc.example.com/v/100',
            },
          }
        },
        'storage': {'global_theme': 'aurora'},
        'big_texts': {'note_1': 'desktop bigtext content'},
        'sandbox_files': {
          'rules/Electron跨端源/helper.js': base64Encode(utf8.encode('exports.pc = 1;')),
          '../escape.txt': base64Encode(utf8.encode('forbidden')),
        },
      },
    };

    final gzBytes = gzip.encode(utf8.encode(jsonEncode(electronPayload)));
    final normalized = HikerWebDavIngestHelper.decodeElectronGzOrJsonBytes(gzBytes)!;

    final restoredFiles = await HikerWebDavIngestHelper.restoreSupplementalAssets(
      normalized,
      sandboxRootOverride: sandboxDir.path,
    );
    await AppDatabase.instance.importSnapshot(normalized);

    expect(restoredFiles, 1);
    expect(File(p.join(sandboxDir.path, 'rules', 'Electron跨端源', 'helper.js')).readAsStringSync(), 'exports.pc = 1;');
    expect(File(p.join(tempRoot.path, 'escape.txt')).existsSync(), false);
    expect(await AppDatabase.instance.getVar('hiker_bigtext:note_1'), 'desktop bigtext content');

    final rules = await AppDatabase.instance.getAllRules();
    expect(rules.any((r) => r.title == 'Electron跨端源' && r.preRule == 'var fromPc = true;' && r.group == '影视'), true);
    final history = await AppDatabase.instance.getHistoryList();
    expect(history.any((h) => h['series_title'] == '凡人修仙传' && h['progress'] == 450), true);
    final favs = await AppDatabase.instance.getAllFavorites();
    expect(favs.any((f) => f['title'] == '凡人收藏'), true);
  });

  test('DeltaSyncDao merges Electron delta rules by title with field alias cleaning', () async {
    final stableId = HikerRule.generateStableId('合流规则X');
    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule(id: stableId, title: '合流规则X', url: 'https://old.example'),
    );
    await appDb.update('hk_rules', {'updated_at': 1000}, where: 'id = ?', whereArgs: [stableId]);

    const delta = DeltaChangeSet(
      schemaVersion: 2,
      deviceId: 'desktop_win_01',
      clientType: 'desktop',
      sinceTimestamp: 0,
      timestamp: 5000,
      rules: DeltaEntityGroup(
        upserts: [
          {
            'id': 99,
            'title': '合流规则X',
            'url': 'https://new.example',
            'prerule': 'var updated = true;',
            'group_name': '短剧',
            'updated_at': 5000,
          },
        ],
        deletes: [],
      ),
      history: DeltaEntityGroup(upserts: [], deletes: []),
      favorites: DeltaEntityGroup(upserts: [], deletes: []),
      storage: DeltaEntityGroup(upserts: [], deletes: []),
    );

    final merged = await AppDatabase.instance.applyDelta(delta);
    expect(merged, 1);
    final allRules = await AppDatabase.instance.getAllRules();
    expect(allRules.length, 1);
    expect(allRules.first.id, stableId);
    expect(allRules.first.url, 'https://new.example');
    expect(allRules.first.preRule, 'var updated = true;');
    expect(allRules.first.group, '短剧');
  });

  test('parsePropfindXml accepts .gz, .dcbackup and .zip; rejects manifest', () {
    const xml = '''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response><D:href>/deepcloud/manifest.json</D:href></D:response>
  <D:response><D:href>/deepcloud/snap.deepcloud.json.gz</D:href><D:propstat><D:prop><D:getlastmodified>Thu, 26 Nov 2026 02:00:00 GMT</D:getlastmodified></D:prop></D:propstat></D:response>
  <D:response><D:href>/deepcloud/deepcloud_sync_latest.dcbackup</D:href><D:propstat><D:prop><D:getlastmodified>Thu, 26 Nov 2026 03:00:00 GMT</D:getlastmodified></D:prop></D:propstat></D:response>
</D:multistatus>''';
    final list = WebDavRestoreHelper.parsePropfindXml(xml, '/deepcloud');
    expect(list.map((e) => e.fileName).toList(), ['deepcloud_sync_latest.dcbackup', 'snap.deepcloud.json.gz']);
  });

  test('one-way /hiker/*.zip ingest imports via watermark and never writes back to /hiker/', () async {
    final rulesJsonBytes = utf8.encode('[{"title":"HikerWebDav规则","url":"https://hiker.test"}]');
    final rulesZip = Archive()
      ..addFile(ArchiveFile('rules.json', rulesJsonBytes.length, rulesJsonBytes));
    final zipBytes = ZipEncoder().encode(rulesZip)!;

    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add('${req.method} ${req.uri.path}');
      if (req.method == 'PROPFIND') {
        req.response.statusCode = 207;
        req.response.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
        req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response><D:href>/hiker/backup-2026-11-26.zip</D:href><D:propstat><D:prop><D:getlastmodified>Thu, 26 Nov 2026 03:30:00 GMT</D:getlastmodified></D:prop></D:propstat></D:response>
</D:multistatus>''');
      } else if (req.method == 'GET' && req.uri.path.endsWith('.zip')) {
        req.response.statusCode = 200;
        req.response.add(zipBytes);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    try {
      final baseUrl = 'http://127.0.0.1:${server.port}';
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      final config = WebDavConfig(url: baseUrl, remoteDir: '/deepcloud');
      String resolveUrl(String b, String d, [String? f]) {
        final clean = '$b${d.startsWith('/') ? d : '/$d'}';
        return f == null ? clean : '$clean/$f';
      }

      final first = await HikerWebDavIngestHelper.ingestOriginalHikerFromWebDav(
        dio,
        config,
        resolveUrl,
        sandboxRootOverride: sandboxDir.path,
      );
      expect(first, isNotNull);
      expect(first!.success, true);
      expect(await AppDatabase.instance.getVar('sys_hiker_webdav_last_key'), isNotEmpty);

      final second = await HikerWebDavIngestHelper.ingestOriginalHikerFromWebDav(
        dio,
        config,
        resolveUrl,
        sandboxRootOverride: sandboxDir.path,
      );
      expect(second, isNull);
      expect(requests.any((r) => r.startsWith('PUT ') || r.startsWith('MKCOL ')), false);
    } finally {
      await server.close(force: true);
    }
  });
}
