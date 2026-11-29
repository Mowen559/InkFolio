import 'dart:ui' show AppExitResponse;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/cache/rule_page_cache_lifecycle.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() {
    RulePageCacheLifecycle.resetForTesting();
  });

  group('RulePageCacheLifecycle 小程序页面缓存自动清理与瞬态守卫回归测试', () {
    test('1. isTransientSnapshot 精准拦截加载进度与搜索中间态，放行正常列表快照', () {
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(title: '搜索：默认', colType: ArticleColType.textCenter1),
          RuleItem(title: '加载第1页中，进度：8/10', colType: ArticleColType.textCenter1),
        ]),
        isTrue,
      );
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(title: '正在加载...', colType: ArticleColType.textCenter1),
        ]),
        isTrue,
      );
      expect(
        RulePageCacheLifecycle.isTransientSnapshot([
          RuleItem(title: '热门电影', url: 'https://example.com/1', colType: ArticleColType.movie3),
          RuleItem(title: '最新剧集', url: 'https://example.com/2', colType: ArticleColType.movie3),
        ]),
        isFalse,
      );
    });

    test('2. 冷启动与退出清理仅清空 hk_rule_cache，绝不误删登录凭据与已导入规则', () async {
      await AppDatabase.instance.putVar('cloud_token', 'keep_me_safe');
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'rule_keep_1', title: '保留规则', url: 'https://example.com'),
      );
      await AppDatabase.instance.saveRuleCache('rule_keep_1_', '保留规则', '[{"title":"旧快照"}]');
      await AppDatabase.instance.saveRuleCache('comic:rule-loydgik_', '云盘君.简', '[{"title":"加载第1页中，进度：8/10"}]');
      expect(await AppDatabase.instance.getRuleCacheCount(), greaterThanOrEqualTo(2));

      await RulePageCacheLifecycle.purgeOnAppStart();

      expect(await AppDatabase.instance.getRuleCacheCount(), equals(0));
      expect(await AppDatabase.instance.getVar('cloud_token'), equals('keep_me_safe'));
      expect(await AppDatabase.instance.getRuleByTitle('保留规则'), isNotNull);
    });

    test('3. attachExitCleanup 响应桌面窗口退出请求自动清空页面快照并放行退出', () async {
      await AppDatabase.instance.saveRuleCache('rule_exit_1_', '测试规则', '[{"title":"待清理页面"}]');
      expect(await AppDatabase.instance.getRuleCacheCount(), greaterThan(0));

      RulePageCacheLifecycle.attachExitCleanup();
      final response = await TestWidgetsFlutterBinding.instance.handleRequestAppExit();

      expect(response, equals(AppExitResponse.exit));
      expect(await AppDatabase.instance.getRuleCacheCount(), equals(0));
    });
  });
}
