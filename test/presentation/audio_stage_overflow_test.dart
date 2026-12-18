import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/presentation/components/device_simulator_wrapper.dart';
import 'package:deepcloud_mobile/presentation/components/global_audio_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  testWidgets('复现 1024x573 下超长 HTML 标题的 AudioStagePage 渲染', (tester) async {
    tester.view.physicalSize = const Size(1024, 573);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final audio = AudioService();
    audio.setLyric('');
    const rawHtmlTitle =
        '""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small>';
    await audio.playTrack(const AudioTrack(
      id: 'test_track',
      title: rawHtmlTitle,
      artist: '溜声音乐',
      url: 'https://example.com/audio.mp3',
    ));

    final rootKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: rootKey,
        builder: (context, child) => DeviceSimulatorWrapper(
          child: Stack(
            fit: StackFit.expand,
            children: [
              child ?? const SizedBox.shrink(),
              GlobalFloatingAudioOverlay(navigatorKey: rootKey),
            ],
          ),
        ),
        home: const AudioStagePage(),
      ),
    );

    await tester.pumpAndSettle();

    // 严苛断言 1：界面上绝对不能残留任何原始 HTML 标签或引导动作词
    expect(find.textContaining('<small>'), findsNothing);
    expect(find.textContaining('<b>'), findsNothing);
    expect(find.textContaining('<font'), findsNothing);
    expect(find.textContaining('▶ 点击播放'), findsNothing);

    // 严苛断言 2：界面上绝对不能再存在“歌词微调”按钮
    expect(find.textContaining('歌词微调'), findsNothing);
  });

  testWidgets('多分辨率与极端小窗口下的 AudioStagePage 弹性无溢出渲染', (tester) async {
    final testSizes = [
      const Size(720, 480), // isWide 临界点
      const Size(800, 600), // 小型桌面窗口
      const Size(1024, 573), // 宽屏控制区
      const Size(1366, 768), // 常见笔记本
      const Size(390, 844), // iPhone 紧凑竖屏
      const Size(844, 390), // 手机横屏模式
    ];

    final audio = AudioService();
    await audio.playTrack(const AudioTrack(
      id: 'test_track_2',
      title:
          '"""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small> 晴天 - 周杰伦',
      artist: '周杰伦',
      url: 'https://example.com/audio2.mp3',
      lyric: '[00:00.00]测试歌词第一行\n[00:05.00]测试歌词第二行',
    ));

    final rootKey = GlobalKey<NavigatorState>();

    for (final size in testSizes) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootKey,
          builder: (context, child) => DeviceSimulatorWrapper(
            child: Stack(
              fit: StackFit.expand,
              children: [
                child ?? const SizedBox.shrink(),
                GlobalFloatingAudioOverlay(navigatorKey: rootKey),
              ],
            ),
          ),
          home: const AudioStagePage(),
        ),
      );

      await tester.pumpAndSettle();

      // 无论何种分辨率下，均不得产生 RenderFlex 溢出异常
      expect(tester.takeException(), isNull);
      expect(find.textContaining('<small>'), findsNothing);
      expect(find.textContaining('歌词微调'), findsNothing);
      final header = find.byKey(const ValueKey('audio_stage_track_header'));
      final lyric = find.byKey(const ValueKey('audio_stage_current_lyric'));
      final actions = find.byKey(const ValueKey('audio_stage_track_actions'));
      expect(header, findsOneWidget);
      expect(lyric, findsOneWidget);
      expect(actions, findsOneWidget);
      expect(
        (tester.getCenter(lyric).dx - tester.getCenter(header).dx).abs(),
        lessThanOrEqualTo(1),
      );
      expect(
        tester.getRect(actions).right,
        lessThanOrEqualTo(tester.getRect(header).right + 1),
      );
      expect(
        tester.getRect(actions).top,
        greaterThanOrEqualTo(tester.getRect(lyric).bottom - 1),
      );
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
