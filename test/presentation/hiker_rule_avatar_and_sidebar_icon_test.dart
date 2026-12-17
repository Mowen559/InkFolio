import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/rule_dao_resilient_loader.dart';
import 'package:deepcloud_mobile/core/market/rule_merge_strategy.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rule_avatar.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_rule_picker_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_manager_card.dart';

// 1x1 valid PNG pixel encoded in base64 (with intentional whitespace to verify cleanup)
const String _samplePngDataUri =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB\nCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HikerRuleAvatar URL & Referer 解析测试', () {
    test('支持绝对 URL、协议相对 //、站内相对路径以及 @Referer 后缀保留', () {
      expect(HikerRuleAvatar.resolveIconUrl(null), '');
      expect(HikerRuleAvatar.resolveIconUrl('   '), '');
      expect(HikerRuleAvatar.resolveIconUrl('hiker://images/null'), '');
      expect(
        HikerRuleAvatar.resolveIconUrl('//cdn.example.com/logo.png', ruleUrl: 'https://example.com'),
        '//cdn.example.com/logo.png',
      );
      expect(
        HikerRuleAvatar.resolveIconUrl('/favicon.ico', ruleUrl: 'https://example.com/vod/list.html'),
        'https://example.com/favicon.ico',
      );
      expect(
        HikerRuleAvatar.resolveIconUrl(
          'assets/icon.png@Referer=https://example.com/',
          ruleUrl: 'https://example.com/app/home',
        ),
        'https://example.com/app/assets/icon.png@Referer=https://example.com/',
      );
      expect(
        HikerRuleAvatar.resolveFallbackReferer('https://sub.example.com:8443/home'),
        'https://sub.example.com:8443/',
      );
      expect(HikerRuleAvatar.resolveFallbackReferer('hiker://empty'), isNull);
    });
  });

  group('侧边栏 / 管理卡片 / 选择器 小程序图标渲染回归测试', () {
    testWidgets('HikerAccordionSidebar 对带图标规则渲染 HikerImage（Base64/相对路径/内置图标），无图标回退单字徽标', (tester) async {
      final rules = [
        HikerRule(
          id: 'r_b64',
          title: '阅动漫',
          group: '影视',
          type: 'deep_app',
          author: '小',
          url: 'https://ydm.example.com',
          icon: _samplePngDataUri,
        ),
        HikerRule(
          id: 'r_rel',
          title: '云盘君',
          group: '影视',
          type: 'deep_app',
          author: '小',
          url: 'https://pan.example.com/index',
          icon: '/static/logo.png',
        ),
        HikerRule(
          id: 'r_builtin',
          title: '声浪FM',
          group: '音乐',
          type: 'deep_app',
          author: '官方',
          url: 'hiker://empty',
          icon: 'hiker://images/ic_play',
        ),
        HikerRule(
          id: 'r_empty',
          title: '无图站点',
          group: '漫画',
          type: 'deep_app',
          author: '0°CAI',
          url: 'hiker://empty',
          icon: '',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikerAccordionSidebar(
              rules: rules,
              currentRule: rules[1],
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
      await tester.pumpAndSettle();

      // 四条规则均使用 HikerRuleAvatar，不再全员硬编码单字 Container
      expect(find.byType(HikerRuleAvatar), findsNWidgets(4));

      // 带 Base64 图标的“阅动漫”直接渲染内存解码 Image，而不是“阅”单字占位
      final b64Images = find.byWidgetPredicate(
        (w) => w is Image && w.image is MemoryImage,
      );
      expect(b64Images, findsOneWidget);
      expect(find.text('阅'), findsNothing);

      // 相对路径图标已正确拼接主站域名与同源 fallbackReferer
      final hikerImages = tester.widgetList<HikerImage>(find.byType(HikerImage)).toList();
      expect(
        hikerImages.any(
          (w) =>
              w.imageUrl == 'https://pan.example.com/static/logo.png' &&
              w.fallbackReferer == 'https://pan.example.com/',
        ),
        isTrue,
      );

      // hiker://images/* 内置矢量图标正确映射
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      // 无图标的“无图站点”保留单字彩质兜底徽标“无”
      expect(find.text('无'), findsOneWidget);
    });

    testWidgets('RuleManagerCard 与 HomeRulePickerSheet 均渲染 HikerRuleAvatar 实图', (tester) async {
      final rule = HikerRule(
        id: 'r_card',
        title: '聚阅',
        group: '影视',
        author: 'author',
        url: 'https://juyue.example.com',
        icon: _samplePngDataUri,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  RuleManagerCard(
                    rule: rule,
                    isActive: true,
                    isCopying: false,
                    onSelect: () {},
                    onChangeGroup: () {},
                    onCopyShortCommand: () {},
                    onDelete: () {},
                  ),
                  HomeRulePickerSheet(
                    rules: [rule],
                    currentRule: rule,
                    onSelectRule: (_) {},
                    onOpenRulesManager: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.byType(HikerRuleAvatar), findsNWidgets(2));
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage),
        findsNWidgets(2),
      );
    });
  });

  group('规则合并与模型/数据库图标保留测试', () {
    test('HikerRule.fromJson 兼容 icon_url / iconUrl / app.icon 并保留图标', () {
      expect(
        HikerRule.fromJson({
          'title': '规则A',
          'url': 'https://a.com',
          'icon_url': 'https://a.com/a.png',
        }).icon,
        'https://a.com/a.png',
      );
      expect(
        HikerRule.fromJson({
          'kind': 'DeepApp',
          'app': {'id': 'demo', 'name': '演示', 'icon': 'https://b.com/b.png'},
        }).icon,
        'https://b.com/b.png',
      );
    });

    test('RuleMergeStrategy.merge 遇到空字符串 icon 时保留已有规则图标', () {
      final existing = HikerRule(
        id: 'r1',
        title: '测试规则',
        url: 'https://example.com',
        icon: 'https://example.com/logo.png',
      );
      final incomingEmpty = HikerRule(
        id: 'r1',
        title: '测试规则',
        url: 'https://example.com',
        icon: '   ',
      );
      final mergedPreserve = RuleMergeStrategy.merge(incoming: incomingEmpty, existing: existing);
      expect(mergedPreserve.icon, 'https://example.com/logo.png');

      final incomingUpdated = HikerRule(
        id: 'r1',
        title: '测试规则',
        url: 'https://example.com',
        icon: 'https://example.com/v2.png',
      );
      final mergedUpdate = RuleMergeStrategy.merge(incoming: incomingUpdated, existing: existing);
      expect(mergedUpdate.icon, 'https://example.com/v2.png');
    });

    test('RuleDaoResilientLoader.loadAllRuleMetadata 正确返回规则 icon 字段', () async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
        ),
      );
      try {
        DatabaseSchemaMigrator.cachedRuleColumns = null;
        await db.insert('hk_rules', {
          'id': 'meta_1',
          'title': '毒舌电影',
          'author': 'xiao',
          'version': '1',
          'url': 'https://dsdy.example.com',
          'col_type': 'movie_3',
          'icon': 'https://dsdy.example.com/favicon.ico',
          'rule_group': '漫画',
          'create_time': 1000,
        });
        final list = await RuleDaoResilientLoader.loadAllRuleMetadata(db);
        expect(list.length, 1);
        expect(list.first.icon, 'https://dsdy.example.com/favicon.ico');
      } finally {
        await db.close();
      }
    });
  });
}
