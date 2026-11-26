import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/router/hiker_page_flags.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/components/player/immersive_back_button.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_body_view.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_navigation_stack.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_portal_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/docked_cinema_poster_stage.dart';
import 'package:deepcloud_mobile/presentation/pages/player/docked_player_stage.dart';
import 'package:deepcloud_mobile/presentation/pages/player/inline_player_bridge.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_state_views.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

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

  group('大屏左播右详分栏、平板方向恢复与触控大屏识别测试', () {
    testWidgets('1. DockedDetailSplitHost 在 1280x800 宽屏自动切换为左播右详分栏且选集侧栏零溢出', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      int? tappedEpisodeIdx;
      const episodes = [
        {'title': '第1集', 'url': 'https://cdn.example.com/1.m3u8'},
        {'title': '第2集', 'url': 'https://cdn.example.com/2.m3u8'},
        {'title': '第3集', 'url': 'https://cdn.example.com/3.m3u8'},
        {'title': '第4集', 'url': 'https://cdn.example.com/4.m3u8'},
      ];
      final clustered = [
        for (var i = 0; i < episodes.length; i++)
          ClusteredEpisode(
            episodeIndex: i,
            episodeKey: 'ep$i',
            displayTitle: episodes[i]['title']!,
            primaryUrl: episodes[i]['url']!,
            primaryItem: RuleItem(title: episodes[i]['title']!, url: episodes[i]['url']!),
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1280, 800)),
            child: Scaffold(
              body: DockedDetailSplitHost(
                player: Container(
                  key: const ValueKey('split_left_player'),
                  color: Colors.black,
                ),
                detail: DetailBodyView(
                  key: const ValueKey('split_right_detail'),
                  rule: sampleRule,
                  rootItem: sampleRootItem,
                  cleanTargetUrl: 'https://example.com/movie/1',
                  pageTitle: '远方的魔法树',
                  detailItems: const [],
                  episodes: episodes,
                  clusteredEpisodes: clustered,
                  maxLineCount: 2,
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
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final leftRect = tester.getRect(find.byKey(const ValueKey('split_left_player')));
      final rightRect = tester.getRect(find.byKey(const ValueKey('split_right_detail')));
      expect(leftRect.left, 0);
      expect(leftRect.width, greaterThanOrEqualTo(840));
      expect(rightRect.left, greaterThanOrEqualTo(leftRect.right));
      expect(rightRect.width, inInclusiveRange(330, 420));

      await tester.tap(find.byKey(const ValueKey('hiker-detail-episode-2')));
      await tester.pump();
      expect(tappedEpisodeIdx, 2);
    });

    testWidgets('2. DockedDetailSplitHost 在竖屏平板 (820x1180) 回退为上播下详结构', (tester) async {
      tester.view.physicalSize = const Size(820, 1180);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(820, 1180)),
            child: Scaffold(
              body: DockedDetailSplitHost(
                player: Container(key: const ValueKey('portrait_top_player'), color: Colors.black),
                detail: Container(key: const ValueKey('portrait_bottom_detail')),
              ),
            ),
          ),
        ),
      );

      final topRect = tester.getRect(find.byKey(const ValueKey('portrait_top_player')));
      final bottomRect = tester.getRect(find.byKey(const ValueKey('portrait_bottom_detail')));
      expect(topRect.width, closeTo(820, 0.5));
      expect(bottomRect.top, greaterThanOrEqualTo(topRect.bottom));
    });

    test('3. DeviceProfile Android 大尺寸触控平板识别及退出全屏方向恢复策略', () {
      // 16:10 (1280x800)、3:2 (1200x800)、4:3 (1024x768) 触控平板绝不误判 TV
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(1280, 800),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
        ),
        DeviceFormFactor.tablet,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(1200, 800),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
        ),
        DeviceFormFactor.tablet,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(1024, 768),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
        ),
        DeviceFormFactor.tablet,
      );

      // 16:9 大屏或遥控器定向导航正确识别为 TV
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(960, 540),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.traditional,
        ),
        DeviceFormFactor.tv,
      );
      expect(
        DeviceProfile.resolveNonDesktopFormFactor(
          size: const Size(1280, 800),
          orientation: Orientation.landscape,
          navigationMode: NavigationMode.directional,
        ),
        DeviceFormFactor.tv,
      );

      // 仅手机恢复锁定 portraitUp；平板与桌面保持全方向旋转
      expect(
        DeviceProfile.preferredOrientationsFor(DeviceFormFactor.phone),
        [DeviceOrientation.portraitUp],
      );
      expect(
        DeviceProfile.preferredOrientationsFor(DeviceFormFactor.tablet),
        containsAll([
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    });
  });

  group('一体化首帧影院舞台、重复横幅吸收与自动起播守卫测试', () {
    testWidgets('1. DockedCinemaPosterStage 在 16:9 与宽屏剧场内渲染无溢出，左上角 < 返回坐标对齐播放器', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      int backCount = 0;
      int playCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 44),
            ),
            child: Scaffold(
              body: DockedDetailSplitHost(
                player: DockedCinemaPosterStage(
                  title: '远方的魔法树',
                  episodeCount: 1,
                  onBack: () => backCount++,
                  onPlay: () => playCount++,
                ),
                detail: HomeDetailCompactHeader(
                  title: '远方的魔法树',
                  ruleTitle: '测试影源',
                  bannerItem: sampleRootItem,
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final backFinder = find.byIcon(Icons.arrow_back_ios_new_rounded);
      expect(backFinder, findsOneWidget);
      // < 图标置于状态栏下方黑底剧场左上角 (dy >= 44)
      expect(tester.getTopLeft(backFinder).dy, greaterThanOrEqualTo(44));
      expect(find.text('远方的魔法树'), findsWidgets);
      expect(find.text('共 1 集 · 点击播放'), findsOneWidget);

      await tester.tap(backFinder);
      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump();
      expect(backCount, 1);
      expect(playCount, 1);

      // 新版直接保留主元信息文本默认可见（无需点击展开简介才显现）
      expect(find.textContaining('偏远乡村'), findsOneWidget);
    });

    test('2. HomeInlinePlayerHost.extractHeroBanner 吸收重复暗色海报卡片且不误伤正文与选集', () {
      final rawItems = <RuleItem>[
        RuleItem(
          title: '远方的魔法树',
          desc: '导演:本·格雷戈',
          img: 'https://cdn.example.com/poster.jpg',
          colType: ArticleColType.movie1VerticalPicBlur,
        ),
        RuleItem(title: '导演: 本·格雷戈', colType: ArticleColType.text1),
        RuleItem(title: '年份: 2026', colType: ArticleColType.text1),
        RuleItem(
          title: 'HD中字',
          url: 'https://cdn.example.com/vod/1.m3u8',
          colType: ArticleColType.text4,
        ),
      ];

      final extracted = HomeInlinePlayerHost.extractHeroBanner(rawItems);
      expect(extracted.banner, isNotNull);
      expect(extracted.banner!.title, '远方的魔法树');
      expect(extracted.remainingItems.length, 3);
      expect(
        extracted.remainingItems.any((it) => it.colType == ArticleColType.movie1VerticalPicBlur),
        isFalse,
      );
      expect(extracted.remainingItems.last.title, 'HD中字');
    });

    test('3. isCinemaDetailFrame 与 findFirstAutoPlayableEpisode 安全过滤非视频/页面跳转动作', () {
      final detailFrame = PageFrame(
        sessionId: 'detail_1',
        rule: sampleRule,
        entry: 'detail',
        targetUrl: 'https://example.com/vod/1#immersiveTheme#',
        pageTitle: '远方的魔法树',
        isLoading: true,
      );
      final readFrame = PageFrame(
        sessionId: 'detail_read_1',
        rule: sampleRule,
        entry: 'detail',
        targetUrl: 'https://example.com/novel/1#readTheme#',
        pageTitle: '某小说',
      );
      final categorySubpage = PageFrame(
        sessionId: 'sub_1',
        rule: sampleRule,
        entry: 'subpage',
        targetUrl: 'hiker://page/category',
        pageTitle: '电影分类',
      );

      // 非聚合模式下，视频详情不展示视频窗口；开启聚合模式后，视频详情展示窗口
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: detailFrame,
          items: const [],
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
          aggregationEnabledOverride: false,
        ),
        isFalse,
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: detailFrame,
          items: const [],
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
          aggregationEnabledOverride: true,
        ),
        isTrue,
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: detailFrame,
          items: const [],
          canPopStack: true,
          isTv: true,
          hasActiveInlinePlayer: false,
          aggregationEnabledOverride: true,
        ),
        isFalse,
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: readFrame,
          items: const [],
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
          aggregationEnabledOverride: true,
        ),
        isFalse,
      );
      expect(
        HomeInlinePlayerHost.isCinemaDetailFrame(
          frame: categorySubpage,
          items: const [],
          canPopStack: true,
          isTv: false,
          hasActiveInlinePlayer: false,
          aggregationEnabledOverride: true,
        ),
        isFalse,
      );

      // 含 @rule= 的转发卡片不应触发自动起播，而真实选集可命中
      final nonPlayableList = [
        RuleItem(
          title: '详情转发',
          url: 'https://example.com/next@rule=js:setResult([])',
          colType: ArticleColType.text4,
        ),
        RuleItem(
          title: '站内页',
          url: 'hiker://page/sub',
          colType: ArticleColType.text4,
        ),
      ];
      expect(
        HomeInlinePlayerHost.findFirstAutoPlayableEpisode(
          nonPlayableList,
          multiLineAggregation: false,
        ),
        isNull,
      );

      final playableList = [
        RuleItem(title: '正序', url: 'hiker://empty@lazyRule=.js:refreshPage()', colType: ArticleColType.text4),
        RuleItem(title: 'HD中字', url: 'https://example.com/vodplay/1-1-1.html@lazyRule=.js:input', colType: ArticleColType.text4),
      ];
      final match = HomeInlinePlayerHost.findFirstAutoPlayableEpisode(
        playableList,
        multiLineAggregation: false,
      );
      expect(match, isNotNull);
      expect(match!.item.title, 'HD中字');
      expect(match.count, 1);
      expect(AppSettings.instance.autoPlayOnDetailEnter, isTrue);
    });

    testWidgets('4. DockedPlayerTransitionStrip 柔性氛围过渡条与 AdaptiveScaffold 影院无顶栏遮挡验证', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DockedDetailSplitHost(
              player: Container(color: Colors.black),
              statusLabel: '正在播放 · HD中字',
              episodeBadge: '共 1 集',
              detail: const Center(child: Text('下方详情卡')),
            ),
          ),
        ),
      );

      expect(find.byType(DockedPlayerTransitionStrip), findsOneWidget);
      expect(find.text('正在播放 · HD中字'), findsOneWidget);
      expect(find.text('共 1 集'), findsOneWidget);
      expect(find.text('下方详情卡'), findsOneWidget);

      // 桌面与平板在详情影院模式 (showTitleBar: false, showNavigationBar: false) 下，绝不叠加全局 DeepCloudTitleBar
      DeviceProfile.overrideMode = FormFactorOverride.tablet;
      tester.view.physicalSize = const Size(820, 1180);
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            showTitleBar: false,
            showSearch: false,
            showNavigationBar: false,
            useTopBarNavigation: true,
            extendBodyBehindTitleBar: true,
            destinations: const [
              AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
              AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
            ],
            onNavigationChanged: (_) {},
            body: const Text('Tablet Cinema'),
          ),
        ),
      );
      expect(find.byType(DeepCloudTitleBar), findsNothing);
      expect(find.text('Tablet Cinema'), findsOneWidget);

      // PC 桌面在详情影院模式 (showTitleBar: false, showNavigationBar: false) 下保留非叠压窗口控制顶栏 (Column 置顶，不覆盖播放器)
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            showTitleBar: false,
            showSearch: false,
            showNavigationBar: false,
            useTopBarNavigation: true,
            extendBodyBehindTitleBar: true,
            title: '剧集详情',
            onBackTap: () {},
            destinations: const [
              AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
              AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
            ],
            onNavigationChanged: (_) {},
            body: const Align(
              alignment: Alignment.topLeft,
              child: Text('Desktop Cinema'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DeepCloudTitleBar), findsOneWidget);
      expect(find.text('剧集详情'), findsOneWidget);
      expect(find.text('Desktop Cinema'), findsOneWidget);
      final desktopTitleRect = tester.getRect(find.byType(DeepCloudTitleBar));
      final desktopBodyRect = tester.getRect(find.text('Desktop Cinema'));
      expect(desktopBodyRect.top, greaterThanOrEqualTo(desktopTitleRect.bottom));
    });

    testWidgets('5. HomeDetailCompactHeader 保留详情海报、片名与结构化元数据默认可见，且大屏分栏同步完整呈现', (tester) async {
      const tinyPng =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
      final bannerItem = RuleItem(
        title: '不为人知的故事',
        img: tinyPng,
        desc: '类型：热播国剧\n年份：2026\n地区：大陆\n主演：黄轩 / 金晨 / 余文乐',
        colType: ArticleColType.movie1VerticalPicBlur,
      );

      // (1) 手机竖屏：播放器 + 过渡带 + 下方海报与元数据卡片完整可见
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DockedDetailSplitHost(
              player: Container(color: Colors.black),
              statusLabel: '正在播放 · 不为人知的故事 - 01-4K',
              episodeBadge: '共 4 集',
              detail: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    HomeDetailCompactHeader(
                      title: '不为人知的故事',
                      ruleTitle: '测试影源',
                      bannerItem: bannerItem,
                    ),
                    const Text('01-4K'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(HikerImage), findsOneWidget);
      expect(find.text('不为人知的故事'), findsOneWidget);
      expect(find.text('测试影源'), findsOneWidget);
      expect(find.textContaining('类型：热播国剧'), findsOneWidget);
      expect(find.textContaining('主演：黄轩 / 金晨'), findsOneWidget);
      expect(find.text('01-4K'), findsOneWidget);

      // (2) 大屏横屏 (1280x800)：左播右详分栏中右侧详情海报与元数据同样完整存在
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DockedDetailSplitHost(
              player: Container(key: const ValueKey('desktop_left_player'), color: Colors.black),
              detail: SingleChildScrollView(
                key: const ValueKey('desktop_right_detail'),
                padding: const EdgeInsets.all(12),
                child: HomeDetailCompactHeader(
                  title: '不为人知的故事',
                  ruleTitle: '测试影源',
                  bannerItem: bannerItem,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final leftRect = tester.getRect(find.byKey(const ValueKey('desktop_left_player')));
      final rightRect = tester.getRect(find.byKey(const ValueKey('desktop_right_detail')));
      expect(leftRect.width, greaterThanOrEqualTo(840));
      expect(rightRect.left, greaterThanOrEqualTo(leftRect.right));
      expect(find.byType(HikerImage), findsOneWidget);
      expect(find.textContaining('类型：热播国剧'), findsOneWidget);
      expect(find.textContaining('年份：2026'), findsOneWidget);
    });

    testWidgets('6. 播放失败错误提示极简展示「播放失败」与单行重试操作，在 16:9 紧凑区零冗杂零溢出', (tester) async {
      expect(
        PlayerTrackController.formatPlaybackError(
          'Failed to open https://example.com/bad.mp4',
          'https://example.com/bad.mp4',
        ),
        '播放失败',
      );
      expect(
        PlayerTrackController.formatPlaybackError('403 Forbidden', null),
        '播放失败',
      );

      var retried = false;
      var nextTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 390,
                height: 219,
                child: Builder(
                  builder: (ctx) => PlayerStateViews.buildPlaybackErrorCard(
                    context: ctx,
                    errorMessage: '源站视频文件不存在或临时直链已失效',
                    onRetry: () => retried = true,
                    onSwitchTrack: () {},
                    hasAlternativeTracks: false,
                    onOpenEpisodeDrawer: () {},
                    hasEpisodes: true,
                    onNextEpisode: () => nextTapped = true,
                    hasNextEpisode: true,
                    onBack: () {},
                    compact: true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('播放失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('下一集'), findsOneWidget);
      expect(find.text('视频加载受阻'), findsNothing);
      expect(find.textContaining('源站视频文件'), findsNothing);
      expect(find.text('返回'), findsNothing);

      await tester.tap(find.text('重试'));
      await tester.tap(find.text('下一集'));
      await tester.pump();
      expect(retried, isTrue);
      expect(nextTapped, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => PlayerStateViews.buildLoadingStage(
                context: ctx,
                title: '不为人知的故事 - 01-4K',
                isResolvingSource: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('正在加载...'), findsOneWidget);
      expect(find.textContaining('凭据'), findsNothing);
      expect(find.textContaining('受阻'), findsNothing);
    });
  });
}
