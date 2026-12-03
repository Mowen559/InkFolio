import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/scroll_button_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/aggregation_settings_section.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/rule_aggregation_manager_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleRules = [
    HikerRule(id: 'r1', title: '极速影院', url: 'https://v1.example', group: '影视', colType: 'movie_3'),
    HikerRule(id: 'r2', title: '新番动漫', url: 'https://v2.example', group: '动漫', colType: 'movie_3'),
    HikerRule(id: 'r3', title: '起点小说', url: 'https://n1.example', group: '小说', type: 'read', colType: 'text_1'),
    HikerRule(id: 'r4', title: '工具箱', url: 'https://t1.example', group: '工具', type: 'tool', colType: 'icon_4'),
    HikerRule(id: 'r5', title: '网盘搜索', url: 'https://p1.example', group: '网盘', colType: 'movie_1_left_pic'),
  ];

  final screenshotLikeItems = [
    RuleItem(title: '不为人知的故事', desc: '剧情简介...', img: 'https://img.example/poster.jpg', colType: ArticleColType.movie1VerticalPic),
    RuleItem(title: '::剧情简介展开:', desc: '文物修复师...', url: 'hiker://empty', colType: ArticleColType.text1),
    RuleItem(title: '▸ 播放线路', url: 'hiker://empty', colType: ArticleColType.text1),
    RuleItem(title: '高码云', url: 'hiker://empty@lazyRule=.js:putVar("line","0");refreshPage(false)', colType: ArticleColType.scrollButton),
    RuleItem(title: '• 联通云', url: 'hiker://empty@lazyRule=.js:putVar("line","1");refreshPage(false)', colType: ArticleColType.scrollButton),
    RuleItem(title: '移动云', url: 'hiker://empty@lazyRule=.js:putVar("line","2");refreshPage(false)', colType: ArticleColType.scrollButton),
    RuleItem(title: '天翼云', url: 'hiker://empty@lazyRule=.js:putVar("line","3");refreshPage(false)', colType: ArticleColType.scrollButton),
    RuleItem(title: '👆 共 4 集 · 正序 ⇅ 点击切换', url: 'hiker://empty', colType: ArticleColType.flexButton),
    RuleItem(title: '01-4K', url: 'https://unicom.example/01.m3u8', colType: ArticleColType.text4),
    RuleItem(title: '02-4K', url: 'https://unicom.example/02.m3u8', colType: ArticleColType.text4),
    RuleItem(title: '03-4K', url: 'https://unicom.example/03.m3u8', colType: ArticleColType.text4),
    RuleItem(title: '04-4K', url: 'https://unicom.example/04.m3u8', colType: ArticleColType.text4),
    RuleItem(title: '猜你喜欢', url: 'hiker://empty', colType: ArticleColType.text1),
  ];

  final tabPayload = MultiLineTabPayload(
    lineNames: const ['高码云', '联通云', '移动云', '天翼云'],
    lines: [
      [
        RuleItem(title: '01-4K', url: 'https://gaoma.example/01.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '02-4K', url: 'https://gaoma.example/02.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '03-4K', url: 'https://gaoma.example/03.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '04-4K', url: 'https://gaoma.example/04.m3u8', colType: ArticleColType.text4),
      ],
      [
        RuleItem(title: '01-4K', url: 'https://unicom.example/01.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '02-4K', url: 'https://unicom.example/02.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '03-4K', url: 'https://unicom.example/03.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '04-4K', url: 'https://unicom.example/04.m3u8', colType: ArticleColType.text4),
      ],
      [
        RuleItem(title: '第1集', url: 'https://cmcc.example/01.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第2集', url: 'https://cmcc.example/02.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第3集', url: 'https://cmcc.example/03.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第4集', url: 'https://cmcc.example/04.m3u8', colType: ArticleColType.text4),
      ],
      [
        RuleItem(title: '01', url: 'https://ctcc.example/01.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '02', url: 'https://ctcc.example/02.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '03', url: 'https://ctcc.example/03.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '04', url: 'https://ctcc.example/04.m3u8', colType: ArticleColType.text4),
      ],
    ],
  );

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppSettings.instance.init();
  });

  tearDown(() async {
    AppSettings.debugVarWriterOverride = null;
    await AppSettings.instance.setEnableMultiLineAggregation(false);
    await AppSettings.instance.setRuleAggregationOverridesBatch({
      for (final r in sampleRules) r.title: null,
    });
  });

  group('1.1 Per-Mini-Program Aggregation Management', () {
    test('isLikelyVideoOrAnimeRule excludes novel/tool/drive and matches video/anime metadata', () {
      expect(AppSettings.isLikelyVideoOrAnimeRule(sampleRules[0]), isTrue);
      expect(AppSettings.isLikelyVideoOrAnimeRule(sampleRules[1]), isTrue);
      expect(AppSettings.isLikelyVideoOrAnimeRule(sampleRules[2]), isFalse);
      expect(AppSettings.isLikelyVideoOrAnimeRule(sampleRules[3]), isFalse);
      expect(AppSettings.isLikelyVideoOrAnimeRule(sampleRules[4]), isFalse);
    });

    testWidgets('RuleAggregationManagerPage supports batch video-only, search, and individual switch', (tester) async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await tester.pumpWidget(
        MaterialApp(
          home: RuleAggregationManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pump();

      expect(find.text('极速影院'), findsOneWidget);
      expect(find.text('起点小说'), findsOneWidget);

      await tester.tap(find.text('仅影视动漫开启'));
      await tester.pump();

      expect(AppSettings.instance.isAggregationEnabledForRule('极速影院'), isTrue);
      expect(AppSettings.instance.isAggregationEnabledForRule('新番动漫'), isTrue);
      expect(AppSettings.instance.isAggregationEnabledForRule('起点小说'), isFalse);
      expect(AppSettings.instance.isAggregationEnabledForRule('工具箱'), isFalse);
      expect(AppSettings.instance.isAggregationEnabledForRule('网盘搜索'), isFalse);

      await tester.enterText(find.byType(TextField), '工具');
      await tester.pump();
      expect(find.text('工具箱'), findsOneWidget);
      expect(find.text('极速影院'), findsNothing);

      await tester.tap(find.text('全部关闭'));
      await tester.pump();
      expect(AppSettings.instance.isAggregationEnabledForRule('极速影院'), isFalse);
    });

    testWidgets('RuleAggregationManagerPage batch actions align on single row at 360dp width', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: RuleAggregationManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final enableAllRect = tester.getRect(find.text('全部开启'));
      final videoOnlyRect = tester.getRect(find.text('仅影视动漫开启'));
      final disableAllRect = tester.getRect(find.text('全部关闭'));
      expect((enableAllRect.center.dy - videoOnlyRect.center.dy).abs(), lessThan(4));
      expect((videoOnlyRect.center.dy - disableAllRect.center.dy).abs(), lessThan(4));
      expect(enableAllRect.right, lessThan(videoOnlyRect.left));
      expect(videoOnlyRect.right, lessThan(disableAllRect.left));
    });

    testWidgets('AggregationSettingsSection renders single unified entry and consistent badge', (tester) async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setRuleAggregationOverride('极速影院', true);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AggregationSettingsSection(
              isDark: false,
              initialRules: sampleRules,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('多线路聚合与自动播放'), findsOneWidget);
      expect(find.text('已开启 1 个'), findsOneWidget);
      expect(find.text('多线路自动聚合模式'), findsNothing);
      expect(find.text('聚合模式进入详情直接播放'), findsNothing);

      await tester.tap(find.text('多线路聚合与自动播放'));
      await tester.pumpAndSettle();
      expect(find.text('默认开启多线路聚合'), findsOneWidget);
      expect(find.text('进入详情自动起播'), findsOneWidget);
    });

    testWidgets('RuleAggregationManagerPage toggles global switches and resets per-app override', (tester) async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setEnableMultiLineAggregation(false);
      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
      await AppSettings.instance.setRuleAggregationOverride('极速影院', true);

      await tester.pumpWidget(
        MaterialApp(
          home: RuleAggregationManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('跟随全局'), findsOneWidget);

      await tester.tap(find.text('默认开启多线路聚合'));
      await tester.pump();
      expect(AppSettings.instance.enableMultiLineAggregation, isTrue);

      await tester.tap(find.text('进入详情自动起播'));
      await tester.pump();
      expect(AppSettings.instance.autoPlayOnDetailEnter, isFalse);

      await tester.tap(find.text('跟随全局'));
      await tester.pump();
      expect(AppSettings.instance.getRuleAggregationOverride('极速影院'), isNull);
      expect(find.text('跟随全局'), findsNothing);

      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
    });

    testWidgets('RuleAggregationManagerPage renders cleanly at 1920x1080 TV viewport', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

      await tester.pumpWidget(
        MaterialApp(
          home: RuleAggregationManagerPage(initialRules: sampleRules),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('默认开启多线路聚合'), findsOneWidget);
      expect(find.text('按小程序单独配置'), findsOneWidget);
    });
  });

  group('2.1 & 2.2 Tab Dynamic Line Penetration & Stripping', () {
    test('Level 1 hk_storage md5 lookup reconstructs 4-line MultiLineTabPayload', () async {
      const targetUrl = 'https://vod.example/detail/secret-story#immersiveTheme#';
      final cleanMd5 = md5.convert(utf8.encode('https://vod.example/detail/secret-story')).toString();
      await AppDatabase.instance.putVar(
        'cache_$cleanMd5',
        jsonEncode({
          'lineNames': ['高码云', '联通云', '移动云', '天翼云'],
          'lines': tabPayload.lines.map((l) => l.map((e) => e.toJson()).toList()).toList(),
        }),
      );

      final extracted = await MultiLineTabExtractor.extractIfNeeded(
        rule: sampleRules[0],
        targetUrl: targetUrl,
        items: screenshotLikeItems,
      );
      expect(extracted, isNotNull);
      expect(extracted!.lineCount, equals(4));
      expect(extracted.lineNames, equals(['高码云', '联通云', '移动云', '天翼云']));

      await AppDatabase.instance.clearVar('cache_$cleanMd5');
    });

    test('Level 2 sandbox probe fallback extracts sibling tabs when enabled and snapshot missing', () async {
      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, true);
      var probedCount = 0;
      final extracted = await MultiLineTabExtractor.extractIfNeeded(
        rule: sampleRules[0],
        targetUrl: 'https://vod.example/detail/no-cache',
        items: screenshotLikeItems,
        storageLookupOverride: (_) async => const [],
        sandboxProbeOverride: ({
          required rule,
          required targetUrl,
          required items,
          required tabButtons,
          detailCode,
          pageParams,
          preloadedHtml,
        }) async {
          probedCount = tabButtons.length;
          return tabPayload;
        },
      );
      expect(probedCount, equals(4));
      expect(extracted?.lineCount, equals(4));
    });

    test('01-4K normalizes to episode 1 (not 14), aligns all 4 Tab lines, and strips all Tab UI chrome', () {
      expect(MultiLineAggregator.extractUniversalEpisodeKey('01-4K').key, equals('1'));
      expect(MultiLineAggregator.extractUniversalEpisodeKey('04-4K').key, equals('4'));
      expect(EpisodeCluster.countPotentialLines(screenshotLikeItems, multiLineData: tabPayload), equals(4));

      final unified = MultiLineTabExtractor.buildUnifiedViewportItems(
        screenshotLikeItems,
        enabled: true,
        multiLineData: tabPayload,
      );

      expect(unified.maxLineCount, equals(4));
      expect(unified.fusedEpisodes.length, equals(4));
      expect(unified.displayItems.any((it) => it.title.contains('播放线路')), isFalse);
      expect(unified.displayItems.any((it) => it.title.contains('高码云') || it.title.contains('联通云')), isFalse);
      expect(unified.displayItems.any((it) => it.title.contains('点击切换')), isFalse);
      expect(unified.displayItems.any((it) => it.title.contains('::剧情简介')), isTrue);
      expect(unified.displayItems.any((it) => it.title == '猜你喜欢'), isTrue);

      final ep1Payload = jsonDecode(unified.fusedEpisodes.first.toFusedPlaybackPayload()) as Map<String, dynamic>;
      expect((ep1Payload['urls'] as List).length, equals(4));
      expect((ep1Payload['names'] as List), equals(['高码云', '联通云', '移动云', '天翼云']));
    });
  });

  group('3.1 & 3.2 Home Embedded Detail Viewport & Auto-Play', () {
    testWidgets('HomeDetailAggregationHelper toggles between 单线原始 and 聚合线路 (4线) & supplies 4-line play payload', (tester) async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      final frame = PageFrame(
        sessionId: 'detail_1',
        rule: sampleRules[0],
        entry: 'detail',
        targetUrl: 'https://vod.example/detail/1',
        pageTitle: '不为人知的故事',
        items: screenshotLikeItems,
        multiLineData: tabPayload,
      );

      final offViewport = HomeDetailAggregationHelper.prepareViewport(
        frame: frame,
        ruleTitle: sampleRules[0].title,
        displayItems: frame.items,
        isCinemaDetail: true,
      );
      expect(offViewport.aggEnabled, isFalse);
      expect(offViewport.potentialLines, equals(4));
      expect(offViewport.items.any((it) => it.title.contains('高码云')), isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => HomeDetailAggregationHelper.buildAggregationToggleRow(
                context: ctx,
                viewport: offViewport,
                ruleTitle: sampleRules[0].title,
                onToggle: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('单线原始'), findsOneWidget);

      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, true);
      final onViewport = HomeDetailAggregationHelper.prepareViewport(
        frame: frame,
        ruleTitle: sampleRules[0].title,
        displayItems: frame.items,
        isCinemaDetail: true,
      );
      expect(onViewport.aggEnabled, isTrue);
      expect(onViewport.episodeCount, equals(4));
      final clickedEp = onViewport.items.firstWhere((it) => it.title == '01-4K');
      final directFused = HomeDetailAggregationHelper.extractDirectFusedPayload(clickedEp);
      expect(directFused, isNotNull);

      final resolved = HomeDetailAggregationHelper.resolvePlayPayloadAndPlaylist(
        topFrame: frame,
        item: clickedEp,
        fallbackUrl: clickedEp.url ?? '',
        ruleTitle: sampleRules[0].title,
      );
      expect(resolved.episodes.length, equals(4));
      expect(resolved.initialIndex, equals(0));
      expect((jsonDecode(resolved.effectiveUrl)['urls'] as List).length, equals(4));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => HomeDetailAggregationHelper.buildAggregationToggleRow(
                context: ctx,
                viewport: onViewport,
                ruleTitle: sampleRules[0].title,
                onToggle: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('聚合线路 (4线)'), findsOneWidget);

      final autoTarget = await DetailAutoPlayResolver.resolveHomeFrameTarget(
        ruleTitle: sampleRules[0].title,
        detailUrl: frame.targetUrl,
        items: frame.items,
        multiLineAggregation: true,
        multiLineData: frame.multiLineData,
        historyLookupOverride: (_, __) async => {'episode_title': '第2集', 'progress': 64},
      );
      expect(autoTarget, isNotNull);
      expect(autoTarget!.episodeIndex, equals(1));
      expect(autoTarget.initialPosition, equals(const Duration(seconds: 64)));
      expect((jsonDecode(autoTarget.fusedUrl)['urls'] as List).length, equals(4));
    });

    test('subpage detail routing (hiker://page/erji) and #fullTheme# frames still activate Tab aggregation', () async {
      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, true);

      final subpageFrame = PageFrame(
        sessionId: 'sub_erji_1',
        rule: sampleRules[0],
        entry: 'subpage',
        subpagePath: 'erji',
        targetUrl: 'hiker://page/erji#immersiveTheme#',
        pageTitle: '不为人知的故事',
        items: screenshotLikeItems,
        multiLineData: tabPayload,
      );

      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: subpageFrame,
          items: subpageFrame.items,
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
        ),
        isTrue,
      );
      expect(
        HomeDetailAggregationHelper.isAutoPlayableDetailFrame(
          subpageFrame,
          subpageFrame.items,
          sampleRules[0].title,
        ),
        isTrue,
      );

      final fullThemeFrame = subpageFrame.copyWith(
        sessionId: 'full_theme_detail',
        targetUrl: 'https://vod.example/detail/1#fullTheme#',
      );
      final canAgg = HomeDetailAggregationHelper.isAggregatableFrame(
        fullThemeFrame,
        fullThemeFrame.items,
        canPopStack: true,
        isFullscreenWebview: false,
      );
      expect(canAgg, isTrue);

      final viewport = HomeDetailAggregationHelper.prepareViewport(
        frame: fullThemeFrame,
        ruleTitle: sampleRules[0].title,
        displayItems: fullThemeFrame.items,
        isCinemaDetail: false,
        canAggregate: canAgg,
      );
      expect(viewport.aggEnabled, isTrue);
      expect(viewport.episodeCount, equals(4));
      expect(viewport.items.any((it) => it.title.contains('播放线路')), isFalse);
      expect(viewport.items.any((it) => it.title.contains('高码云')), isFalse);
      expect(viewport.items.any((it) => it.title.contains('点击切换')), isFalse);
    });

    test('Tab buttons with @lazyRule without literal refreshPage are never misclassified as episodes', () {
      final nonRefreshTabs = [
        RuleItem(title: '▸ 播放线路', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '高码云', url: 'hiker://empty@lazyRule=.js:putVar("line","0")', colType: ArticleColType.scrollButton),
        RuleItem(title: '• 联通云', url: 'hiker://empty@lazyRule=.js:putVar("line","1")', colType: ArticleColType.scrollButton),
        RuleItem(title: '移动云', url: 'hiker://empty@lazyRule=.js:putVar("line","2")', colType: ArticleColType.scrollButton),
        RuleItem(title: '天翼云', url: 'hiker://empty@lazyRule=.js:putVar("line","3")', colType: ArticleColType.scrollButton),
        RuleItem(title: '👆 共 4 集 · 正序 ⇅ 点击切换', url: 'hiker://empty@lazyRule=.js:putVar("sort","1")', colType: ArticleColType.flexButton),
        RuleItem(title: '01-4K', url: 'https://unicom.example/01.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '02-4K', url: 'https://unicom.example/02.m3u8', colType: ArticleColType.text4),
      ];

      for (int i = 1; i <= 5; i++) {
        expect(MultiLineAggregator.isPlayableEpisode(nonRefreshTabs[i]), isFalse,
            reason: 'Control/tab "${nonRefreshTabs[i].title}" must not be treated as episode');
      }
      final eps = MultiLineTabExtractor.extractEpisodesFromTabPage(nonRefreshTabs);
      expect(eps.map((e) => e.title).toList(), equals(['01-4K', '02-4K']));
    });

    test('detectTabLineControls prefers explicit 播放线路 header and aggregateTabLinesWithPayload filters digit/4K tab names', () {
      final pageWithTopBarAndTabs = [
        RuleItem(title: '相关分类A', url: 'hiker://empty@lazyRule=.js:putVar("c","1")', colType: ArticleColType.scrollButton),
        RuleItem(title: '相关分类B', url: 'hiker://empty@lazyRule=.js:putVar("c","2")', colType: ArticleColType.scrollButton),
        RuleItem(title: '▸ 播放线路', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '4K高码', url: 'hiker://empty@lazyRule=.js:putVar("l","0")', colType: ArticleColType.scrollButton),
        RuleItem(title: '• 联通云', url: 'hiker://empty@lazyRule=.js:putVar("l","1")', colType: ArticleColType.scrollButton),
        RuleItem(title: '01-4K', url: 'https://v.example/1.m3u8', colType: ArticleColType.text4),
      ];
      final det = MultiLineTabExtractor.detectTabLineControls(pageWithTopBarAndTabs);
      expect(det.hasTabLines, isTrue);
      expect(det.tabButtons.map((b) => b.title).toList(), equals(['4K高码', '• 联通云']));

      final dirtyPayload = MultiLineTabPayload(
        lineNames: const ['4K高码', '联通云'],
        lines: [
          [
            RuleItem(title: '• 4K高码', url: 'hiker://empty@lazyRule=.js:putVar("l","0")', colType: ArticleColType.scrollButton),
            RuleItem(title: '联通云', url: 'hiker://empty@lazyRule=.js:putVar("l","1")', colType: ArticleColType.scrollButton),
            RuleItem(title: '01-4K', url: 'https://4k.example/1.m3u8', colType: ArticleColType.text4),
          ],
          [
            RuleItem(title: '4K高码', url: 'hiker://empty@lazyRule=.js:putVar("l","0")', colType: ArticleColType.scrollButton),
            RuleItem(title: '• 联通云', url: 'hiker://empty@lazyRule=.js:putVar("l","1")', colType: ArticleColType.scrollButton),
            RuleItem(title: '01-4K', url: 'https://lt.example/1.m3u8', colType: ArticleColType.text4),
          ],
        ],
      );
      final fused = MultiLineTabExtractor.aggregateTabLinesWithPayload(dirtyPayload);
      expect(fused.map((e) => e.displayTitle).toList(), equals(['01-4K']));
    });

    testWidgets('ScrollButtonBar shrink-wraps short pills like 推荐 instead of expanding to maxWidth', (tester) async {
      final cats = [
        RuleItem(title: '“”推荐', url: 'hiker://empty', colType: ArticleColType.scrollButton),
        RuleItem(title: '电影', url: 'hiker://empty', colType: ArticleColType.scrollButton),
        RuleItem(title: '剧集', url: 'hiker://empty', colType: ArticleColType.scrollButton),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              child: ScrollButtonBar(group: cats, onItemTap: (_) {}),
            ),
          ),
        ),
      );
      final pillSize = tester.getSize(find.text('推荐'));
      final pillContainer = find.ancestor(
        of: find.text('推荐'),
        matching: find.byType(Container),
      ).first;
      expect(tester.getSize(pillContainer).width, lessThan(100));
      expect(pillSize.height, greaterThan(0));
    });

    test('hk_storage multiLineData omitting col_type and @lazyRule inherits sampleEp and strips 选集正序/1-40', () async {
      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, true);
      final rawItems = [
        RuleItem(title: '樱樱秒播源', url: 'hiker://empty@lazyRule=.js:putVar("l","0")', colType: ArticleColType.scrollButton),
        RuleItem(title: '线路2', url: 'hiker://empty@lazyRule=.js:putVar("l","1")', colType: ArticleColType.scrollButton),
        RuleItem(title: '选集正序', url: 'hiker://empty', colType: ArticleColType.flexButton),
        RuleItem(title: '1-40', url: 'hiker://empty', colType: ArticleColType.flexButton),
        RuleItem(title: '第01集', url: 'https://vod.example/ep/1@lazyRule=.js:getPlay(input)', colType: ArticleColType.text4),
        RuleItem(title: '第02集', url: 'https://vod.example/ep/2@lazyRule=.js:getPlay(input)', colType: ArticleColType.text4),
      ];
      final storageJson = jsonEncode({
        'lineNames': ['樱樱秒播源', '蓝光4K专线'],
        'lines': [
          [
            {'title': '第01集', 'url': 'https://vod.example/ep/1'},
            {'title': '第02集', 'url': 'https://vod.example/ep/2'},
          ],
          [
            {'title': '第01集', 'url': 'https://4k.example/ep/1'},
            {'title': '第02集', 'url': 'https://4k.example/ep/2'},
          ],
        ],
      });
      final payload = MultiLineTabExtractor.tryParseStoragePayload(storageJson);
      expect(payload, isNotNull);

      final res = MultiLineTabExtractor.buildUnifiedViewportItems(
        rawItems,
        enabled: true,
        multiLineData: payload,
      );
      expect(res.fusedEpisodes.length, equals(2));
      expect(res.displayItems.any((it) => it.title == '选集正序' || it.title == '1-40' || it.title == '樱樱秒播源'), isFalse);
      expect(res.displayItems.map((it) => it.title).toList(), equals(['第01集', '第02集']));
      final ep1 = jsonDecode(res.fusedEpisodes.first.toFusedPlaybackPayload()) as Map<String, dynamic>;
      expect((ep1['urls'] as List).first, equals('https://4k.example/ep/1@lazyRule=.js:getPlay(input)'));
    });

    test('non-video and non-aggregated video mini-programs never open inline cinema stage', () async {
      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, false);
      final nonAggVideoFrame = PageFrame(
        sessionId: 'v_off',
        rule: sampleRules[0],
        entry: 'detail',
        targetUrl: 'https://v1.example/vod/1',
        pageTitle: '测试剧集',
        items: screenshotLikeItems,
        multiLineData: tabPayload,
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: nonAggVideoFrame,
          items: nonAggVideoFrame.items,
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
        ),
        isFalse,
      );
      expect(
        HomeDetailAggregationHelper.isAutoPlayableDetailFrame(
          nonAggVideoFrame,
          nonAggVideoFrame.items,
          sampleRules[0].title,
        ),
        isFalse,
      );

      for (final nonVideoRule in [sampleRules[2], sampleRules[3], sampleRules[4]]) {
        await AppSettings.instance.setRuleAggregationOverride(nonVideoRule.title, true);
        final nvFrame = PageFrame(
          sessionId: 'nv_${nonVideoRule.id}',
          rule: nonVideoRule,
          entry: 'detail',
          targetUrl: 'https://nv.example/item/1',
          pageTitle: '非视频详情',
          items: [RuleItem(title: '第1章', url: 'https://nv.example/ch/1', colType: ArticleColType.text1)],
        );
        expect(AppSettings.isExplicitNonVideoRule(nonVideoRule), isTrue);
        expect(
          HomeInlinePlayerHost.isCinemaDetailFrame(
            frame: nvFrame,
            items: nvFrame.items,
            canPopStack: true,
            isTv: false,
            hasActiveInlinePlayer: false,
          ),
          isFalse,
        );
        expect(
          HomeDetailAggregationHelper.isAutoPlayableDetailFrame(nvFrame, nvFrame.items, nonVideoRule.title),
          isFalse,
        );
      }

      // 即使视频规则开启了聚合，若详情页实际内容无任何可播视频（如纯说明页/设置页），也不展示视频窗口
      await AppSettings.instance.setRuleAggregationOverride(sampleRules[0].title, true);
      final emptyVideoFrame = PageFrame(
        sessionId: 'v_no_ep',
        rule: sampleRules[0],
        entry: 'detail',
        targetUrl: 'https://v1.example/notice',
        pageTitle: '公告说明',
        items: [RuleItem(title: '公告：维护中', url: 'hiker://empty', colType: ArticleColType.longText)],
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: emptyVideoFrame,
          items: emptyVideoFrame.items,
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
        ),
        isFalse,
      );
    });
  });
}
