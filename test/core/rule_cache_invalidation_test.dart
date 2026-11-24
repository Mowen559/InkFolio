import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('海阔规则快照 (SWR) 指纹感知与自动失效测试', () {
    late AppDatabase appDb;

    setUp(() async {
      appDb = AppDatabase.instance;
      await appDb.clearAllRuleCaches();
    });

    test('1. 验证规则指纹计算：规则代码或版本发生变更时，指纹必定改变', () {
      final ruleV1 = HikerRule(
        id: 'rule_test_1',
        title: '测试规则',
        url: 'hiker://empty',
        version: '1.0.0',
        findRule: 'js: setResult([{ title: "旧代码" }]);',
      );

      final fp1 = ruleV1.computeFingerprint();
      expect(fp1, isNotEmpty);

      // 仅修改代码内容
      final ruleV2 = HikerRule(
        id: 'rule_test_1',
        title: '测试规则',
        url: 'hiker://empty',
        version: '1.0.0',
        findRule: 'js: setResult([{ title: "新代码-增加电影分类" }]);',
      );
      final fp2 = ruleV2.computeFingerprint();
      expect(fp2, isNot(equals(fp1)));

      // 仅修改版本号
      final ruleV3 = HikerRule(
        id: 'rule_test_1',
        title: '测试规则',
        url: 'hiker://empty',
        version: '1.0.1',
        findRule: 'js: setResult([{ title: "旧代码" }]);',
      );
      final fp3 = ruleV3.computeFingerprint();
      expect(fp3, isNot(equals(fp1)));
    });

    test('2. 验证指纹一致时命中缓存，指纹发生变动时立即自动作废并抹除旧缓存', () async {
      final rule = HikerRule(
        id: 'rule_py_box',
        title: 'PY源盒子',
        url: 'hiker://empty',
        version: '1.0.0',
        findRule: 'js: var core = \$.require("core");',
      );
      final originalFp = rule.computeFingerprint();
      const cacheKey = 'rule_py_box_home';
      const sampleItems = '[{"title":"流浪地球2","url":"hiker://play/1"}]';

      // 写入带有当前指纹的快照
      await appDb.saveRuleCache(
        cacheKey,
        rule.title,
        sampleItems,
        fingerprint: originalFp,
      );

      // 相同指纹读取 -> 正常命中
      final hitRecord = await appDb.getRuleCache(
        cacheKey,
        expectedFingerprint: originalFp,
      );
      expect(hitRecord, isNotNull);
      expect(hitRecord!['items_json'], equals(sampleItems));

      // 规则发生修改，产生新指纹
      final updatedRule = HikerRule(
        id: 'rule_py_box',
        title: 'PY源盒子',
        url: 'hiker://empty',
        version: '1.0.1',
        findRule: 'js: var core = \$.require("core"); // 更新爬虫调度',
      );
      final newFp = updatedRule.computeFingerprint();

      // 传入新指纹期望 -> 自动判定失效并删除旧缓存
      final staleRecord = await appDb.getRuleCache(
        cacheKey,
        expectedFingerprint: newFp,
      );
      expect(staleRecord, isNull);

      // 再次检查数据库，旧缓存应已被物理删除
      final remaining = await appDb.getRuleCache(cacheKey);
      expect(remaining, isNull);
    });

    test('3. 验证 TTL 超时机制：超过最大保质期自动失效', () async {
      const cacheKey = 'rule_timeout_test';
      const sampleItems = '[{"title":"旧数据"}]';

      await appDb.saveRuleCache(
        cacheKey,
        '超时测试规则',
        sampleItems,
        fingerprint: 'fp_abc',
      );

      // 设置 maxAge 为 Duration.zero 模拟超时
      final record = await appDb.getRuleCache(
        cacheKey,
        maxAge: Duration.zero,
      );
      expect(record, isNull);

      // 确认已被自愈清理
      final remaining = await appDb.getRuleCache(cacheKey);
      expect(remaining, isNull);
    });

    test('4. 验证 clearRuleCache 能够根据 cacheKey、ruleTitle 或 ruleId 彻底清空关联缓存', () async {
      await appDb.saveRuleCache('rule_100_cate1', '我的规则', '[{}]');
      await appDb.saveRuleCache('rule_100_cate2', '我的规则', '[{}]');
      await appDb.saveRuleCache('rule_200_cate1', '其他规则', '[{}]');

      // 按 rule_100 前缀模糊清空
      await appDb.clearRuleCache('rule_100');

      expect(await appDb.getRuleCache('rule_100_cate1'), isNull);
      expect(await appDb.getRuleCache('rule_100_cate2'), isNull);
      expect(await appDb.getRuleCache('rule_200_cate1'), isNotNull);

      // 按 rule_title 彻底清空
      await appDb.clearRuleCache('其他规则');
      expect(await appDb.getRuleCache('rule_200_cate1'), isNull);
    });
  });
}
