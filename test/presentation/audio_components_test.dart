import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/presentation/components/audio/vinyl_turntable.dart';
import 'package:deepcloud_mobile/presentation/components/audio/lyric_stream_view.dart';
import 'package:deepcloud_mobile/presentation/components/audio/playlist_drawer.dart';
import 'package:deepcloud_mobile/presentation/components/global_audio_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  group('音频播放器 UI 组件测试', () {
    testWidgets('VinylTurntable 正常渲染唱片与唱针', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: VinylTurntable(isPlaying: true, size: 240),
          ),
        ),
      );

      expect(find.byType(VinylTurntable), findsOneWidget);
    });

    testWidgets('LyricStreamView 空歌词占位与多行歌词渲染', (tester) async {
      // 1. 空歌词时展示倾听旋律
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LyricStreamView(lyrics: [], currentIndex: -1),
          ),
        ),
      );
      expect(find.textContaining('倾听旋律'), findsOneWidget);

      // 2. 传入歌词行列表
      const lyrics = [
        LyricLine(time: Duration(seconds: 1), text: '歌词第 1 句'),
        LyricLine(time: Duration(seconds: 3), text: '歌词第 2 句'),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LyricStreamView(lyrics: lyrics, currentIndex: 0),
          ),
        ),
      );

      expect(find.text('歌词第 1 句'), findsOneWidget);
      expect(find.text('歌词第 2 句'), findsOneWidget);
    });

    testWidgets('PlaylistDrawer 展示播放队列', (tester) async {
      final audio = AudioService();
      audio.clearQueue();
      audio.addToQueue(const AudioTrack(
        id: 't_demo',
        title: '测试有声剧',
        artist: '主播老张',
        url: 'https://example.com/audio.mp3',
        isAudiobook: true,
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlaylistDrawer(audio: audio),
          ),
        ),
      );

      expect(find.text('测试有声剧'), findsOneWidget);
      expect(find.text('主播老张'), findsOneWidget);
    });

    testWidgets('AudioStagePage 宽屏与标准屏幕渲染无溢出', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = AudioService();
      // 使用带完整曲目信息的真实播放初始化
      audio.setLyric('');
      await audio.playTrack(const AudioTrack(
        id: 't_demo2',
        title: '清晨音乐台',
        artist: '生活需要音乐',
        url: 'https://example.com/audio2.mp3',
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              const AudioStagePage(),
              Positioned(
                right: 16,
                bottom: 12,
                width: 380,
                child: GlobalAudioBar(),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('清晨音乐台'), findsWidgets);
    });
  });
}
