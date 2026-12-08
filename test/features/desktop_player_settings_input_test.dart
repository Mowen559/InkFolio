import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_reveal.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_settings_sheets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_panel.dart';

void main() {
  setUp(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    TvFocusReveal.input = TvFocusIntent.initial;
  });
  for (final keyboard in [true, false]) {
    testWidgets('普通桌面设置按输入方式选择面板 keyboard=$keyboard', (t) async {
      await t.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final opener = FocusNode(debugLabel: 'desktop-settings-opener');
      var speed = 1.0;
      late BuildContext host;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        host = context;
        return Scaffold(
            body: TvFocusable(
                focusNode: opener,
                autoFocus: true,
                child: const Text('打开设置'),
                onTap: () => PlayerSettingsSheets.showPlayerMoreSettings(
                    context: context,
                    m3u8Tracks: [],
                    currentTrack: null,
                    playbackRate: speed,
                    fitMode: BoxFit.contain,
                    systemPipSupported: false,
                    onOpenDownload: () {},
                    onSelectTrack: (_) {},
                    onSelectPlaybackRate: (v) => speed = v,
                    onSelectFitMode: (_) {},
                    onOpenDanmakuSettings: () {},
                    onEnterInAppPip: () {},
                    onEnterSystemPip: () {})));
      })));
      await t.pumpAndSettle();
      if (keyboard) {
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await t.tap(find.text('打开设置'));
      }
      await t.pumpAndSettle();
      expect(DeviceProfile.isTv(host), false);
      expect(find.byType(TvSettingsPanel),
          keyboard ? findsOneWidget : findsNothing);
      if (keyboard) {
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            'settings-category-0');
        for (final k in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.enter
        ]) {
          await t.sendKeyEvent(k);
          await t.pumpAndSettle();
        }
        expect(speed, 1.25);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(opener.hasPrimaryFocus, true);
      } else {
        expect(find.byType(BottomSheet), findsOneWidget);
        Navigator.of(host).pop();
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      opener.dispose();
    });
  }
}
