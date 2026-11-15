import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('小程序标准硬性分组与分组管理（调整/新建/删除）专项功能测试套件 (规范 6.4 / 6.5)', () {
    late AppDatabase appDb;

    setUp(() async {
      AppDatabase.clearMemoryRuleCache();
      appDb = AppDatabase.instance;
      final db = await appDb.database;
      await db.delete('hk_rules');
      await db.delete('hk_storage');
    });

    test('1. 验证内置硬性标准分组定义完整且受保护', () {
      const expectedStandards = ['影视', '小说', '漫画', '听书', '工具', '默认'];
      for (final g in expectedStandards) {
        expect(
          AppDatabase.builtinStandardGroups.contains(g),
          isTrue,
          reason: '内置硬性标准分组必须包含「$g」',
        );
      }
    });

    test('2. 验证新建自定义分组与保留名称拦截校验', () async {
      // 1. 禁止创建空名称与系统保留词「全部」
      expect(await appDb.addCustomRuleGroup(''), isFalse);
      expect(await appDb.addCustomRuleGroup('全部'), isFalse);

      // 2. 禁止创建与内置硬性标准同名的分组
      expect(await appDb.addCustomRuleGroup('影视'), isFalse);
      expect(await appDb.addCustomRuleGroup('默认'), isFalse);

      // 3. 正常创建自定义分组
      final created1 = await appDb.addCustomRuleGroup('日漫精选');
      expect(created1, isTrue, reason: '应允许创建合规自定义分组');

      final created2 = await appDb.addCustomRuleGroup('工作学习');
      expect(created2, isTrue);

      // 4. 重复创建防护
      final duplicate = await appDb.addCustomRuleGroup('日漫精选');
      expect(duplicate, isFalse, reason: '重复创建已存在的分组应被拦截');

      // 5. 校验持久化读取
      final customList = await appDb.getCustomRuleGroups();
      expect(customList, containsAll(['日漫精选', '工作学习']));
    });

    test('3. 验证调整小程序规则所属分组与缓存同步', () async {
      final rule = HikerRule(
        id: 'rule_1001',
        title: '全看影视网',
        url: 'https://example.com/rule',
        group: '默认',
      );
      await appDb.insertOrUpdateRule(rule);

      // 验证初始分组为默认
      final loaded = await appDb.getRuleByTitle('全看影视网');
      expect(loaded?.group, '默认');

      // 调整分组为「影视」
      final updatedCount = await appDb.updateRuleGroup('rule_1001', '影视');
      expect(updatedCount, 1);

      // 验证数据库与缓存均已更新为「影视」
      final afterUpdate = await appDb.getRuleByTitle('全看影视网');
      expect(afterUpdate?.group, '影视');
    });

    test('4. 验证内置硬性标准分组禁止被删除', () async {
      for (final std in ['影视', '小说', '漫画', '听书', '工具', '默认']) {
        final result = await appDb.deleteCustomRuleGroup(std);
        expect(result, isFalse, reason: '系统硬性标准分组「$std」受保护，绝不可删除');
      }
    });

    test('5. 验证删除自定义分组时，关联小程序安全迁移至「默认」分组，绝不丢失数据', () async {
      await appDb.addCustomRuleGroup('临时收藏');

      // 录入两个属于「临时收藏」的小程序
      final rule1 = HikerRule(
        id: 'r_01',
        title: '漫画速递',
        url: 'https://example.com/comic',
        group: '临时收藏',
      );
      final rule2 = HikerRule(
        id: 'r_02',
        title: '小说天地',
        url: 'https://example.com/novel',
        group: '临时收藏',
      );
      await appDb.insertOrUpdateRule(rule1);
      await appDb.insertOrUpdateRule(rule2);

      // 确认入库成功
      expect((await appDb.getRuleByTitle('漫画速递'))?.group, '临时收藏');
      expect((await appDb.getRuleByTitle('小说天地'))?.group, '临时收藏');

      // 执行删除自定义分组
      final deleted = await appDb.deleteCustomRuleGroup('临时收藏');
      expect(deleted, isTrue);

      // 验证自定义分组列表中已移除该项
      final customList = await appDb.getCustomRuleGroups();
      expect(customList.contains('临时收藏'), isFalse);

      // 铁律验证：属于该分组的小程序必须安全且原子性地迁移至「默认」，规则数据完整无缺
      final afterDeleteRule1 = await appDb.getRuleByTitle('漫画速递');
      final afterDeleteRule2 = await appDb.getRuleByTitle('小说天地');
      expect(afterDeleteRule1, isNotNull, reason: '小程序数据不可被删除');
      expect(afterDeleteRule1?.group, '默认', reason: '小程序应自动回退到「默认」分组');
      expect(afterDeleteRule2, isNotNull);
      expect(afterDeleteRule2?.group, '默认');
    });

    test('6. 验证全量可用分组聚合体系（硬性标准置顶 + 自定义 + 小程序原有存量分组保留）', () async {
      // 1. 自定义分组
      await appDb.addCustomRuleGroup('我的精选');

      // 2. 模拟从外部口令导入的小程序自带分组「外部视听」
      final extRule = HikerRule(
        id: 'ext_99',
        title: '第三方视听源',
        url: 'https://example.com/ext',
        group: '外部视听',
      );
      await appDb.insertOrUpdateRule(extRule);

      final allGroups = await appDb.getAllRuleGroups();

      // 必须包含硬性标准分组
      for (final std in ['影视', '小说', '漫画', '听书', '工具']) {
        expect(allGroups.contains(std), isTrue);
      }
      // 必须包含用户自定义分组
      expect(allGroups.contains('我的精选'), isTrue);
      // 必须保留小程序原本自带的分组逻辑
      expect(allGroups.contains('外部视听'), isTrue);
      // '默认' 作为兜底
      expect(allGroups.contains('默认'), isTrue);

      // 顺序断言：前 5 位必须是标准分类
      expect(allGroups.sublist(0, 5), ['影视', '小说', '漫画', '听书', '工具']);
      // 兜底项为 '默认'
      expect(allGroups.last, '默认');
    });
  });
}
