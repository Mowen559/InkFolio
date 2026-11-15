import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';

void main() {
  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });

  testWidgets('TV 模式侧边导航栏：严格对齐居中且不因 MediaQuery.padding 横向挤压歪斜', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;

    const destinations = [
      AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
      AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
      AdaptiveNavigationItem(icon: Icons.video_library_outlined, selectedIcon: Icons.video_library, label: '收藏'),
      AdaptiveNavigationItem(icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: '设置'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(1280, 720),
            padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          ),
          child: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: (_) {},
            destinations: destinations,
            body: const Center(child: Text('Body')),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    for (final item in destinations) {
      expect(item.label.length, equals(2));
      expect(find.text(item.label), findsOneWidget);
    }

    // 校验所有导航文字中心 X 坐标严格对齐同一中轴线（无左右错位/歪斜）
    final homeCenter = tester.getCenter(find.text('主页'));
    final searchCenter = tester.getCenter(find.text('搜索'));
    final favCenter = tester.getCenter(find.text('收藏'));
    final settingsCenter = tester.getCenter(find.text('设置'));

    expect((homeCenter.dx - 50.0).abs(), lessThan(1.0));
    expect((searchCenter.dx - homeCenter.dx).abs(), lessThan(0.5));
    expect((favCenter.dx - homeCenter.dx).abs(), lessThan(0.5));
    expect((settingsCenter.dx - homeCenter.dx).abs(), lessThan(0.5));
  });
}
