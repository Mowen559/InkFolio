import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_ingestor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('All-Domain Source Ingestion (P1-A)', () {
    late Directory tempDir;
    late Database db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_domain_ingest_');
      db = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'domain_ingest.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      ContributionRegistry.instance.providers.clearAllForTest();
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('1.1 识别小说书源数组、有声源与漫画源清单并归域写入统一仓库', () async {
      final novelList = [
        {
          'bookSourceName': '测试清风书屋',
          'bookSourceUrl': 'https://example.invalid/novel-a',
          'bookSourceGroup': '精品小说',
          'bookSourceType': 0,
        },
        {
          'bookSourceName': '测试有声听书',
          'bookSourceUrl': 'https://example.invalid/audio-book',
          'bookSourceType': 1,
        },
      ];
      final comicObj = {
        'domain': 'comic',
        'sources': [
          {
            'comicSourceName': '测试星云漫阁',
            'comicSourceUrl': 'https://example.invalid/comic-a',
          },
        ],
      };

      final importedNovelAndAudio = await UnifiedSourceIngestor.tryImportDomainJson(novelList);
      final importedComic = await UnifiedSourceIngestor.tryImportDomainJson(comicObj);

      expect(importedNovelAndAudio.length, 2);
      expect(importedNovelAndAudio[0].kind, 'book_source');
      expect(importedNovelAndAudio[0].effectiveDomain, UnifiedSourceDomain.novel);
      expect(importedNovelAndAudio[0].originType, UnifiedSourceDomain.originUserImported);
      expect(importedNovelAndAudio[0].roles, contains('novel-source'));

      expect(importedNovelAndAudio[1].kind, 'audiobook_source');
      expect(importedNovelAndAudio[1].effectiveDomain, UnifiedSourceDomain.audiobook);
      expect(importedNovelAndAudio[1].roles, contains('audiobook-source'));

      expect(importedComic.length, 1);
      expect(importedComic[0].kind, 'comic_source');
      expect(importedComic[0].effectiveDomain, UnifiedSourceDomain.comic);
      expect(importedComic[0].roles, contains('comic-source'));

      final novels = await DslResourceSourceStore.loadAll(domainFilter: UnifiedSourceDomain.novel);
      final audiobooks = await DslResourceSourceStore.loadAll(domainFilter: UnifiedSourceDomain.audiobook);
      final comics = await DslResourceSourceStore.loadAll(domainFilter: UnifiedSourceDomain.comic);
      expect(novels.map((e) => e.title), contains('测试清风书屋'));
      expect(audiobooks.map((e) => e.title), contains('测试有声听书'));
      expect(comics.map((e) => e.title), contains('测试星云漫阁'));
    });

    test('1.2 畸形源、纯小说正文 TXT 不误报且不入库失效规则', () async {
      final malformed = await UnifiedSourceIngestor.tryImportDomainJson({'bookSourceName': '缺URL条目'});
      expect(malformed, isEmpty);

      final novelTxtFile = File(p.join(tempDir.path, '大奉打更人.txt'));
      await novelTxtFile.writeAsString('第一章 牢狱之灾\n许七安幽幽醒来，发现自己身处大牢。\n第二章 案卷\n他仔细审视卷宗。');
      final bookJsonFile = File(p.join(tempDir.path, 'book_sources.json'));
      await bookJsonFile.writeAsString(jsonEncode([
        {'bookSourceName': '本地书源', 'bookSourceUrl': 'https://example.invalid/b1'},
      ]));

      final summary = await LocalResourceImportService.importPaths([novelTxtFile.path, bookJsonFile.path]);
      expect(summary.importedRules, 0);
      expect(summary.importedResources, 1);
      final allRules = await AppDatabase.instance.getAllRules();
      expect(allRules, isEmpty);
    });
  });
}
