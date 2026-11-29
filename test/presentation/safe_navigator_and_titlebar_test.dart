import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/navigation/safe_navigator.dart';
import 'package:deepcloud_mobile/core/player/floating_overlay_focus_bridge.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/device_simulator_wrapper.dart';

void _noopInt(int _) {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. SafeNavigator 根路由防空栈与模拟器切换回归测试', () {
    testWidgets('SafeNavigator.safePop 阻止清空根 Navigator._history 并安全切换手机/PC 模拟器', (tester) async {
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          initialRoute: '/',
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    final popped = SafeNavigator.safePop(ctx);
                    expect(popped, isFalse);
                  },
                  child: const Text('SafePopRoot'),
                ),
              ),
            ),
          ),
          builder: (context, child) => DeviceSimulatorWrapper(
            child: FloatingOverlayFocusHost(
              navigatorChild: child ?? const SizedBox.shrink(),
              overlays: const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('SafePopRoot'));
      await tester.pumpAndSettle();

      if (find.text('PC端').evaluate().isNotEmpty) {
        await tester.tap(find.text('PC端'));
        await tester.pumpAndSettle();
        if (find.text('手机').evaluate().isNotEmpty) {
          await tester.tap(find.text('手机').last);
          await tester.pumpAndSettle();
        }
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.text('SafePopRoot'), findsOneWidget);
    });
  });

  group('2. AdaptiveScaffold 桌面端 app-shell 双标题栏消除测试', () {
    testWidgets('showTitleBar=false & showNavigationBar=false 时不再渲染多余 DeepCloudTitleBar', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: _noopInt,
            destinations: [
              AdaptiveNavigationItem(icon: Icons.home, selectedIcon: Icons.home, label: '首页'),
            ],
            showTitleBar: false,
            showSearch: false,
            showNavigationBar: false,
            body: Center(child: Text('AppShellBody')),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DeepCloudTitleBar), findsNothing);
      expect(find.text('AppShellBody'), findsOneWidget);
    });

    testWidgets('桌面端沉浸/单线详情栈帧 (showTitleBar=false & showNavigationBar=false & onBackTap!=null) 必须保留顶栏返回按钮',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var backTapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: _noopInt,
            destinations: const [
              AdaptiveNavigationItem(icon: Icons.home, selectedIcon: Icons.home, label: '首页'),
            ],
            showTitleBar: false,
            showSearch: false,
            showNavigationBar: false,
            useTopBarNavigation: true,
            title: '透视神眼',
            onBackTap: () => backTapped++,
            body: const Center(child: Text('DetailBody')),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(DeepCloudTitleBar), findsOneWidget);
      expect(find.text('透视神眼'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pump();
      expect(backTapped, 1);
    });
  });
}
