import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('流媒体全端自适应沉浸顶栏与多平台窗口控制规范实测', () {
    testWidgets('1. 移动端/手机形态: 绝不展示任何 PC 窗口控制按钮 (最小化/最大化/关闭)',
        (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        tester.view.resetPhysicalSize();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(showSearch: false),
            body: Center(child: Text('Content')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 验证彻底移除 DeepCloud 品牌徽标以实现纯白盒极简顶栏，默认移除搜索框
      expect(find.text('DeepCloud'), findsNothing);
      expect(find.byIcon(Icons.search_rounded), findsNothing);

      // 手机端铁律验证: 绝对禁止呈现 Windows 窗口控制按钮
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('最大化'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
    });

    testWidgets('2. 平板端/Pad 形态: 绝不展示任何 PC 窗口控制按钮 (最小化/最大化/关闭)',
        (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tablet;
      tester.view.physicalSize = const Size(820, 1180);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        tester.view.resetPhysicalSize();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(),
            body: Center(child: Text('Tablet Content')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DeepCloud'), findsNothing);
      // Pad 端同样严禁呈现 PC 窗口控制按钮
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('最大化'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
    });

    testWidgets('3. TV 端形态: 大屏沉浸, 绝不展示窗口控制按钮, 交互元素全量支持遥控器焦点感知 (TvFocusable)',
        (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        tester.view.resetPhysicalSize();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(),
            body: Center(child: Text('TV Screen')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // TV 端绝不呈现窗口控制按钮
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('最大化'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);

      // 验证交互元素包裹了 TvFocusable 遥控器焦点卡片
      expect(find.byType(TvFocusable), findsWidgets);
    });

    testWidgets('4. 桌面形态: 支持搜索胶囊、刷新、历史与云端账号同步入口',
        (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(showSearch: true, showActions: true),
            body: Center(child: Text('Desktop Content')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 验证常用流媒体功能入口全量存在
      expect(find.text('DeepCloud'), findsNothing);
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
      expect(find.byIcon(Icons.account_circle_outlined), findsOneWidget);
    });

    testWidgets('5. Windows PC 桌面形态: 挂载自定义无边框窗口按钮组 (最小化/最大化/关闭)',
        (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(),
            body: Center(child: Text('Windows PC Content')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 在当前 Windows 测试主机上，处于 auto 桌面形态时，必须呈现无边框自定义窗口按钮
      expect(find.byTooltip('最小化'), findsOneWidget);
      expect(find.byTooltip('最大化'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsOneWidget);
    });

    testWidgets('6. AdaptiveScaffold 规范: 手机与平板在未指定 appBar 时绝对不展示 PC 桌面标题栏',
        (tester) async {
      // (1) 手机形态
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            showTitleBar: false,
            onNavigationChanged: (_) {},
            destinations: const [
              AdaptiveNavigationItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home,
                label: '主页',
              ),
              AdaptiveNavigationItem(
                icon: Icons.search_outlined,
                selectedIcon: Icons.search,
                label: '搜索',
              ),
            ],
            body: const Text('Phone Body'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 验证手机上绝对不渲染 DeepCloudTitleBar
      expect(find.byType(DeepCloudTitleBar), findsNothing);
      expect(find.text('Phone Body'), findsOneWidget);

      // (2) 平板形态
      DeviceProfile.overrideMode = FormFactorOverride.tablet;
      tester.view.physicalSize = const Size(820, 1180);

      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            showTitleBar: false,
            onNavigationChanged: (_) {},
            destinations: const [
              AdaptiveNavigationItem(
                icon: Icons.home_outlined,
                selectedIcon: Icons.home,
                label: '主页',
              ),
              AdaptiveNavigationItem(
                icon: Icons.search_outlined,
                selectedIcon: Icons.search,
                label: '搜索',
              ),
            ],
            body: const Text('Tablet Body'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 验证平板上绝对不渲染 DeepCloudTitleBar
      expect(find.byType(DeepCloudTitleBar), findsNothing);
      expect(find.text('Tablet Body'), findsOneWidget);

      DeviceProfile.overrideMode = FormFactorOverride.auto;
      tester.view.resetPhysicalSize();
    });
  });
}
