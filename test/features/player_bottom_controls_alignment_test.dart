import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/player/immersive_back_button.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/player/inline_player_bridge.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_bottom_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_bottom_controls_layout.dart';

void main() {
  group('Player bottom controls alignment setting & layout', () {
    setUp(() async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setCenterPlayerBottomControls(false);
    });

    tearDown(() async {
      await AppSettings.instance.setCenterPlayerBottomControls(false);
      AppSettings.debugVarWriterOverride = null;
    });

    test('AppSettings persists centerPlayerBottomControls toggle and notifies listeners', () async {
      final writes = <String, String>{};
      AppSettings.debugVarWriterOverride = (k, v) async => writes[k] = v;

      int notifyCount = 0;
      void listener() => notifyCount++;
      AppSettings.instance.addListener(listener);
      addTearDown(() => AppSettings.instance.removeListener(listener));

      expect(AppSettings.instance.centerPlayerBottomControls, isFalse);

      await AppSettings.instance.setCenterPlayerBottomControls(true);
      expect(AppSettings.instance.centerPlayerBottomControls, isTrue);
      expect(writes[AppSettings.keyCenterPlayerBottomControls], '1');
      expect(notifyCount, 1);

      await AppSettings.instance.setCenterPlayerBottomControls(false);
      expect(AppSettings.instance.centerPlayerBottomControls, isFalse);
      expect(writes[AppSettings.keyCenterPlayerBottomControls], '0');
      expect(notifyCount, 2);
    });

    testWidgets('PlayerBottomControlsPositionSwitch toggles setting and updates description', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerBottomControlsPositionSwitch(),
          ),
        ),
      );

      expect(find.text('播控按钮居中显示'), findsOneWidget);
      expect(find.textContaining('当前：偏左'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pump();

      expect(AppSettings.instance.centerPlayerBottomControls, isTrue);
      expect(find.textContaining('当前：居中'), findsOneWidget);
    });

    testWidgets('PlayerBottomBar aligns play/prev/next left vs dead-center dynamically on wide and narrow viewports', (tester) async {
      Future<void> pumpBar(Size size, {required bool isSmallScreen}) async {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: size.width,
                height: size.height,
                child: Stack(
                  children: [
                    PlayerBottomBar(
                      position: const Duration(seconds: 30),
                      duration: const Duration(minutes: 20),
                      bufferPosition: const Duration(minutes: 2),
                      isPlaying: true,
                      isFullscreen: false,
                      isSmallScreen: isSmallScreen,
                      screenWidth: size.width,
                      danmakuList: const [],
                      episodes: const [
                        {'title': '第1集', 'url': 'https://a.com/1.m3u8'},
                        {'title': '第2集', 'url': 'https://a.com/2.m3u8'},
                      ],
                      currentEpIndex: 0,
                      onTogglePlayPause: () {},
                      onSeek: (_) {},
                      onSeekForward: () {},
                      onSeekBackward: () {},
                      onPreviousEpisode: () {},
                      onNextEpisode: () {},
                      onOpenEpisodeDrawer: () {},
                      onToggleFullscreen: () {},
                      onInteractionStart: () {},
                      onInteractionEnd: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1. 宽屏下：默认偏左 -> 开关切换后实时居中
      await pumpBar(const Size(1000, 320), isSmallScreen: false);
      final leftPlayCenterX = tester.getCenter(find.byIcon(Icons.pause_circle_filled)).dx;
      expect(leftPlayCenterX, lessThan(300.0));

      await AppSettings.instance.setCenterPlayerBottomControls(true);
      await tester.pump();
      final centeredPlayX = tester.getCenter(find.byIcon(Icons.pause_circle_filled)).dx;
      final centeredPrevX = tester.getCenter(find.byIcon(Icons.skip_previous_rounded)).dx;
      final centeredNextX = tester.getCenter(find.byIcon(Icons.skip_next_rounded)).dx;
      expect((centeredPlayX - 500.0).abs(), lessThan(8.0));
      expect(centeredPrevX, lessThan(centeredPlayX));
      expect(centeredNextX, greaterThan(centeredPlayX));

      // 2. 窄屏下：居中无溢出且上一集/暂停/下一集位于屏幕中部
      await pumpBar(const Size(440, 280), isSmallScreen: true);
      final smallCenteredPlayX = tester.getCenter(find.byIcon(Icons.pause_circle_filled)).dx;
      expect((smallCenteredPlayX - 220.0).abs(), lessThan(10.0));

      await AppSettings.instance.setCenterPlayerBottomControls(false);
      await tester.pump();
      final smallLeftPlayX = tester.getCenter(find.byIcon(Icons.pause_circle_filled)).dx;
      expect(smallLeftPlayX, lessThan(smallCenteredPlayX - 40.0));
    });

    testWidgets('HomeInlinePlayerHost hides duplicate back button on PC desktop while keeping it on phone', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      final prevOverride = DeviceProfile.overrideMode;
      addTearDown(() {
        DeviceProfile.overrideMode = prevOverride;
        tester.binding.setSurfaceSize(null);
      });

      Widget buildHost() => MaterialApp(
            home: Scaffold(
              body: HomeInlinePlayerHost(
                request: null,
                bridge: InlinePlayerBridge(),
                title: '无职转生III到了异世界就拿出真本事',
                episodeCount: 14,
                onBack: () {},
                onClose: () {},
                onEpisodeChanged: (_) {},
                child: const SizedBox.expand(),
              ),
            ),
          );

      // 桌面 PC 端：顶部窗口栏已有返回与剧名，内嵌舞台不再重复渲染返回图标
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      await tester.pumpWidget(buildHost());
      expect(find.byType(ImmersiveBackButton), findsNothing);

      // 手机端：无外部顶栏时正常保留内嵌返回图标
      DeviceProfile.overrideMode = FormFactorOverride.phone;
      await tester.pumpWidget(buildHost());
      expect(find.byType(ImmersiveBackButton), findsOneWidget);
    });
  });
}
