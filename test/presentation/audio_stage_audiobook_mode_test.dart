import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/audio/audio_service.dart';
import 'package:deepcloud_mobile/core/player/audiobook_prefs_helper.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_stage_controls_panel.dart';
import 'package:deepcloud_mobile/presentation/components/audio/playlist_drawer.dart';

void main() {
  testWidgets('AudioStageControlsPanel 在听书模式展示 ±15s/+30s 与独立状态条，Radio 模式隐藏进度条展示 LIVE',
      (tester) async {
    final audio = AudioService.instance;
    final focusNodes = List.generate(7, (_) => FocusNode());
    final sliderNode = FocusNode();

    addTearDown(() async {
      for (final n in focusNodes) {
        n.dispose();
      }
      sliderNode.dispose();
      audio.seedStateForTest(track: null, playlist: const []);
    });

    const bookTrack = AudioTrack(
      id: 'ab_1',
      title: '第1章 缘起',
      artist: '演播员',
      url: 'https://example.com/1.mp3',
      audioMode: AudioMode.audiobook,
      isAudiobook: true,
      bookId: 'book_ui_test',
      skipIntroSec: 12,
      skipOutroSec: 18,
    );
    audio.seedStateForTest(
      track: bookTrack,
      playlist: [bookTrack],
      playbackRate: 1.5,
      bookPrefs: const AudiobookPrefs(playbackRate: 1.5, skipIntroSec: 12, skipOutroSec: 18),
      duration: const Duration(minutes: 10),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AudioStageTrackHeader(track: bookTrack, audio: audio),
              AudioStageSeekBar(audio: audio, focusNode: sliderNode),
              AudioStageTransportBar(
                audio: audio,
                isTv: false,
                focusNodes: focusNodes,
                onOpenMore: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('audiobook_quick_action_bar')), findsOneWidget);
    expect(find.text('1.50x 记忆'), findsOneWidget);
    expect(find.text('跳过 12s/18s'), findsOneWidget);
    expect(find.byTooltip('回退 15 秒'), findsOneWidget);
    expect(find.byTooltip('快进 30 秒'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    // 切换为 Radio Live 电台模式 -> 隐藏 Slider，显示 LIVE 状态条
    const radioTrack = AudioTrack(
      id: 'radio_1',
      title: '深夜广播',
      artist: 'FM 直播',
      url: 'https://example.com/live.m3u8',
      audioMode: AudioMode.radio,
      isLive: true,
    );
    audio.seedStateForTest(track: radioTrack, playlist: [radioTrack]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AudioStageSeekBar(audio: audio, focusNode: sliderNode),
              AudioStageTransportBar(
                audio: audio,
                isTv: false,
                focusNodes: focusNodes,
                onOpenMore: () {},
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('radio_live_indicator_bar')), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('PlaylistDrawer 对超过 100 集的听书目录渲染百章区间标签并支持区间切换', (tester) async {
    final chapters = List<AudioTrack>.generate(
      230,
      (i) => AudioTrack(
        id: 'ch_$i',
        title: '第${i + 1}章 章节测试',
        url: 'https://example.com/$i.mp3',
        audioMode: AudioMode.audiobook,
        isAudiobook: true,
        bookId: 'test_book_230',
        chapterIndex: i,
      ),
    );

    final audio = AudioService.instance;
    addTearDown(() => audio.seedStateForTest(track: null, playlist: const []));
    audio.seedStateForTest(track: chapters[0], playlist: chapters, currentIndex: 0);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaylistDrawer(audio: audio),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audiobook_chapter_range_bar')), findsOneWidget);
    expect(find.text('1-100'), findsOneWidget);
    expect(find.text('101-200'), findsOneWidget);
    expect(find.text('201-230'), findsOneWidget);

    await tester.tap(find.text('201-230'));
    await tester.pumpAndSettle();
    expect(find.text('第201章 章节测试'), findsOneWidget);
  });
}
