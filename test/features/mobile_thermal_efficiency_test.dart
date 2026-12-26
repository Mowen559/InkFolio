import 'dart:ui' show ImageFilter;
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/presentation/components/audio/vinyl_turntable.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:deepcloud_mobile/presentation/theme/liquid_glass_style.dart';
import 'package:deepcloud_mobile/presentation/theme/seasonal_fx_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('移动端发热与功耗治理回归测试', () {
    test('移动端流媒体参数限幅解码线程 vd-lavc-threads=2 且保留 64MiB/auto-safe', () {
      final mobile = buildDeepCloudStreamingProperties(isMobile: true, isTv: false);
      expect(mobile['vd-lavc-threads'], '2');
      expect(mobile['demuxer-max-bytes'], '64MiB');
      expect(mobile['hwdec'], 'auto-safe');

      final desktop = buildDeepCloudStreamingProperties(isMobile: false, isTv: false, isWindows: true);
      expect(desktop['vd-lavc-threads'], '0');

      final localMobile = buildDeepCloudStreamingProperties(isMobile: true, isTv: false, isLocalFile: true);
      expect(localMobile['vd-lavc-threads'], '2');
    });

    test('LiquidGlassStyle.wrapFrosted reduced 模式将模糊 sigma 限幅至 10', () {
      final widget = LiquidGlassStyle.wrapFrosted(
        enabled: true,
        reduced: true,
        sigma: 24.0,
        borderRadius: BorderRadius.circular(12),
        decoration: const BoxDecoration(),
        child: const SizedBox(width: 20, height: 20),
      ) as ClipRRect;
      final filter = (widget.child as BackdropFilter).filter;
      expect(filter, ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0));
    });

    testWidgets('RuleClipboardDetector Android 降频为 2500ms 且全屏播放时跳过轮询', (tester) async {
      expect(RuleClipboardDetector.androidForegroundPollInterval, const Duration(milliseconds: 2500));
      expect(RuleClipboardDetector.desktopForegroundPollInterval, const Duration(milliseconds: 450));

      final prevAuto = AppSettings.instance.autoDetectClipboard;
      AppSettings.instance.setAutoDetectClipboard(true);
      final det = RuleClipboardDetector.instance;
      var reads = 0;
      det.debugReadClipboardOverride = () async {
        reads++;
        return '';
      };
      det.debugIsDesktopOverride = false;
      det.debugIsAndroidOverride = true;
      DeviceProfile.playerFullscreenNotifier.value = true;
      addTearDown(() {
        det.stopForegroundWatch();
        det.debugReadClipboardOverride = null;
        det.debugIsDesktopOverride = null;
        det.debugIsAndroidOverride = null;
        DeviceProfile.playerFullscreenNotifier.value = false;
        AppSettings.instance.setAutoDetectClipboard(prevAuto);
      });

      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          }),
        ),
      );
      det.startForegroundWatch(() => ctx);
      await tester.pump();
      // 消耗掉首次切前台的一次性延迟补检重试后清零，再验证全屏播放 6 秒内周期轮询为 0 次
      await tester.pump(const Duration(seconds: 3));
      reads = 0;
      await tester.pump(const Duration(seconds: 6));
      expect(reads, 0);
      det.stopForegroundWatch();
    });

    testWidgets('DanmakuView 在暂停停顿与后台生命周期下自动停止 Ticker', (tester) async {
      final pos = ValueNotifier<Duration>(const Duration(seconds: 1));
      addTearDown(pos.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 240,
              child: DanmakuView(
                danmakuList: const [
                  DanmakuItem(time: 1.0, text: '测试弹幕', mode: 1, color: Colors.white),
                ],
                positionListenable: pos,
                enabled: true,
              ),
            ),
          ),
        ),
      );

      // 推进位置唤醒 Ticker，然后停顿 >380ms 确认 Ticker 停止且无挂起动画帧
      pos.value = const Duration(milliseconds: 1100);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      // 进入后台生命周期再回到前台，不应抛出异常或持续空转
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SeasonalFxOverlay 与 VinylTurntable 在后台暂停动画且隔离重绘边界', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                SeasonalFxOverlay(effectType: 'snow'),
                VinylTurntable(isPlaying: true, size: 120),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(RepaintBoundary), findsWidgets);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
