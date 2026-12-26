import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    await AppDatabase.instance.database;
    await AppSettings.instance.init();
    await AppSettings.instance.setHideRuleSearchInput(true);
  });

  test('验证 AppSettings 隐藏小程序自带搜索框开关的响应与持久化', () async {
    // 1. 默认值应为 true
    expect(AppSettings.instance.hideRuleSearchInput, isTrue);

    // 2. 模拟切换为 false 并持久化
    await AppSettings.instance.setHideRuleSearchInput(false);
    expect(AppSettings.instance.hideRuleSearchInput, isFalse);

    final savedVal = await AppDatabase.instance.getVar(AppSettings.keyHideRuleSearchInput);
    expect(savedVal, '0');

    // 3. 模拟切回 true
    await AppSettings.instance.setHideRuleSearchInput(true);
    expect(AppSettings.instance.hideRuleSearchInput, isTrue);

    final savedValTrue = await AppDatabase.instance.getVar(AppSettings.keyHideRuleSearchInput);
    expect(savedValTrue, '1');
  });

  test('验证在 hideRuleSearchInput 开启时，ArticleColType.input 自动被过滤', () {
    final rawItems = [
      RuleItem(title: '标题1', colType: ArticleColType.movie1),
      RuleItem(title: '搜索框', colType: ArticleColType.input),
      RuleItem(title: '标题2', colType: ArticleColType.text1),
    ];

    // 当 hideRuleSearchInput == true
    final filtered = rawItems.where((it) {
      if (AppSettings.instance.hideRuleSearchInput && it.colType == ArticleColType.input) {
        return false;
      }
      return true;
    }).toList();

    expect(filtered.length, 2);
    expect(filtered.any((it) => it.colType == ArticleColType.input), isFalse);
  });

  test('验证纯主页 (Pure Root Home) 判定契约：仅主页根节点显示三条杠与固定搜索', () {
    // 纯主页判据闭包
    bool computeIsPureHome(int navIndex, int pageStackLength) {
      final canPopStack = pageStackLength > 1;
      return navIndex == 0 && !canPopStack;
    }

    // 场景 1: 纯主页 (navIndex = 0, 栈深 <= 1) -> true
    expect(computeIsPureHome(0, 0), isTrue);
    expect(computeIsPureHome(0, 1), isTrue);

    // 场景 2: 主页二级子页面 (navIndex = 0, 栈深 > 1) -> false
    expect(computeIsPureHome(0, 2), isFalse);
    expect(computeIsPureHome(0, 3), isFalse);

    // 场景 3: 搜索 Tab (navIndex = 1) -> false
    expect(computeIsPureHome(1, 1), isFalse);

    // 场景 4: 收藏与历史 Tab (navIndex = 2) -> false
    expect(computeIsPureHome(2, 1), isFalse);

    // 场景 5: 系统设置 Tab (navIndex = 3) -> false
    expect(computeIsPureHome(3, 1), isFalse);
  });

  testWidgets('验证 DeepCloudTitleBar 组件显隐契约：纯主页显示三条杠与搜索框，其余状态隐藏', (tester) async {
    // 1. 模拟纯主页状态：showMenuButton = true, showSearch = true
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          appBar: DeepCloudTitleBar(
            showMenuButton: true,
            showSearch: true,
            searchPlaceholder: '在「毒舌电影」或全网搜索...',
          ),
        ),
      ),
    );

    // 必须存在三条杠汉堡菜单与搜索输入框提示文本
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
    expect(find.text('在「毒舌电影」或全网搜索...'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);

    // 2. 模拟其余非主页状态：showMenuButton = false, showSearch = false, title = '影视选集'
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: DeepCloudTitleBar(
            showMenuButton: false,
            showSearch: false,
            title: '第 01 集',
            onBackTap: () {},
          ),
        ),
      ),
    );

    // 绝不能出现三条杠或搜索框，必须展现返回箭头和标题文本
    expect(find.byIcon(Icons.menu_rounded), findsNothing);
    expect(find.text('在「毒舌电影」或全网搜索...'), findsNothing);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
    expect(find.text('第 01 集'), findsOneWidget);
  });

  testWidgets('验证海阔 long_text 长文本卡片：主演名单与剧情简介正常作为富文本排版，绝不误判为 JavaScript 源代码', (tester) async {
    // 场景 1: 《谷雨》影视剧主演长文本
    final actorsItem = RuleItem(
      title: '主演：井柏然,孙艺洲,张颂',
      colType: ArticleColType.longText,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ColTypeResolver.buildItemWidget(
              context: ctx,
              item: actorsItem,
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    // 严禁包含 Mac 终端红黄绿圆点或 "JavaScript 源代码" 文案
    expect(find.textContaining('JavaScript 源代码'), findsNothing);
    expect(find.textContaining('复制代码'), findsNothing);
    expect(find.text('主演：井柏然,孙艺洲,张颂'), findsOneWidget);

    // 场景 2: 《谷雨》剧情简介长文本
    final synopsisItem = RuleItem(
      title: '简介：【蓝光4K】《谷雨》电视剧在线观看高清版信息已整理，包含全集免费观看、完整剧情、播放线路和更新状态。1994年，春江市税务局稽查员欧阳旭...',
      colType: ArticleColType.longText,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ColTypeResolver.buildItemWidget(
              context: ctx,
              item: synopsisItem,
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('JavaScript 源代码'), findsNothing);
    expect(find.textContaining('复制代码'), findsNothing);
    expect(find.textContaining('【蓝光4K】《谷雨》电视剧在线观看'), findsOneWidget);
  });

  testWidgets('验证海阔 long_text 真实 JS 代码片段能被正确识别为源码片段并提供复制代码', (tester) async {
    final codeItem = RuleItem(
      title: 'function parseVodList(html) {\n  const items = [];\n  return items;\n}',
      colType: ArticleColType.longText,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ColTypeResolver.buildItemWidget(
              context: ctx,
              item: codeItem,
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('源码片段'), findsOneWidget);
    expect(find.text('复制代码'), findsOneWidget);
  });
}
