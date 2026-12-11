import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_runtime_factory.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

MultiLineTabPayload _buildSyntheticPayload(int episodes, int lines) {
  final lineNames = List<String>.generate(lines, (l) => '线路${l + 1}');
  final lineLists = List<List<RuleItem>>.generate(lines, (l) {
    return List<RuleItem>.generate(episodes, (e) {
      final n = (e + 1).toString().padLeft(3, '0');
      return RuleItem(
        title: '$n 4K',
        colType: ArticleColType.flexButton,
        url: 'https://demo.invalid/l$l/ep$n.html@lazyRule=.js:"https://cdn.invalid/$l/$n.m3u8"',
      );
    });
  });
  return MultiLineTabPayload(lineNames: lineNames, lines: lineLists);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppSettings.debugVarWriterOverride = null;
    debugExecuteMediaActionOverride = null;
    debugExecuteMediaActionWithCancelOverride = null;
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
  });

  group('Detail multi-line freeze & startup hang regressions', () {
    test('restoreTouchedVariables writes only touched keys out of 600 snapshot entries', () async {
      final snapshot = <String, String>{
        for (int i = 0; i < 600; i++) 'DemoRule@k$i': 'v$i',
        'DemoRule@tab': '0',
      };
      final putCalls = <String, String>{};
      final clearCalls = <String>[];

      final ops = await MultiLineTabExtractor.restoreTouchedVariables(
        ruleTitle: 'DemoRule',
        snapshot: snapshot,
        touchedKeys: {'tab', 'tempScratch'},
        putVarOverride: (k, v) async => putCalls[k] = v,
        clearVarOverride: (k) async => clearCalls.add(k),
      );

      expect(ops, lessThanOrEqualTo(4));
      expect(putCalls['DemoRule@tab'], '0');
      expect(clearCalls, containsAll(['tempScratch', 'DemoRule@tempScratch']));
      expect(putCalls.length + clearCalls.length, ops);
    });

    test('JsEngineRuntimeFactory clears detail/erji module keys alongside home keys', () {
      for (final target in ['Main', 'home', 'erji', 'detail', 'sdetail', '二级', '详情']) {
        expect(JsEngineRuntimeFactory.clearModuleCachesScript, contains(target));
      }
    });

    test('257x7 viewport aggregation caches repeat rebuilds and fast playable scan skips full cluster', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('DemoCinema', true);
      addTearDown(() => AppSettings.instance.setRuleAggregationOverride('DemoCinema', null));

      final rule = HikerRule(id: 'demo_cinema', title: 'DemoCinema', url: 'https://demo.invalid');
      final payload = _buildSyntheticPayload(257, 7);
      final rawItems = <RuleItem>[
        RuleItem(title: 'Demo Series', desc: 'Synthetic intro', colType: ArticleColType.movie1, url: 'hiker://empty'),
        RuleItem(title: '•线路1', colType: ArticleColType.scrollButton, url: "hiker://empty@lazyRule=.js:putVar('tab','0')"),
        ...payload.lines.first,
      ];
      final frame = PageFrame(
        sessionId: 'f1',
        rule: rule,
        entry: 'detail',
        targetUrl: 'https://demo.invalid/detail/1',
        pageTitle: 'Demo Series',
        items: rawItems,
        multiLineData: payload,
      );

      expect(HomeInlinePlayerHost.hasAnyAutoPlayableEpisodeFast(rawItems), isTrue);
      expect(
        HomeInlinePlayerHost.hasAnyAutoPlayableEpisodeFast([
          RuleItem(title: '简介', colType: ArticleColType.text1, url: 'hiker://empty'),
        ]),
        isFalse,
      );

      final displayCopy1 = List<RuleItem>.of(rawItems);
      final first = HomeDetailAggregationHelper.prepareViewport(
        frame: frame,
        ruleTitle: 'DemoCinema',
        displayItems: displayCopy1,
        isCinemaDetail: true,
        canAggregate: true,
      );
      expect(first.episodeCount, 257);
      expect(first.potentialLines, 7);

      final sw = Stopwatch()..start();
      for (int i = 0; i < 20; i++) {
        final copy = List<RuleItem>.of(rawItems);
        final cached = HomeDetailAggregationHelper.prepareViewport(
          frame: frame,
          ruleTitle: 'DemoCinema',
          displayItems: copy,
          isCinemaDetail: true,
          canAggregate: true,
        );
        expect(identical(cached, first), isTrue);
      }
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(25));

      final target = await DetailAutoPlayResolver.resolveHomeFrameTarget(
        ruleTitle: 'DemoCinema',
        detailUrl: 'https://demo.invalid/detail/1',
        items: rawItems,
        multiLineAggregation: true,
        multiLineData: payload,
        precomputedFusedEpisodes: first.fusedEpisodes,
        historyLookupOverride: (_, __) async => null,
      );
      expect(target, isNotNull);
      expect(target!.episodes.length, 257);
      expect(
        MultiLineAggregator.peekCachedEpisodes(
          rawItems,
          enabled: true,
          multiLineData: payload,
        ),
        isNotNull,
      );
    });

    testWidgets('ColTypeSliverBuilder renders 257+ text3 & flexButton episodes lazily inside CustomScrollView', (tester) async {
      for (final col in [ArticleColType.text3, ArticleColType.flexButton]) {
        final items = List<RuleItem>.generate(
          257,
          (i) => RuleItem(
            title: 'EP${(i + 1).toString().padLeft(3, '0')}',
            colType: col,
            url: 'https://demo.invalid/v/${i + 1}.mp4',
          ),
        );
        final controller = ScrollController();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 420,
                height: 520,
                child: ColTypeSliverBuilder.buildPortalScrollView(
                  controller: controller,
                  horizontalPadding: 10,
                  verticalPadding: 6,
                  maxWidth: 420,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  items: items,
                  onItemTap: (_) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.byType(SingleChildScrollView), findsNothing);
        expect(find.text('EP001'), findsOneWidget);
        expect(find.text('EP257'), findsNothing);
        controller.dispose();
      }
    });

    test('MultiLineRacingEngine cancels losing slow lazyRule workers once fastest line wins', () async {
      final slowCancelled = Completer<void>();
      final slowGate = Completer<String?>();
      debugExecuteMediaActionWithCancelOverride = (url, cancelled) async {
        if (url.contains('fast')) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return 'https://cdn.invalid/fast.m3u8';
        }
        cancelled?.whenComplete(() {
          if (!slowCancelled.isCompleted) slowCancelled.complete();
          if (!slowGate.isCompleted) slowGate.complete(null);
        });
        return slowGate.future;
      };
      MultiLineRacingEngine.instance.debugHttpProbeOverride = (url, headers, cancelToken) async => (
        statusCode: 200,
        data: utf8.encode('#EXTM3U\n#EXTINF:4.0,\nseg0.ts\n'),
        contentType: 'application/vnd.apple.mpegurl',
      );

      final payload = jsonEncode({
        'names': ['极速线', '阻塞线'],
        'urls': [
          'https://fast.invalid/p@lazyRule=.js:1',
          'https://slow.invalid/p@lazyRule=.js:2',
        ],
      });

      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: payload,
        overallTimeoutMs: 2500,
      );
      expect(winner.playUrl, 'https://cdn.invalid/fast.m3u8');
      await slowCancelled.future.timeout(const Duration(milliseconds: 300));
    });

    test('PlayerTrackController.resolveFallbackTracksFastFirst cancels hanging workers on overallTimeout', () async {
      final req = Completer<void>();
      var cancelCount = 0;
      const tracks = [
        M3u8Track(label: 'Line1', url: 'https://hang1.invalid/p@lazyRule=.js:1', bandwidth: 0),
        M3u8Track(label: 'Line2', url: 'https://hang2.invalid/p@lazyRule=.js:2', bandwidth: 0),
      ];

      final sw = Stopwatch()..start();
      final res = await PlayerTrackController.resolveFallbackTracksFastFirst(
        initialTracks: tracks,
        request: req,
        isCurrentEpisode: (r) => !r.isCompleted,
        failedTrackUrls: <String>{},
        overallTimeout: const Duration(milliseconds: 60),
        resolveTrack: (_, __) async => const [],
        resolveTrackWithCancel: (track, request, cancelled) async {
          final done = Completer<List<M3u8Track>>();
          cancelled.whenComplete(() {
            cancelCount++;
            if (!done.isCompleted) done.complete(const []);
          });
          return done.future;
        },
      );
      sw.stop();

      expect(res, isNull);
      expect(sw.elapsedMilliseconds, lessThan(400));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(cancelCount, 2);
    });

    test('PlayerStallWatchdog triggers hardStallFailover on startup first-frame hang even when !isPlaying', () {
      final watchdog = PlayerStallWatchdog(startupTimeout: const Duration(seconds: 10));
      final t0 = DateTime(2026, 11, 28, 15, 0, 0);
      watchdog.resetForNewEpisode(t0);

      // 正在解析中不触发误报
      expect(
        watchdog.evaluate(
          isBuffering: true,
          isPlaying: false,
          isInitialized: false,
          hasRenderedFirstFrame: false,
          isResolving: true,
          isRecovering: false,
          isSeeking: false,
          position: Duration.zero,
          now: t0.add(const Duration(seconds: 12)),
        ),
        StallRecoveryAction.none,
      );

      // 解析完毕开始开流，但 !isPlaying 且一直未渲染首帧 -> 启动期 3s 不误报，超过 10s 触发 hardStallFailover
      expect(
        watchdog.evaluate(
          isBuffering: true,
          isPlaying: false,
          isInitialized: true,
          hasRenderedFirstFrame: false,
          isResolving: false,
          isRecovering: false,
          isSeeking: false,
          position: Duration.zero,
          now: t0.add(const Duration(seconds: 13)),
        ),
        StallRecoveryAction.none,
      );
      expect(
        watchdog.evaluate(
          isBuffering: true,
          isPlaying: false,
          isInitialized: true,
          hasRenderedFirstFrame: false,
          isResolving: false,
          isRecovering: false,
          isSeeking: false,
          position: Duration.zero,
          now: t0.add(const Duration(seconds: 24)),
        ),
        StallRecoveryAction.hardStallFailover,
      );

      // 正常暂停态（首帧已渲染 + !isPlaying）不触发超时切线
      watchdog.markRecoveryTriggered(t0.add(const Duration(seconds: 24)));
      expect(
        watchdog.evaluate(
          isBuffering: false,
          isPlaying: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolving: false,
          isRecovering: false,
          isSeeking: false,
          position: const Duration(seconds: 30),
          now: t0.add(const Duration(seconds: 40)),
        ),
        StallRecoveryAction.none,
      );
    });

    test('HomeDetailAggregationHelper holds reveal while loading or probing Tabs with aggregation enabled', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('DemoAggGate', true);
      addTearDown(() => AppSettings.instance.setRuleAggregationOverride('DemoAggGate', null));

      final rule = HikerRule(id: 'demo_gate', title: 'DemoAggGate', url: 'https://demo.invalid');
      final rawItems = [
        RuleItem(title: '•线1', colType: ArticleColType.scrollButton, url: "hiker://empty@lazyRule=.js:putVar('t','0')"),
        RuleItem(title: '001 4K', colType: ArticleColType.text3, url: 'https://demo.invalid/1.mp4'),
      ];
      final pendingFrame = PageFrame(
        sessionId: 'gate_1',
        rule: rule,
        entry: 'detail',
        targetUrl: 'https://demo.invalid/detail/1',
        pageTitle: 'Demo',
        items: rawItems,
        isLoading: true,
      );

      // 首线可播剧集就绪后（哪怕正在后台探测 Tab 或仍在加载尾部），不得继续锁死转圈门禁
      expect(
        HomeDetailAggregationHelper.shouldHoldDetailLoadingForAggregation(
          rule: rule,
          frame: pendingFrame,
          isFullscreenWebview: false,
        ),
        isFalse,
      );
      expect(
        HomeDetailAggregationHelper.shouldHoldPortalGridForAggregation(
          rule: rule,
          frame: pendingFrame,
          canPopStack: true,
          isFullscreenWebview: false,
          hasActiveInlinePlayer: false,
          effectiveLoading: true,
          isTabProbing: true,
        ),
        isFalse,
      );
      // 尚未获得首线剧集（空列表或仅简介无剧集）时，仍保持加载门禁
      final emptyLoadingFrame = pendingFrame.copyWith(items: const []);
      expect(
        HomeDetailAggregationHelper.shouldHoldPortalGridForAggregation(
          rule: rule,
          frame: emptyLoadingFrame,
          canPopStack: true,
          isFullscreenWebview: false,
          hasActiveInlinePlayer: false,
          effectiveLoading: true,
          isTabProbing: false,
        ),
        isTrue,
      );

      final readyFrame = pendingFrame.copyWith(
        isLoading: false,
        multiLineData: _buildSyntheticPayload(3, 7),
      );
      expect(
        HomeDetailAggregationHelper.shouldHoldPortalGridForAggregation(
          rule: rule,
          frame: readyFrame,
          canPopStack: true,
          isFullscreenWebview: false,
          hasActiveInlinePlayer: false,
          effectiveLoading: false,
          isTabProbing: false,
        ),
        isFalse,
      );
    });

    test('MultiLineTabExtractor sandbox probe collects all 7 dynamic Tab lines without 5-tab truncation', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('Demo7LineTab', true);
      addTearDown(() async {
        await AppSettings.instance.setRuleAggregationOverride('Demo7LineTab', null);
      });

      const detailCode = r'''
js:
var active = getMyVar('Demo7LineTab@tab', '0');
var d = [];
for (var i = 0; i < 7; i++) {
  d.push({
    title: (String(i) === active ? '•' : '') + '线路' + (i + 1),
    col_type: 'scroll_button',
    url: "hiker://empty@lazyRule=.js:putVar('Demo7LineTab@tab', '" + i + "'); 'toast://ok'"
  });
}
d.push({
  title: '001 4K',
  col_type: 'text_3',
  url: 'https://demo.invalid/stream/l' + active + '/1.m3u8'
});
setResult(d);
''';
      final rule = HikerRule(
        id: 'demo_7line_tab',
        title: 'Demo7LineTab',
        url: 'https://demo.invalid',
        detailFindRule: detailCode,
      );
      final initialItems = [
        for (int i = 0; i < 7; i++)
          RuleItem(
            title: '${i == 0 ? "•" : ""}线路${i + 1}',
            colType: ArticleColType.scrollButton,
            url: "hiker://empty@lazyRule=.js:putVar('Demo7LineTab@tab', '$i'); 'toast://ok'",
          ),
        RuleItem(title: '001 4K', colType: ArticleColType.text3, url: 'https://demo.invalid/stream/l0/1.m3u8'),
      ];

      final payload = await MultiLineTabExtractor.extractIfNeeded(
        rule: rule,
        targetUrl: 'https://demo.invalid/vod/7lines',
        items: initialItems,
        detailCode: detailCode,
        storageLookupOverride: (_) async => const [],
      );

      expect(payload, isNotNull);
      expect(payload!.lineCount, 7);
    });
  });
}
