import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_capsule_shell.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_shell_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/player/docked_player_stage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<HikerRule> buildRules() => [
        for (var i = 0; i < 6; i++)
          HikerRule(
            id: 'rule_$i',
            title: '测试规则_$i',
            group: i.isEven ? '影视' : '工具',
            author: 'Tester',
            url: 'hiker://empty',
          ),
      ];

  Future<void> setViewportSize(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });
  }

  group('手机横屏全端布局适配回归测试 (Phone Landscape)', () {
    testWidgets('1. DockedDetailSplitHost 在 844x390 / 667x375 手机横屏切换为左播右详分栏且竖屏恢复上播下详', (tester) async {
      expect(DockedDetailSplitHost.isWideSplitLayout(844, const Size(844, 390)), isTrue);
      expect(DockedDetailSplitHost.isWideSplitLayout(667, const Size(667, 375)), isTrue);
      expect(DockedDetailSplitHost.isWideSplitLayout(390, const Size(390, 844)), isFalse);
      expect(DockedDetailSplitHost.isWideSplitLayout(820, const Size(820, 1180)), isFalse);

      for (final viewport in [const Size(844, 390), const Size(667, 375)]) {
        await setViewportSize(tester, viewport);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DockedDetailSplitHost(
                player: Container(key: const ValueKey('stage_player'), color: Colors.black),
                detail: ListView(
                  key: const ValueKey('split_detail'),
                  children: const [Text('剧集详情'), Text('第01集'), Text('第02集')],
                ),
                coverUrl: '',
                statusLabel: '正在播放',
                episodeBadge: 'S2·第08集',
                isLoading: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final playerBox = tester.getRect(find.byKey(const ValueKey('stage_player')));
        final detailBox = tester.getRect(find.byKey(const ValueKey('split_detail')));
        // 确认左右并行分栏而非上下挤压
        expect(playerBox.left < detailBox.left, isTrue);
        expect(playerBox.width >= 350, isTrue);
        expect(detailBox.width >= 230, isTrue);
      }

      // 窄分屏短高窗口回退堆叠态时，播放器限高不挤死详情区
      await setViewportSize(tester, const Size(480, 390));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DockedDetailSplitHost(
              player: Container(key: const ValueKey('stage_player'), color: Colors.black),
              detail: ListView(
                key: const ValueKey('split_detail'),
                children: const [Text('剧集详情'), Text('第01集')],
              ),
              coverUrl: '',
              statusLabel: '正在播放',
              episodeBadge: '1 集',
              isLoading: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final playerBoxShort = tester.getRect(find.byKey(const ValueKey('stage_player')));
      expect(playerBoxShort.height, lessThanOrEqualTo(200), reason: 'rect=$playerBoxShort');
    });

    testWidgets('2. HikerAccordionSidebar 与 HomeMinusOneDrawer 在手机横屏及键盘弹出极限高度下零溢出', (tester) async {
      expect(HomeMinusOneDrawer.panelWidthFor(267), lessThanOrEqualTo(267));
      final rules = buildRules();
      var closedCount = 0;

      for (final box in [const Size(460, 355), const Size(380, 260)]) {
        await tester.binding.setSurfaceSize(const Size(844, 390));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: box.width,
                height: box.height,
                child: HikerAccordionSidebar(
                  rules: rules,
                  currentRule: rules.first,
                  basePanelWidth: box.width,
                  onSelectRule: (_) {},
                  onRefreshRules: () {},
                  onOpenImport: () {},
                  onClose: () => closedCount++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // 横屏常规高度 355px 时收起按钮必须可见且可点
      await tester.binding.setSurfaceSize(const Size(844, 390));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 380,
              height: 360,
              child: HikerAccordionSidebar(
                rules: rules,
                currentRule: rules.first,
                basePanelWidth: 380,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onClose: () => closedCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sidebar_close_btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar_close_btn')));
      expect(closedCount, greaterThanOrEqualTo(1));
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('3. DslSidebarShell(floating-capsule) 在 844x390 手机横屏保留悬浮胶囊壳且零溢出', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        return tester.binding.setSurfaceSize(null);
      });
      await tester.binding.setSurfaceSize(const Size(844, 390));

      final stageFocus = FocusNode();
      addTearDown(stageFocus.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(844, 390),
                viewPadding: EdgeInsets.only(left: 44, right: 44, bottom: 21),
              ),
              child: DslSidebarShell(
                brandTitle: '影客',
                activeValue: 'home',
                variant: 'floating-capsule',
                sidebarWidth: 220,
                loading: false,
                stageFocusNode: stageFocus,
                onSelect: (_, __) {},
                footerItems: const [],
                sections: const [
                  {
                    'title': '媒体库',
                    'items': [
                      {'label': '首页', 'value': 'home', 'icon': 'home'},
                      {'label': '我的', 'value': 'mine', 'icon': 'person'},
                      {'label': '搜索', 'value': 'search', 'icon': 'search'},
                    ],
                  },
                ],
                child: const SizedBox(height: 600, child: Center(child: Text('横屏片单内容'))),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DslFloatingCapsuleMobileShell), findsOneWidget);
      expect(find.text('首页'), findsOneWidget);
    });

    testWidgets('4. AdaptiveScaffold 在手机横屏自动将底栏切换为左侧紧凑 NavigationRail 释放纵向高度', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      const navItems = [
        AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home_rounded, label: '首页'),
        AdaptiveNavigationItem(icon: Icons.explore_outlined, selectedIcon: Icons.explore, label: '发现'),
        AdaptiveNavigationItem(icon: Icons.person_outline, selectedIcon: Icons.person, label: '我的'),
      ];

      for (final sz in [const Size(844, 390), const Size(667, 310)]) {
        await setViewportSize(tester, sz);
        await tester.pumpWidget(
          MaterialApp(
            home: AdaptiveScaffold(
              currentIndex: 0,
              onNavigationChanged: (_) {},
              destinations: navItems,
              title: '影客',
              body: const Center(key: ValueKey('main_body'), child: Text('主体区域')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byType(NavigationRail),
          findsOneWidget,
          reason: 'size=$sz formFactor=${DeviceProfile.overrideMode} hasNavBar=${find.byType(NavigationBar).evaluate().length}',
        );
        expect(find.byType(NavigationBar), findsNothing);
      }
    });
  });
}
