import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/window/window_service.dart';
import 'package:deepcloud_mobile/presentation/components/desktop_window_controls.dart';

void _setDeviceOverride(FormFactorOverride mode) {
  DeviceProfile.overrideMode = mode;
  DeviceProfile.overrideModeNotifier.value = mode;
}

Widget _wrapControls({bool compact = false, bool lightForeground = false}) {
  return MaterialApp(
    home: Scaffold(
      body: DesktopWindowControls(
        compact: compact,
        lightForeground: lightForeground,
      ),
    ),
  );
}

void main() {
  tearDown(() {
    _setDeviceOverride(FormFactorOverride.auto);
  });

  group('DesktopWindowControls 形态守卫回归测试', () {
    testWidgets('桌面默认形态按平台能力显示置顶小窗、最小化、最大化与关闭按钮', (tester) async {
      _setDeviceOverride(FormFactorOverride.auto);
      await tester.pumpWidget(_wrapControls(compact: true, lightForeground: true));
      await tester.pump();

      final expected = WindowService.isDesktop ? findsOneWidget : findsNothing;
      expect(find.byTooltip('置顶小窗'), expected);
      expect(find.byTooltip('最小化'), expected);
      expect(find.byTooltip('最大化'), expected);
      expect(find.byTooltip('关闭'), expected);
    });

    testWidgets('手机、平板与 TV 仿真模式下完全隐藏 PC 窗口控制按钮，切回 auto 后恢复', (tester) async {
      _setDeviceOverride(FormFactorOverride.auto);
      await tester.pumpWidget(_wrapControls(compact: true, lightForeground: true));
      await tester.pump();

      for (final mode in const [
        FormFactorOverride.phone,
        FormFactorOverride.tablet,
        FormFactorOverride.tv,
      ]) {
        _setDeviceOverride(mode);
        await tester.pump();

        expect(find.byIcon(Icons.picture_in_picture_alt_rounded), findsNothing, reason: 'mode=$mode');
        expect(find.byIcon(Icons.remove_rounded), findsNothing, reason: 'mode=$mode');
        expect(find.byIcon(Icons.crop_square_rounded), findsNothing, reason: 'mode=$mode');
        expect(find.byIcon(Icons.close_rounded), findsNothing, reason: 'mode=$mode');
      }

      _setDeviceOverride(FormFactorOverride.auto);
      await tester.pump();
      final expected = WindowService.isDesktop ? findsOneWidget : findsNothing;
      expect(find.byIcon(Icons.remove_rounded), expected);
      expect(find.byIcon(Icons.crop_square_rounded), expected);
      expect(find.byIcon(Icons.close_rounded), expected);
    });
  });
}
