import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/rule_copy_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('规则重命名保留 ID / 另存为新规则重新生成 ID', () {
    late Directory tempDir;
    late Database testDb;

    const legacyId = 'rule_f52c75cf6108caed';
    const originalTitle = 'missav';
    const localTitle = '𝐌𝐢𝐬𝐬𝐀𝐕本地';

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_rule_copy_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'copy.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: legacyId,
          title: originalTitle,
          url: 'https://example.invalid/missav',
          findRule: 'js:// original',
          sourceJson: jsonEncode({
            'id': legacyId,
            'title': originalTitle,
            'find_rule': 'js:// original',
          }),
        ),
      );
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('修改已有规则标题只改 title，ID 保持不变', () async {
      final old = await AppDatabase.instance.getRuleById(legacyId);
      expect(old, isNotNull);
      final renamed = old!.copyWith(title: 'missav 重命名');
      await AppDatabase.instance.insertOrUpdateRule(renamed);

      final saved = await AppDatabase.instance.getRuleById(legacyId);
      expect(saved, isNotNull);
      expect(saved!.id, legacyId);
      expect(saved.title, 'missav 重命名');
      expect(saved.findRule, 'js:// original');
    });

    test('另存为新规则生成新 ID，历史哈希 ID 被占用时追加序号，原规则不变', () async {
      final source = (await AppDatabase.instance.getRuleById(legacyId))!;
      final copy = await RuleCopyService.saveAsNewCopy(
        source: source,
        newTitle: localTitle,
      );

      expect(copy.title, localTitle);
      expect(copy.id, '${HikerRule.generateStableId(localTitle)}_2');
      expect(copy.id, isNot(legacyId));
      final copyMap = jsonDecode(copy.sourceJson!) as Map<String, dynamic>;
      expect(copyMap['id'], copy.id);
      expect(copyMap['title'], localTitle);

      final original = await AppDatabase.instance.getRuleById(legacyId);
      expect(original, isNotNull);
      expect(original!.title, originalTitle);
      expect(original.findRule, 'js:// original');

      final storedCopy = await AppDatabase.instance.getRuleByTitle(localTitle);
      expect(storedCopy, isNotNull);
      expect(storedCopy!.id, copy.id);
    });

    test('副本名称建议自动避开同名并拒绝重复标题', () async {
      final first = await RuleCopyService.suggestCopyTitle(originalTitle);
      expect(first, 'missav (副本)');
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: HikerRule.generateStableId(first),
          title: first,
          url: 'https://example.invalid/copy1',
        ),
      );
      final second = await RuleCopyService.suggestCopyTitle(originalTitle);
      expect(second, 'missav (副本 2)');

      final source = (await AppDatabase.instance.getRuleById(legacyId))!;
      await expectLater(
        RuleCopyService.buildCopy(source: source, newTitle: originalTitle),
        throwsStateError,
      );
    });
  });
}
