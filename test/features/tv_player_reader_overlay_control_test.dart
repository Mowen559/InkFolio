import 'package:deepcloud_mobile/core/audio/audio_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/player/floating_overlay_focus_bridge.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_stage_more_sheet.dart';
import 'package:deepcloud_mobile/presentation/components/audio/lyric_match_sheet.dart';
import 'package:deepcloud_mobile/presentation/components/audio/playlist_drawer.dart';
import 'package:deepcloud_mobile/presentation/components/audio/sleep_timer_dialog.dart';
import 'package:deepcloud_mobile/presentation/components/global_audio_bar.dart';
import 'package:deepcloud_mobile/presentation/components/title_bar_media_actions.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/video_pip_controls_overlay.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';
import 'package:deepcloud_mobile/presentation/pages/comic_reader_page.dart';
import 'package:deepcloud_mobile/presentation/pages/novel_reader_page.dart';
import 'package:deepcloud_mobile/presentation/pages/txt_reader_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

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
    await testDb.close();
  });

  tearDown(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    FloatingOverlayFocusBridge.instance.releaseToPageFocus();
    GlobalAudioService.instance.isStageOpen = false;
  });

  group('音乐播放器 UI 收纳与 TV 全链路遥控适配', () {
    testWidgets('顶栏移除倍速/定时/下载并由右下角竖向三点收纳进 AudioStageMoreSheet', (tester) async {
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = GlobalAudioService.instance;
      await audio.setPlaybackRate(1.0);
      await tester.runAsync(() async {
        await audio.playTrack(const AudioTrack(
          id: 'music_overflow_1',
          title: '夜曲',
          artist: '周杰伦',
          url: 'https://example.com/yequ.mp3',
        ));
      });

      await tester.pumpWidget(
        const MaterialApp(home: AudioStagePage()),
      );
      await tester.pumpAndSettle();

      // 顶栏 AppBar 不应再平铺 1.0x / timer / download 三个红框按钮
      final appBar = find.byType(AppBar);
      expect(find.descendant(of: appBar, matching: find.text('1.0x')), findsNothing);
      expect(find.descendant(of: appBar, matching: find.byIcon(Icons.timer_outlined)), findsNothing);
      expect(find.descendant(of: appBar, matching: find.byIcon(Icons.download_for_offline_outlined)), findsNothing);

      // 底部传输栏右侧应出现竖向三个点按钮，位于 forward_10 右侧
      final moreBtn = find.byKey(const Key('audio_stage_more_button'));
      final fwdBtn = find.byIcon(Icons.forward_10_rounded);
      expect(moreBtn, findsOneWidget);
      expect(tester.getCenter(moreBtn).dx, greaterThan(tester.getCenter(fwdBtn).dx));

      // 点击更多按钮展开 AudioStageMoreSheet，验证三项功能完整收纳在内且可切倍速
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();

      expect(find.byType(AudioStageMoreSheet), findsOneWidget);
      expect(find.text('离线缓存当前音轨'), findsOneWidget);
      expect(find.text('睡眠定时关闭'), findsOneWidget);
      expect(find.text('歌词匹配与时间校准'), findsOneWidget);
      expect(find.byKey(const Key('audio_speed_slider')), findsOneWidget);

      final slider = tester.widget<Slider>(find.byKey(const Key('audio_speed_slider')));
      slider.onChanged?.call(1.5);
      await tester.pumpAndSettle();
      expect(audio.playbackRate, closeTo(1.5, 0.01));
    });

    testWidgets('TV 模式下音乐大舞台 D-Pad 导航与 ContextMenu 唤起更多面板及子面板焦点验证', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = GlobalAudioService.instance;
      await tester.runAsync(() async {
        await audio.playTrack(const AudioTrack(
          id: 'music_tv_1',
          title: '晴天',
          artist: '周杰伦',
          url: 'https://example.com/qingtian.mp3',
        ));
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: Size(1280, 720), navigationMode: NavigationMode.directional),
            child: AudioStagePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 初始焦点自动落在播放/暂停核心大圆钮上
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'audio_transport_3');

      // 2. 右移焦点：播放 -> 下一曲 -> 快进 -> 更多三点按钮
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'audio_transport_6');

      // 3. 回车打开 AudioStageMoreSheet，再按 Escape 关闭
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(AudioStageMoreSheet), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AudioStageMoreSheet), findsNothing);

      // 4. 按遥控器 Menu 键直接弹出更多面板
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.byType(AudioStageMoreSheet), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // 5. PlaylistDrawer / SleepTimerDialog / LyricMatchSheet 内部均使用 TvFocusable 且可响应 Escape
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlaylistDrawer(audio: audio),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(PlaylistDrawer), matching: find.byType(TvFocusable)), findsWidgets);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SleepTimerDialog(audio: audio),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SleepTimerDialog), matching: find.byType(TvFocusable)), findsWidgets);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => LyricMatchSheet.show(ctx, audio),
                child: const Text('打开歌词匹配'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开歌词匹配'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.byType(TvFocusable)), findsWidgets);
    });
  });

  group('小说 / TXT / 漫画阅读器 TV 遥控器全功能测试', () {
    testWidgets('NovelReaderPage 支持方向键切章、OK 呼出控制面板及 Esc 收起', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: NovelReaderPage(
            bookTitle: '测试小说',
            chapterTitle: '第1章 起风',
            initialContent: '第一章正文内容示例。',
            chapters: [
              {'title': '第1章 起风', 'url': ''},
              {'title': '第2章 破局', 'url': ''},
            ],
            initialChapterIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 / 2'), findsOneWidget);

      // 按右键切换至第2章
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);

      // 按左键返回第1章
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);

      // 按 Enter 呼出控制面板并自动聚焦顶部返回按钮
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byTooltip('返回'), findsOneWidget);
      expect(find.descendant(of: find.byType(NovelReaderPage), matching: find.byType(TvFocusable)), findsWidgets);

      // 按 Escape 仅收起控制面板而非退出页面
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(NovelReaderPage), findsOneWidget);
    });

    testWidgets('TxtReaderPage 支持方向键切换章节与呼出底部排版栏', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: TxtReaderPage(
            title: '全本TXT测试',
            initialText: '第1章 初见\n这里是第一章内容。\n\n第2章 重逢\n这里是第二章内容。',
          ),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('1 / 2'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('100.0%'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(TxtReaderPage), findsOneWidget);
    });

    testWidgets('ComicReaderPage 支持方向键切话与呼出/关闭上下控制台', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: ComicReaderPage(
            comicTitle: '测试漫画',
            episodeTitle: '第1话',
            images: [],
            episodes: [
              {'title': '第1话', 'url': ''},
              {'title': '第2话', 'url': ''},
            ],
            initialEpisodeIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 控制栏初始隐藏，按右键切到第2话后按 Enter 显示控制台校验
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.text('第 2 / 2 话'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('第 2 / 2 话'), findsNothing);
      expect(find.byType(ComicReaderPage), findsOneWidget);
    });
  });

  group('全局悬浮音频条跨路由 TV 遥控焦点桥接测试', () {
    testWidgets('F9 切入 GlobalAudioBar 控制并可方向键导航、Escape 无损返还焦点', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = GlobalAudioService.instance;
      await tester.runAsync(() async {
        await audio.playTrack(const AudioTrack(
          id: 'bridge_track_1',
          title: '七里香',
          artist: '周杰伦',
          url: 'https://example.com/qlx.mp3',
        ));
      });

      final navKey = GlobalKey<NavigatorState>();
      final homeBtnNode = FocusNode(debugLabel: 'home_primary_btn');
      addTearDown(homeBtnNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (context, child) => FloatingOverlayFocusHost(
            navigatorChild: child ?? const SizedBox.shrink(),
            overlays: [
              GlobalFloatingAudioOverlay(navigatorKey: navKey),
            ],
          ),
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                focusNode: homeBtnNode,
                autofocus: true,
                onPressed: () {},
                child: const Text('首页焦点按钮'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(homeBtnNode.hasPrimaryFocus, isTrue);
      expect(FloatingOverlayFocusBridge.instance.isAudioFocused, isFalse);

      // 1. 按下 F9（或未消费的 Menu 键）切入悬浮音频遥控态
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();

      expect(FloatingOverlayFocusBridge.instance.isAudioFocused, isTrue);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini_audio_play');

      // 2. 在悬浮音频条内右键切换至下一曲、再右键切换至关闭按钮
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini_audio_next');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini_audio_close');

      // 3. 按 Escape 退出悬浮控制态，精准归还焦点至底层首页按钮且不销毁页面
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(FloatingOverlayFocusBridge.instance.isAudioFocused, isFalse);
      expect(homeBtnNode.hasPrimaryFocus, isTrue);
      expect(find.text('首页焦点按钮'), findsOneWidget);
    });

    testWidgets('TV 顶栏 TitleBarMediaActions 遥控浮窗入口点击后可聚焦至 GlobalAudioBar', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final audio = GlobalAudioService.instance;
      await tester.runAsync(() async {
        await audio.playTrack(const AudioTrack(
          id: 'bridge_track_titlebar',
          title: '青花瓷',
          artist: '周杰伦',
          url: 'https://example.com/qhc.mp3',
        ));
      });

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (context, child) => FloatingOverlayFocusHost(
            navigatorChild: child ?? const SizedBox.shrink(),
            overlays: [GlobalFloatingAudioOverlay(navigatorKey: navKey)],
          ),
          home: Scaffold(
            appBar: AppBar(actions: const [TitleBarMediaActions(isTv: true)]),
            body: const Center(child: Text('Body')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final focusEntryBtn = find.byKey(const Key('titlebar_audio_focus_btn'));
      expect(focusEntryBtn, findsOneWidget);

      await tester.tap(focusEntryBtn);
      await tester.pumpAndSettle();

      expect(FloatingOverlayFocusBridge.instance.isAudioFocused, isTrue);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'mini_audio_play');
    });

    testWidgets('VideoPipControlsOverlay 支持 TV D-Pad 上下行与左右键网格导航操作', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final cornerNode = FocusNode(debugLabel: 'pip_corner');
      final restoreNode = FocusNode(debugLabel: 'pip_restore');
      final closeNode = FocusNode(debugLabel: 'pip_close');
      final rewindNode = FocusNode(debugLabel: 'pip_rewind');
      final playNode = FocusNode(debugLabel: 'pip_play_pause');
      final forwardNode = FocusNode(debugLabel: 'pip_forward');
      addTearDown(() {
        for (final n in [cornerNode, restoreNode, closeNode, rewindNode, playNode, forwardNode]) {
          n.dispose();
        }
      });

      int cycled = 0;
      int toggled = 0;
      int restored = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 288,
                height: 162,
                child: VideoPipControlsOverlay(
                  title: '测试剧集 - 第1集',
                  progress: 0.4,
                  isPlaying: true,
                  isCompact: false,
                  isTv: true,
                  cornerFocusNode: cornerNode,
                  restoreFocusNode: restoreNode,
                  closeFocusNode: closeNode,
                  rewindFocusNode: rewindNode,
                  playPauseFocusNode: playNode,
                  forwardFocusNode: forwardNode,
                  onCycleCorner: () => cycled++,
                  onRestoreFullPlayer: () => restored++,
                  onClosePip: () {},
                  onTogglePlayPause: () => toggled++,
                  onSeekBack: () {},
                  onSeekForward: () {},
                  onButtonKey: ({required bool isTopRow, required int index, required KeyEvent event}) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    final topRow = [cornerNode, restoreNode, closeNode];
                    final midRow = [rewindNode, playNode, forwardNode];
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp && !isTopRow) {
                      topRow[index].requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      final row = isTopRow ? topRow : midRow;
                      row[(index + 1) % row.length].requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      playNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(toggled, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(restoreNode.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(restored, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(closeNode.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(cornerNode.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(cycled, 1);
    });

    test('VideoPipManager 支持安全边界 seekRelative 调用', () async {
      // 无活跃 session 时不抛异常
      await VideoPipManager.instance.seekRelative(const Duration(seconds: 10));
      expect(VideoPipManager.instance.hasActivePip, isFalse);
    });
  });
}
