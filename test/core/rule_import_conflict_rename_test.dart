import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('规则导入冲突改名与重新生成 ID', () {
    late Directory tempDir;
    late Database testDb;

    const originalId = 'rule_f52c75cf6108caed';
    const originalTitle = 'missav';
    const localTitle = '𝐌𝐢𝐬𝐬𝐀𝐕本地';

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_import_conflict_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'import_conflict.db'),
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
          id: originalId,
          title: originalTitle,
          author: 'original',
          version: '1',
          url: 'https://example.invalid/original',
          findRule: 'js:// original_rule',
          group: '✨',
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

    String localRuleJson({
      String title = localTitle,
      String id = originalId,
      String findRule = 'js:// local_rule',
    }) {
      return jsonEncode({
        'id': id,
        'title': title,
        'author': 'local',
        'version': '2',
        'url': 'https://example.invalid/local',
        'col_type': 'movie_3',
        'find_rule': findRule,
      });
    }

    test('同 ID 不同名：提示冲突并改名另存后生成新 ID，原 missav 不被覆盖', () async {
      RuleImportConflict? seen;
      final res = await RuleImportService.instance.parseAndImport(
        localRuleJson(),
        onImportConflict: (conflict) async {
          seen = conflict;
          return RuleImportConflictResolution.renameAsNew(conflict.suggestedTitle);
        },
      );

      expect(res.success, isTrue, reason: res.message);
      expect(res.cancelled, isFalse);
      expect(seen, isNotNull);
      expect(seen!.hasSameTitle, isFalse);
      expect(seen!.hasSameIdDifferentTitle, isTrue);
      expect(seen!.existingById?.title, originalTitle);
      expect(seen!.suggestedTitle, localTitle);

      final original = await AppDatabase.instance.getRuleById(originalId);
      expect(original, isNotNull);
      expect(original!.title, originalTitle);
      expect(original.findRule, 'js:// original_rule');
      expect(original.url, 'https://example.invalid/original');

      final imported = await AppDatabase.instance.getRuleByTitle(localTitle);
      expect(imported, isNotNull);
      expect(imported!.id, startsWith(HikerRule.generateStableId(localTitle)));
      expect(imported.id, isNot(originalId));
      expect(imported.findRule, 'js:// local_rule');
    });

    test('无交互回调（后台导入）遇到同 ID 不同名时自动重生成 ID，不覆盖原规则', () async {
      final res = await RuleImportService.instance.parseAndImport(localRuleJson());
      expect(res.success, isTrue, reason: res.message);

      final original = await AppDatabase.instance.getRuleById(originalId);
      expect(original?.title, originalTitle);
      expect(original?.findRule, 'js:// original_rule');

      final imported = await AppDatabase.instance.getRuleByTitle(localTitle);
      expect(imported, isNotNull);
      expect(imported!.id, startsWith(HikerRule.generateStableId(localTitle)));
      expect(imported.id, isNot(originalId));
      expect(imported.findRule, 'js:// local_rule');
    });

    test('同标题重名：可选择覆盖更新原规则并保留原 ID/标题', () async {
      final res = await RuleImportService.instance.parseAndImport(
        localRuleJson(
          title: originalTitle,
          id: HikerRule.generateStableId(originalTitle),
          findRule: 'js:// updated_original',
        ),
        onImportConflict: (conflict) async {
          expect(conflict.hasSameTitle, isTrue);
          return const RuleImportConflictResolution.overwriteExisting();
        },
      );
      expect(res.success, isTrue, reason: res.message);

      final original = await AppDatabase.instance.getRuleById(originalId);
      expect(original, isNotNull);
      expect(original!.title, originalTitle);
      expect(original.findRule, 'js:// updated_original');
      expect(await AppDatabase.instance.getRuleByTitle(localTitle), isNull);
    });

    test('冲突弹窗取消导入后数据库保持不变', () async {
      final res = await RuleImportService.instance.parseAndImport(
        localRuleJson(),
        onImportConflict: (conflict) async =>
            const RuleImportConflictResolution.cancel(),
      );
      expect(res.success, isFalse);
      expect(res.cancelled, isTrue);
      expect((await AppDatabase.instance.getRuleById(originalId))?.findRule,
          'js:// original_rule');
      expect(await AppDatabase.instance.getRuleByTitle(localTitle), isNull);
    });

    test('改名后名称仍冲突时拒绝保存，不误删已有规则', () async {
      final res = await RuleImportService.instance.parseAndImport(
        localRuleJson(),
        onImportConflict: (conflict) async =>
            const RuleImportConflictResolution.renameAsNew(originalTitle),
      );
      expect(res.success, isFalse);
      expect(res.message, contains('已存在'));
      expect((await AppDatabase.instance.getRuleById(originalId))?.title,
          originalTitle);
    });
  });
}
