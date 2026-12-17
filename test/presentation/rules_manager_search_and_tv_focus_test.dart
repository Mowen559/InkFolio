import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_manager_card.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  final sampleRules = [
    HikerRule(
      id: 'r1',
      title: '吾爱破解',
      author: '官方内置',
      version: '2',
      type: 'deep_app',
      url: 'https://example.com/1',
      colType: 'movie_1',
      group: '推荐',
    ),
    HikerRule(
      id: 'r2',
      title: '风影',
      author: '随风',
      version: '241123',
      type: 'deep_app',
      url: 'https://example.com/2',
      colType: 'movie_1',
      group: '推荐',
    ),
    HikerRule(
      id: 'r3',
      title: '溜声音乐',
      author: '乐迷',
      version: '10',
      type: 'deep_app',
      url: 'https://example.com/3',
      colType: 'movie_1',
      group: '音乐',
    ),
  ];

  group('RulesManagerPage 搜索与 TV 焦点隔离测试', () {
    testWidgets('支持按名称/作者/分组实时搜索小程序并支持清空搜索恢复列表', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: RulesManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('吾爱破解'), findsOneWidget);
      expect(find.text('风影'), findsOneWidget);
      expect(find.text('溜声音乐'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '随风');
      await tester.pumpAndSettle();
      expect(find.text('风影'), findsOneWidget);
      expect(find.text('吾爱破解'), findsNothing);
      expect(find.text('溜声音乐'), findsNothing);

      await tester.enterText(find.byType(TextField), '不存在的规则XYZ');
      await tester.pumpAndSettle();
      expect(find.text('未找到匹配「不存在的规则XYZ」的小程序'), findsOneWidget);

      await tester.tap(find.text('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('吾爱破解'), findsOneWidget);
      expect(find.text('风影'), findsOneWidget);
      expect(find.text('溜声音乐'), findsOneWidget);
    });

    testWidgets('TV 模式下遥控器操作右侧按钮仅触发对应操作，并裁剪分享/导出云口令按钮', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      int selectCount = 0;
      int changeGroupCount = 0;
      int shareCount = 0;
      int deleteCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: RuleManagerCard(
              rule: sampleRules.first,
              isActive: false,
              isCopying: false,
              onSelect: () => selectCount++,
              onChangeGroup: () => changeGroupCount++,
              onCopyShortCommand: () => shareCount++,
              onDelete: () => deleteCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('分享口令 / 导出 .hkzip 小程序包'), findsNothing);

      Future<void> focusAndPressTooltip(String tooltip, LogicalKeyboardKey key) async {
        final focusWidget = tester.widget<Focus>(
          find
              .descendant(
                of: find.byTooltip(tooltip),
                matching: find.byType(Focus),
              )
              .first,
        );
        focusWidget.focusNode!.requestFocus();
        await tester.pumpAndSettle();
        expect(focusWidget.focusNode!.hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await focusAndPressTooltip('调整分组', LogicalKeyboardKey.enter);
      await focusAndPressTooltip('删除规则', LogicalKeyboardKey.enter);

      expect(changeGroupCount, 1);
      expect(shareCount, 0);
      expect(deleteCount, 1);
      expect(selectCount, 0);

      // 聚焦左侧主体区域再按遥控器确定键，正常选中该小程序
      final mainCardFocus = tester.widget<Focus>(
        find
            .descendant(
              of: find.byType(TvFocusable).first,
              matching: find.byType(Focus),
            )
            .first,
      );
      mainCardFocus.focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(selectCount, 1);
      expect(changeGroupCount, 1);
      expect(shareCount, 0);
      expect(deleteCount, 1);
    });

    testWidgets('手机窄屏(390x844)顶部精简为「管理」+3按钮且卡片操作收口至底部菜单无溢出', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: RulesManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('管理'), findsOneWidget);
      expect(find.text('小程序与规则管理'), findsNothing);
      expect(find.byTooltip('规则仓库'), findsNothing);
      expect(find.byTooltip('批量管理'), findsOneWidget);
      expect(find.byTooltip('新建与导入'), findsOneWidget);
      expect(find.byTooltip('更多管理与工具'), findsOneWidget);
      expect(find.byKey(const ValueKey('manage_group_dropdown')), findsOneWidget);

      // 手机窄屏下每张卡片仅展示单个「更多操作」按钮，点击后弹出完整操作表
      expect(find.byTooltip('更多操作'), findsNWidgets(3));
      expect(find.byTooltip('删除规则'), findsNothing);

      // 统一「+ 新建与导入」菜单汇总口令、文件、目录、新建分组和新建规则入口
      await tester.tap(find.byTooltip('新建与导入'));
      await tester.pumpAndSettle();
      expect(find.text('导入规则口令'), findsOneWidget);
      expect(find.text('导入文件/备份包'), findsOneWidget);
      expect(find.text('扫描本地脚本目录'), findsOneWidget);
      expect(find.text('新建分组'), findsOneWidget);
      expect(find.text('新建规则'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 「更多管理与工具」已去除与侧边栏重复的工具项，仅保留管理页专属能力
      await tester.tap(find.byTooltip('更多管理与工具'));
      await tester.pumpAndSettle();
      expect(find.text('管理分组'), findsOneWidget);
      expect(find.text('导入文件/备份包'), findsOneWidget);
      expect(find.text('扫描本地脚本目录'), findsOneWidget);
      expect(find.text('我的规则云空间'), findsOneWidget);
      expect(find.text('Java 兼容设置'), findsNothing);
      expect(find.text('网页规则编辑器 (Web IDE)'), findsNothing);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      expect(find.text('编辑规则'), findsOneWidget);
      expect(find.text('删除规则'), findsOneWidget);
    });
  });
}
