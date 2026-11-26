import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/router/hiker_page_flags.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/player/immersive_back_button.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_body_view.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_navigation_stack.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_portal_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/docked_player_stage.dart';
import 'package:deepcloud_mobile/presentation/pages/player/inline_player_bridge.dart';

void main() {
  final sampleRule = HikerRule(
    id: 'inline_player_test_rule',
    title: '测试影源',
    url: 'https://example.com',
    findRule: 'js:setResult([]);',
  );

  final sampleRootItem = RuleItem(
    title: '远方的魔法树',
    desc: '导演:本·格雷戈 简介:波莉和蒂姆夫妻以及他们的孩子搬到偏远乡村后发生的奇幻冒险。',
    img: '',
    url: 'https://example.com/movie/1#immersiveTheme#',
    colType: ArticleColType.movie1VerticalPic,
  );

  group('ImmersiveBackButton 与安全区返回导航测试', () {
    testWidgets('1. ImmersiveBackButton 渲染现代 < 图标并支持点击返回及 overMedia 模式', (tester) async {
      int tapCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ImmersiveBackButton(
                overMedia: true,
                onTap: () => tapCount++,
              ),
            ),
          ),
        ),
      );

      final iconFinder = find.byIcon(Icons.arrow_back_ios_new_rounded);
      expect(iconFinder, findsOneWidget);
      final icon = tester.widget<Icon>(iconFinder);
      expect(icon.color, Colors.white);

      await tester.tap(iconFinder);
      await tester.pump();
      expect(tapCount, 1);
    });

    testWidgets('2. ImmersiveBackHeader 在多层栈时显示 < 返回与主页按钮并触发回调', (tester) async {
      int backCount = 0;
      int homeCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImmersiveBackHeader(
              onBack: () => backCount++,
              onResetToHome: () => homeCount++,
              stackDepth: 3,
              title: '远方的魔法树',
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
      expect(find.text('远方的魔法树'), findsOneWidget);
      expect(find.text('返回'), findsNothing);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump();
      expect(backCount, 1);
      expect(homeCount, 1);
    });

    testWidgets('3. #immersiveTheme# 详情页在加载与内容态均保留安全区保护与 < 返回导航', (tester) async {
      int popCount = 0;
      final homeFrame = PageFrame(
        sessionId: 'home_1',
        rule: sampleRule,
        entry: 'home',
        targetUrl: 'https://example.com',
        pageTitle: '测试影源',
      );
      final immersiveLoadingFrame = PageFrame(
        sessionId: 'detail_immersive_1',
        rule: sampleRule,
        entry: 'detail',
        targetUrl: 'https://example.com/vod/1#immersiveTheme#',
        pageTitle: '远方的魔法树',
        isLoading: true,
      );

      expect(
        HomeInlinePlayerHost.isImmersiveFrame(immersiveLoadingFrame, canPopStack: true),
        isTrue,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 44),
            ),
            child: Scaffold(
              body: SafeArea(
                top: true,
                bottom: false,
                child: HomePortalView(
                  isLoading: false,
                  isRefreshing: false,
                  isLoadingMore: false,
                  errorMessage: null,
                  pageStack: [homeFrame, immersiveLoadingFrame],
                  currentRule: sampleRule,
                  scrollController: ScrollController(),
                  homeSearchController: TextEditingController(),
                  filterDimensions: const [],
                  selectedFilterMap: const {},
                  filterOptions: const [],
                  selectedFilterValue: '',
                  detectedCaptchaUrl: null,
                  onRefresh: () async {},
                  onRetry: () {},
                  onSwitchRule: () {},
                  onPopFrame: () => popCount++,
                  onResetToHome: () {},
                  onOpenMinusOne: () {},
                  onSearchSubmitted: (_) {},
                  onSearchChanged: () {},
                  onMultiFilterChanged: (_) {},
                  onFilterSelected: (_) {},
                  onItemTap: (_) {},
                  onPlayMedia: (_) {},
                  onItemLongPress: (_) {},
                  onVerified: () {},
                  onOpenMarket: () {},
                  onOpenSettings: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(HomeNavigationStack), findsOneWidget);
      final backIcon = find.byIcon(Icons.arrow_back_ios_new_rounded);
      expect(backIcon, findsOneWidget);
      expect(tester.getTopLeft(backIcon).dy, greaterThanOrEqualTo(44));

      await tester.tap(backIcon);
      await tester.pump();
      expect(popCount, 1);
    });

    testWidgets('4. wrapWithFloatingBack 为 #fullTheme# 无顶栏容器叠加安全区保护的 < 按钮', (tester) async {
      final flags = HikerPageFlags.parse('hiker://page/play#fullTheme#');
      expect(flags.hideAppBar, isTrue);

      int backTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 44),
            ),
            child: Scaffold(
              body: ImmersiveBackButton.wrapWithFloatingBack(
                enabled: flags.hideAppBar,
                protectBodySafeArea: true,
                onTap: () => backTaps++,
                child: Container(color: Colors.black87, child: const Center(child: Text('WebContent'))),
              ),
            ),
          ),
        ),
      );

      final backIcon = find.byIcon(Icons.arrow_back_ios_new_rounded);
      expect(backIcon, findsOneWidget);
      expect(tester.getTopLeft(backIcon).dy, greaterThanOrEqualTo(44));
      await tester.tap(backIcon);
      await tester.pump();
      expect(backTaps, 1);
    });
  });

  group('DockedPlayerStage 上播下详布局、桥接同步与剧集高亮测试', () {
    testWidgets('1. DockedPlayerStage 在 390x844 手机视口下保留状态栏安全区并按 16:9 停靠顶部', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 44),
            ),
            child: Scaffold(
              body: Column(
                children: [
                  DockedPlayerStage(
                    child: Container(
                      key: const ValueKey('mock_player_surface'),
                      color: Colors.black,
                    ),
                  ),
                  const Expanded(child: SizedBox()),
                ],
              ),
            ),
          ),
        ),
      );

      final playerRect = tester.getRect(find.byKey(const ValueKey('mock_player_surface')));
      expect(playerRect.top, closeTo(44.0, 0.1));
      expect(playerRect.width, closeTo(390.0, 0.1));
      expect(playerRect.height, closeTo(390.0 * 9 / 16, 0.5));
    });

    testWidgets('2. DockedPlayerStage 在 1280x800 宽屏桌面视口下限高并居中保持 16:9', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 800)),
            child: Scaffold(
              body: Column(
                children: [
                  DockedPlayerStage(
                    child: Container(
                      key: const ValueKey('mock_wide_player_surface'),
                      color: Colors.black,
                    ),
                  ),
                  const Expanded(child: SizedBox()),
                ],
              ),
            ),
          ),
        ),
      );

      final playerRect = tester.getRect(find.byKey(const ValueKey('mock_wide_player_surface')));
      expect(playerRect.height, closeTo(368.0, 0.5));
      expect(playerRect.width, closeTo(368.0 * 16 / 9, 0.5));
    });

    testWidgets('3. 上播下详组合视口零溢出，支持简介展开、在播剧集高亮与选集原地切换回调', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      int? tappedEpisodeIdx;
      const episodes = [
        {'title': '第1集', 'url': 'https://cdn.example.com/1.m3u8'},
        {'title': 'HD中字', 'url': 'https://cdn.example.com/2.m3u8'},
        {'title': '第3集', 'url': 'https://cdn.example.com/3.m3u8'},
      ];
      final clustered = [
        ClusteredEpisode(
          episodeIndex: 0,
          episodeKey: 'ep1',
          displayTitle: '第1集',
          primaryUrl: 'https://cdn.example.com/1.m3u8',
          primaryItem: RuleItem(title: '第1集', url: 'https://cdn.example.com/1.m3u8'),
        ),
        ClusteredEpisode(
          episodeIndex: 1,
          episodeKey: 'ep2',
          displayTitle: 'HD中字',
          primaryUrl: 'https://cdn.example.com/2.m3u8',
          primaryItem: RuleItem(title: 'HD中字', url: 'https://cdn.example.com/2.m3u8'),
        ),
        ClusteredEpisode(
          episodeIndex: 2,
          episodeKey: 'ep3',
          displayTitle: '第3集',
          primaryUrl: 'https://cdn.example.com/3.m3u8',
          primaryItem: RuleItem(title: '第3集', url: 'https://cdn.example.com/3.m3u8'),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 44),
            ),
            child: Scaffold(
              body: Column(
                children: [
                  DockedPlayerStage(
                    child: Stack(
                      children: [
                        Container(color: Colors.black),
                        Positioned(
                          top: 6,
                          left: 8,
                          child: ImmersiveBackButton(overMedia: true, onTap: () {}),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SafeArea(
                      top: false,
                      child: DetailBodyView(
                        rule: sampleRule,
                        rootItem: sampleRootItem,
                        cleanTargetUrl: 'https://example.com/movie/1',
                        pageTitle: '远方的魔法树',
                        detailItems: const [],
                        episodes: episodes,
                        clusteredEpisodes: clustered,
                        maxLineCount: 1,
                        isSeriesDetailMode: true,
                        isFavorite: false,
                        isNovel: false,
                        isComic: false,
                        isAudio: false,
                        isEpisodesReversed: false,
                        isOpeningMedia: false,
                        openingEpisodeIndex: null,
                        playingEpisodeIndex: 1,
                        isInlinePlayerActive: true,
                        autoPlayEpisodeTitle: null,
                        initialProgress: null,
                        findMatchingEpisodeIndex: (_, __) => -1,
                        onRefresh: () async {},
                        onToggleFavorite: () {},
                        onPlayFirstEpisode: () {},
                        onOpenDownloads: () {},
                        onOpenCaptcha: () {},
                        onToggleReversed: () {},
                        onOpenBatchDownload: () {},
                        onToggleMultiLineAggregation: () {},
                        onSelectEpisode: ({
                          required url,
                          required title,
                          required index,
                          initialPosition,
                        }) {
                          tappedEpisodeIdx = index;
                        },
                        onItemTap: (_) {},
                        onPlayDetectedMedia: (_, __) {},
                        onItemLongPress: (_) {},
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
      expect(find.text('远方的魔法树'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);

      await tester.tap(find.text('简介'));
      await tester.pump();
      expect(find.textContaining('偏远乡村'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hiker-detail-episode-0')));
      await tester.pump();
      expect(tappedEpisodeIdx, 0);
    });

    testWidgets('4. ColTypeResolver 在 HomePage 详情流中高亮当前正在播放的选集条目', (tester) async {
      const ep1Url = 'https://cdn.example.com/ep1.m3u8';
      const ep2Url = 'https://cdn.example.com/ep2.m3u8';
      final items = [
        RuleItem(title: '选集1', url: ep1Url, colType: ArticleColType.text4),
        RuleItem(title: 'HD中字', url: ep2Url, colType: ArticleColType.text4),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => StaggeredGrid.count(
                crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                children: ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  availableWidth: 370,
                  activePlaybackUrl: ep2Url,
                  onItemTap: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
      expect(find.text('HD中字'), findsOneWidget);
    });

    test('5. InlinePlayerBridge 与 InlinePlaybackRequest 就地切集与状态传递契约', () {
      const req = InlinePlaybackRequest(
        sessionKey: 'frame_1',
        frameSessionId: 'frame_1',
        videoUrl: 'https://cdn.example.com/1.m3u8',
        sourceUrl: 'https://site.example.com/ep1',
        title: '远方的魔法树 - 第1集',
        seriesTitle: '远方的魔法树',
        ruleTitle: '测试影源',
        detailUrl: 'https://site.example.com/vod/1',
        initialEpisodeIndex: 0,
      );

      final switched = req.copyWithEpisode(
        videoUrl: 'https://cdn.example.com/2.m3u8',
        sourceUrl: 'https://site.example.com/ep2',
        title: '远方的魔法树 - 第2集',
        initialEpisodeIndex: 1,
        initialPosition: const Duration(seconds: 35),
      );

      expect(switched.sessionKey, 'frame_1');
      expect(switched.frameSessionId, 'frame_1');
      expect(switched.ruleTitle, '测试影源');
      expect(switched.initialEpisodeIndex, 1);
      expect(switched.initialPosition, const Duration(seconds: 35));

      final bridge = InlinePlayerBridge();
      expect(bridge.isAttached, isFalse);
      expect(bridge.handleBack(), isFalse);

      int? switchedIndex;
      String? switchedUrl;
      bool paused = false;
      bridge.attach(
        onSwitchEpisode: (idx, url, {episodes, title, sourceUrl, initialPosition}) {
          switchedIndex = idx;
          switchedUrl = url;
        },
        onHandleBack: () => true,
        onPause: () => paused = true,
      );

      expect(bridge.isAttached, isTrue);
      bridge.switchEpisode(2, 'https://cdn.example.com/3.m3u8');
      expect(switchedIndex, 2);
      expect(switchedUrl, 'https://cdn.example.com/3.m3u8');
      expect(bridge.handleBack(), isTrue);
      bridge.pause();
      expect(paused, isTrue);

      bridge.detach();
      expect(bridge.isAttached, isFalse);
    });
  });
}
