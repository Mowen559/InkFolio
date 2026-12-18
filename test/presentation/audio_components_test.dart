import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/audio/audio_service.dart' show GlobalAudioService;
import 'package:deepcloud_mobile/presentation/components/audio/vinyl_turntable.dart';
import 'package:deepcloud_mobile/presentation/components/audio/lyric_stream_view.dart';
import 'package:deepcloud_mobile/presentation/components/audio/playlist_drawer.dart';
import 'package:deepcloud_mobile/presentation/components/global_audio_bar.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  late Database testDb;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    testDb = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(testDb);
  });

  tearDownAll(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await testDb.close();
  });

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
        const MaterialApp(
          home: Stack(
            children: [
              AudioStagePage(),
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

    testWidgets('大舞台收起与全局悬浮胶囊还原防拉伸与防溢出回归测试', (tester) async {
      tester.view.physicalSize = const Size(1024, 576);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = GlobalAudioService.instance;
      await audio.playTrack(const AudioTrack(
        id: 'test_track_yequ',
        title: '夜曲',
        artist: '周杰伦',
        url: 'https://example.com/yequ.mp3',
      ));

      final rootNavKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavKey,
          builder: (context, child) => Stack(
            fit: StackFit.expand,
            children: [
              child ?? const SizedBox.shrink(),
              GlobalFloatingAudioOverlay(navigatorKey: rootNavKey),
            ],
          ),
          home: Scaffold(
            appBar: AppBar(title: const Text('音乐馆')),
            body: const Center(child: Text('主界面内容')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 验证未抛出任何 No Overlay / Tooltip 异常
      expect(tester.takeException(), isNull);

      final barFinder = find.byType(GlobalAudioBar);
      expect(barFinder, findsOneWidget);

      final initialBox = tester.renderObject<RenderBox>(barFinder);
      expect(initialBox.size.height, lessThanOrEqualTo(84.0));

      // 点击打开大舞台
      await tester.tap(barFinder);
      await tester.pumpAndSettle();
      expect(find.byType(AudioStagePage), findsOneWidget);

      // 返回（收起）
      rootNavKey.currentState!.pop();
      await tester.pumpAndSettle();

      // 验证收起后胶囊正常还原且高度未失控膨胀，零异常
      expect(tester.takeException(), isNull);
      expect(find.byType(GlobalAudioBar), findsOneWidget);
      final afterBox = tester.renderObject<RenderBox>(find.byType(GlobalAudioBar));
      expect(afterBox.size.height, lessThanOrEqualTo(84.0));
    });

    testWidgets('TV 模式下大舞台与音频悬浮条遥控器焦点及按键交互验证', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
      });

      final audio = GlobalAudioService.instance;
      // 设置音轨信息 (无底层硬件环境纯数据态)
      audio.setLyric('[00:01.00]海浪声声\n[00:03.00]夜曲悠扬');

      await tester.pumpWidget(
        const MaterialApp(
          home: AudioStagePage(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 验证大舞台内核心按钮（返回、播放控制组）均由 TvFocusable 承载
      final stageFocusables = find.descendant(
        of: find.byType(AudioStagePage),
        matching: find.byType(TvFocusable),
      );
      expect(stageFocusables, findsWidgets);

      // 2. 模拟 TV 遥控器 Space/MediaPlayPause 键事件正常派发无异常抛出
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 3. 验证悬浮条具备 TvFocusable 且包含 4 个焦点控制节点
      audio.isStageOpen = false;
      await audio.playTrack(const AudioTrack(
        id: 'tv_bar_track',
        title: '夜曲',
        artist: '周杰伦',
        url: 'https://example.com/yequ_bar.mp3',
      ));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GlobalAudioBar(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final focusables = find.descendant(
        of: find.byType(GlobalAudioBar),
        matching: find.byType(TvFocusable),
      );
      // 包含外层条框、播放暂停、下一曲、关闭按钮
      expect(focusables, findsAtLeastNWidgets(4));
    });

    testWidgets('DeepCloudTitleBar 返回按钮在各端均具备 TvFocusable 焦点能力', (tester) async {
      bool backTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: DeepCloudTitleBar(
              title: '周杰伦',
              onBackTap: () => backTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 验证顶栏中的返回按钮已由 TvFocusable 承载
      final backFocusable = find.descendant(
        of: find.byType(DeepCloudTitleBar),
        matching: find.byType(TvFocusable),
      );
      expect(backFocusable, findsWidgets);

      await tester.tap(backFocusable.first);
      await tester.pumpAndSettle();
      expect(backTapped, isTrue);
    });

    testWidgets('桌面端悬浮音频条无祖先 Overlay 悬停不触发 No Overlay 99958px 溢出，且异常状态可读展示', (tester) async {
      final audio = GlobalAudioService.instance;
      audio.isStageOpen = false;
      await audio.playTrack(const AudioTrack(
        id: 'desktop_hover_guard',
        title: '晴天',
        artist: '周杰伦',
        url: 'https://example.com/qingtian.mp3',
      ));

      final rootNavKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavKey,
          builder: (context, child) => Stack(
            fit: StackFit.expand,
            children: [
              child ?? const SizedBox.shrink(),
              GlobalFloatingAudioOverlay(navigatorKey: rootNavKey),
            ],
          ),
          home: const Scaffold(body: SizedBox.shrink()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.descendant(of: find.byType(GlobalAudioBar), matching: find.byType(Tooltip)), findsNothing);
      expect(find.byType(ErrorWidget), findsNothing);

      final desktopLyricBtn = find.byKey(const Key('mini_audio_desktop_lyric'));
      if (desktopLyricBtn.evaluate().isNotEmpty) {
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(gesture.removePointer);
        await gesture.addPointer(location: Offset.zero);
        await tester.pump();
        await gesture.moveTo(tester.getCenter(desktopLyricBtn));
        await tester.pump(const Duration(seconds: 2));
      }

      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.renderObject<RenderBox>(find.byType(GlobalAudioBar)).size.height, lessThanOrEqualTo(84.0));
    });
  });
}
