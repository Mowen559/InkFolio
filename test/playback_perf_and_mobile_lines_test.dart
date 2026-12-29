import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_playback_clock.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/scroll_button_bar.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_episode_drawer_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_picker_sheet.dart';

void main() {
  group('Playback performance tuning & clock isolation', () {
    test('buildDeepCloudStreamingProperties returns bounded mobile vs desktop tuning', () {
      final mobileProps = buildDeepCloudStreamingProperties(isMobile: true, isWindows: false);
      final desktopProps = buildDeepCloudStreamingProperties(isMobile: false, isWindows: false);

      expect(mobileProps['hwdec'], 'auto-safe');
      expect(mobileProps['cache'], 'yes');
      expect(mobileProps['cache-pause-initial'], 'no');
      expect(mobileProps['cache-pause'], 'yes');
      expect(mobileProps['demuxer-max-bytes'], '64MiB');
      expect(desktopProps['demuxer-max-bytes'], '160MiB');
      expect(mobileProps['demuxer-lavf-probesize'], '1048576');
      expect(mobileProps['vd-lavc-fast'], 'yes');
      expect(mobileProps['demuxer-lavf-o'], contains('http_persistent=1'));
      expect(mobileProps['stream-lavf-o'], contains('reconnect=1'));
      expect(mobileProps['video-align-x'], '0');
      expect(mobileProps['video-align-y'], '0');
      expect(mobileProps['keepaspect'], 'yes');
    });

    test('MultiLineRaceWinner.isDirectlyPlayable short-circuits only resolved direct URLs', () {
      const directWinner = MultiLineRaceWinner(
        playUrl: 'https://cdn.example.com/live/index.m3u8',
        lineName: '极速线路1',
        isMultiLine: true,
      );
      const lazyWinner = MultiLineRaceWinner(
        playUrl: 'https://site.example.com/ep1@lazyRule=.js:input',
        lineName: '线路1',
        isMultiLine: true,
      );
      const singleLine = MultiLineRaceWinner(
        playUrl: 'https://cdn.example.com/live/index.m3u8',
        lineName: '默认线路',
        isMultiLine: false,
      );

      expect(directWinner.isDirectlyPlayable, isTrue);
      expect(lazyWinner.isDirectlyPlayable, isFalse);
      expect(singleLine.isDirectlyPlayable, isFalse);
    });

    test('PlayerPlaybackClock suppresses UI ticks when controls hidden and danmaku inactive', () {
      final clock = PlayerPlaybackClock();
      addTearDown(clock.dispose);

      var posNotifications = 0;
      var bufNotifications = 0;
      clock.position.addListener(() => posNotifications++);
      clock.buffer.addListener(() => bufNotifications++);

      const total = Duration(minutes: 20);
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      for (int i = 0; i < 120; i++) {
        clock.updatePosition(
          Duration(milliseconds: i * 100),
          totalDuration: total,
          danmakuActive: false,
          controlsVisible: false,
          canAutoNext: true,
          now: t0.add(Duration(milliseconds: i * 100)),
        );
        clock.updateBuffer(
          Duration(seconds: 30 + i),
          controlsVisible: false,
        );
      }

      expect(posNotifications, 0);
      expect(bufNotifications, 0);
      expect(clock.autoNextRemainingSeconds.value, -1);

      // Before the final 3s window countdown stays hidden (-1)
      clock.updatePosition(
        const Duration(minutes: 19, seconds: 50),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: false,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, -1);
      expect(posNotifications, 0);

      // Entering the final 3s window notifies autoNextRemainingSeconds without position storms
      clock.updatePosition(
        const Duration(minutes: 19, seconds: 57),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: false,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, 3);
      expect(posNotifications, 0);

      // Ceiling rounding avoids truncating 1.99s/1.50s down to 1s
      clock.updatePosition(
        const Duration(minutes: 19, seconds: 58, milliseconds: 10),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: false,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, 2);

      clock.updatePosition(
        const Duration(minutes: 19, seconds: 59, milliseconds: 200),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: false,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, 1);

      clock.updatePosition(
        total,
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: false,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, -1);

      // Revealing controls immediately syncs snapshot
      clock.syncVisibleControls(
        currentPosition: const Duration(minutes: 19, seconds: 50),
        currentDuration: total,
        currentBuffer: const Duration(minutes: 20),
      );
      expect(clock.position.value, const Duration(minutes: 19, seconds: 50));
      expect(posNotifications, 1);
      expect(bufNotifications, 1);

      // When controls visible (no danmaku), sub-second ticks coalesce to 1Hz
      clock.updatePosition(
        const Duration(minutes: 19, seconds: 50, milliseconds: 200),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: true,
        canAutoNext: true,
      );
      expect(posNotifications, 1);
      clock.updatePosition(
        const Duration(minutes: 19, seconds: 51, milliseconds: 50),
        totalDuration: total,
        danmakuActive: false,
        controlsVisible: true,
        canAutoNext: true,
      );
      expect(posNotifications, 2);
    });

    test('DanmakuView.selectActiveItems uses binary search window and respects maxVisible cap', () {
      final items = List<DanmakuItem>.generate(
        2000,
        (i) => DanmakuItem(
          time: i < 120 ? 100.0 + (i * 0.04) : i.toDouble(),
          text: '弹幕 #$i',
          color: Colors.white,
          mode: 1,
        ),
      )..sort((a, b) => a.time.compareTo(b.time));

      final active = DanmakuView.selectActiveItems(items, 105.0, windowSec: 6.0, maxVisible: 48);
      expect(active.length, 48);
      for (final item in active) {
        expect(item.time, greaterThanOrEqualTo(99.0));
        expect(item.time, lessThanOrEqualTo(105.0));
      }
    });
  });

  group('Mobile line layout & tap-target usability', () {
    test('ColTypeResolver widens narrow-screen text_4/text_5 line labels while keeping short episodes compact', () {
      final longLineSpan = ColTypeResolver.resolveResponsiveSpan(
        ArticleColType.text5,
        360,
        title: '极速超清秒播线路一',
      );
      final medLineSpan = ColTypeResolver.resolveResponsiveSpan(
        ArticleColType.text5,
        360,
        title: '蓝光高清1',
      );
      final shortEpSpan = ColTypeResolver.resolveResponsiveSpan(
        ArticleColType.text5,
        360,
        title: '第1集',
      );

      // 2 columns (1260) for >=9 char line labels on <390px, 3 columns (840) for 5-8 chars, 5 columns (504) for short episodes
      expect(longLineSpan, ColTypeResolver.gridCrossAxisCount ~/ 2);
      expect(medLineSpan, ColTypeResolver.gridCrossAxisCount ~/ 3);
      expect(shortEpSpan, ArticleColType.text5.spanCount * 42);
    });

    testWidgets('PlayerTrackPickerSheet renders 16 tracks on short mobile landscape without overflow and selects last track',
        (tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tracks = List<M3u8Track>.generate(
        16,
        (i) => M3u8Track(
          label: '超清秒播线路 ${i + 1}',
          url: 'https://cdn.example.com/line_${i + 1}.m3u8',
          bandwidth: 0,
        ),
      );
      M3u8Track? selected;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => PlayerTrackPickerSheet.show(
                  context: ctx,
                  tracks: tracks,
                  currentTrack: tracks.first,
                  onSelectTrack: (t) => selected = t,
                ),
                child: const Text('打开线路'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开线路'));
      await tester.pumpAndSettle();

      expect(find.text('共 16 条'), findsOneWidget);
      final lastOption = find.byKey(const ValueKey('player-track-option-15'));
      await tester.ensureVisible(lastOption);
      await tester.pumpAndSettle();
      await tester.tap(lastOption);
      await tester.pumpAndSettle();

      expect(selected?.url, 'https://cdn.example.com/line_16.m3u8');
    });

    testWidgets('ScrollButtonBar on narrow mobile expands many lines into tappable Wrap', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final items = List<RuleItem>.generate(
        10,
        (i) => RuleItem(
          title: '极速专线${i + 1}',
          url: 'https://example.com/line/${i + 1}',
          colType: ArticleColType.scrollButton,
        ),
      );
      RuleItem? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScrollButtonBar(
                group: items,
                onItemTap: (item) => tapped = item,
              ),
            ),
          ),
        ),
      );

      final expandBtn = find.byKey(const ValueKey('scroll-button-expand-toggle'));
      expect(expandBtn, findsOneWidget);
      await tester.tap(expandBtn);
      await tester.pumpAndSettle();

      expect(find.text('极速专线10'), findsOneWidget);
      await tester.tap(find.text('极速专线10'));
      await tester.pump();
      expect(tapped?.title, '极速专线10');
    });

    testWidgets('PlayerEpisodeBackupBar expands backup lines and allows selecting last line', (tester) async {
      final backups = List<Map<String, String>>.generate(
        7,
        (i) => {'name': '备用线路${i + 1}', 'url': 'https://cdn.example.com/backup_${i + 1}.m3u8'},
      );
      final episodes = [
        {
          'title': '第1集',
          'url': 'https://cdn.example.com/main.m3u8',
          'backupSources': jsonEncode(backups),
        },
      ];
      int? switchedIndex;
      String? switchedName;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: SizedBox(
              width: 320,
              child: PlayerEpisodeBackupBar(
                episodes: episodes,
                currentEpIndex: 0,
                currentBackupIndex: 0,
                onSwitchBackupLine: (idx, name, _) {
                  switchedIndex = idx;
                  switchedName = name;
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('展开全部'), findsOneWidget);
      await tester.tap(find.text('展开全部'));
      await tester.pumpAndSettle();

      final lastLine = find.byKey(const ValueKey('drawer-backup-line-7'));
      await tester.ensureVisible(lastLine);
      await tester.tap(lastLine);
      await tester.pump();

      expect(switchedIndex, 7);
      expect(switchedName, '备用线路7');
    });
  });
}
