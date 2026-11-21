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
    const rawHtmlTitle = '""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small>';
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
  });
}
