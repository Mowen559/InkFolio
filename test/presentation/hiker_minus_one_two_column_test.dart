import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/workspace_mode_preferences.dart';
import 'package:deepcloud_mobile/core/download/download_media_classifier.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_series_group_card.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_series_grouping.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_task_card.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/favorites_grid_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/history_list_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/recent_rules_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/market_update_banner.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/feedback_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<HikerRule> buildManyRules() {
    final groups = [
      '影视', '音乐', '小说', '漫画', '听书', '模板', '工具',
      '开发中心', '⑨后台工具', '8影视', '③②影视', '##常用', '推荐', '直播',
    ];
    return [
      for (var i = 0; i < groups.length; i++)
        HikerRule(
          id: 'r_$i',
          title: '应用_${groups[i]}_$i',
          group: groups[i],
          author: '作者$i',
          url: 'hiker://empty',
        ),
    ];
  }

  testWidgets('极简左栏(最近浏览首位默认打开/切至小程序与管理直跳/精简更多/内嵌缓存仓库)联动验证', (tester) async {
    final rules = buildManyRules();
    HikerRule? picked;
    var openedImport = false;
    var openedSettings = false;

    await tester.binding.setSurfaceSize(const Size(375, 812));
    addTearDown(() {
      tester.binding.setSurfaceSize(null);
      WorkspaceModePreferences.instance.resetForTest(freeAssemblyMode: false);
      CloudAuthService.instance.setSessionForTesting(loggedIn: false, offlineGuestMode: false);
    });
    WorkspaceModePreferences.instance.resetForTest(freeAssemblyMode: false);
    WorkspaceModePreferences.instance.debugWriterOverride = (_, __) async {};
    CloudAuthService.instance.setSessionForTesting(loggedIn: false, offlineGuestMode: false);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 330,
            height: 760,
            child: HikerAccordionSidebar(
              rules: rules,
              currentRule: rules.first,
              onSelectRule: (r) => picked = r,
              onRefreshRules: () {},
              onOpenImport: () => openedImport = true,
              onOpenCloudPassport: () {},
              onOpenHistory: () {},
              onOpenDownloads: () {},
              onOpenSettings: () => openedSettings = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 普通未登录态：无割裂分组标题，仅展示 最近/应用/缓存，隐藏广场与开发者专区
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('sidebar_group_watch')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_group_developer')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_more')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_search')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_manage')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_history')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_apps')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar_nav_apps')),
        matching: find.text('应用'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('sidebar_nav_settings')),
        matching: find.text('设置'),
      ),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('sidebar_nav_history'))).top,
      lessThan(tester.getRect(find.byKey(const ValueKey('sidebar_nav_apps'))).top),
    );
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('最近')), findsOneWidget);
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('足迹')), findsOneWidget);
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('收藏')), findsOneWidget);
    expect(find.textContaining('最近小程序'), findsNothing);

    // 2. 切换至「应用」即内置搜索框、分组下拉与管理按钮联动
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_apps_manage_btn')), findsOneWidget);
    expect(find.byTooltip('重新读取规则'), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_repo')), findsNothing);
    expect(find.byKey(const ValueKey('apps_mode_tabs')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_group_dropdown')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('sidebar_group_dropdown')), matching: find.text('全部')), findsOneWidget);
    expect(find.textContaining('分组:'), findsNothing);
    expect(find.text('开发中心'), findsNothing);

    await tester.enterText(find.byType(TextField), '音乐');
    await tester.pumpAndSettle();
    expect(find.text('应用_音乐_1'), findsOneWidget);
    expect(find.text('应用_影视_0'), findsNothing);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar_group_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工具').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('sidebar_group_dropdown')), matching: find.text('工具')), findsOneWidget);
    expect(find.textContaining('分组:'), findsNothing);
    expect(find.text('应用_工具_6'), findsOneWidget);

    // 3. 单击小程序直接打开进入主页，不再弹出二次启动提示卡
    await tester.tap(find.text('应用_工具_6'));
    await tester.pump();
    expect(find.byKey(const ValueKey('sidebar_inspected_preview_card')), findsNothing);
    expect(picked?.id, 'r_6');

    // 4. 切回「最近浏览」：直接在第二栏内嵌三 Tab 视图（最近/足迹/收藏），无跳转按钮
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_history')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('完整记录'), findsNothing);
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('最近')), findsOneWidget);
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('足迹')), findsOneWidget);
    expect(find.descendant(of: find.byType(TabBar), matching: find.text('收藏')), findsOneWidget);
    expect(find.textContaining('最近小程序'), findsNothing);

    // 5. 切换「离线缓存」：直接在第二栏内嵌 DownloadsPage，不再出现跳转中间页且提供品类下拉
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_downloads')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(find.text('打开离线缓存'), findsNothing);
    expect(find.byKey(const ValueKey('downloads_type_dropdown')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('downloads_type_dropdown')), matching: find.text('全部')), findsOneWidget);
    expect(find.text('全部 (0)'), findsOneWidget);

    // 6. 点击「应用」顶栏右上角竖向三点按钮原地弹出维护菜单（含管理分组/失效检测/秘密空间）
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('sidebar_apps_manage_btn')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(openedImport, isFalse);
    expect(find.byKey(const ValueKey('sidebar_apps_menu_manage_groups')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_apps_menu_health_check')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_apps_menu_secret_space')), findsOneWidget);
    expect(find.byKey(const ValueKey('manage_group_dropdown')), findsNothing);
    // 关闭弹窗菜单再继续后续页签切换
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 7. 规则仓库已拆分进「应用 → 获取更多」，开启登录后开发者模式解锁「工作台」
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('apps_mode_tabs')), matching: find.text('获取更多')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('搜索精选小程序、规则作者...'), findsOneWidget);
    expect(find.byKey(const ValueKey('market_category_dropdown')), findsOneWidget);
    expect(find.textContaining('分类:'), findsNothing);
    expect(tester.takeException(), isNull);

    CloudAuthService.instance.setSessionForTesting(
      token: 'tok',
      userId: '1',
      username: 'dev',
      loggedIn: true,
      offlineGuestMode: false,
      notify: true,
    );
    await WorkspaceModePreferences.instance.setDeveloperMode(true);
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byKey(const ValueKey('sidebar_group_developer')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_sources')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('sidebar_nav_more')));
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_more')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('开发者工作台'), findsOneWidget);
    expect(find.text('JS 执行引擎与兼容'), findsOneWidget);
    expect(find.text('新建规则'), findsOneWidget);
    expect(find.text('组件仓库与自定义页面'), findsOneWidget);
    expect(find.text('网页规则编辑器 (Web IDE)'), findsOneWidget);
    expect(find.text('代码编译工作台'), findsOneWidget);
    expect(find.text('开发者手册'), findsOneWidget);
    expect(find.text('沙箱离线自检 (56 种组件)'), findsOneWidget);
    expect(find.text('秘密空间管理'), findsNothing);
    expect(find.text('批量管理'), findsNothing);
    expect(find.text('管理分组'), findsNothing);

    // 7b. 底部「帮助」入口包含教程引导与右上角「问题反馈」按钮
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_guide')));
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('tutorial_open_feedback_btn')), findsOneWidget);

    // 8. 点击底部「设置」直接触发跳转系统设置
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_settings')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('前往系统设置'), findsNothing);
    expect(openedSettings, isTrue);
  });

  testWidgets('大屏三分之一抽屉与小屏露边比例，且桌面规则列表贴顶展示无大面积空白', (tester) async {
    expect(HomeMinusOneDrawer.panelWidthFor(267), lessThanOrEqualTo(267));
    expect(HomeMinusOneDrawer.panelWidthFor(320), lessThanOrEqualTo(320));
    expect(HomeMinusOneDrawer.panelWidthFor(390), closeTo(390 * 0.88, 1.0));
    expect(HomeMinusOneDrawer.panelWidthFor(1280), closeTo(1280 / 3, 1.0));
    expect(HomeMinusOneDrawer.panelWidthFor(1920), closeTo(640.0, 1.0));

    var closed = false;
    final rules = buildManyRules();
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: HomeMinusOneDrawer.panelWidthFor(1280),
            height: 760,
            child: HikerAccordionSidebar(
              rules: rules,
              currentRule: rules.first,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
              onClose: () => closed = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ListWheelScrollView), findsNothing);
    expect(find.text('滚动预览 · 点按打开'), findsNothing);
    expect(find.text('应用_影视_0'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar_close_btn')));
    expect(closed, isTrue);
  });

  testWidgets('267dp 窄抽屉显示可辨认导航并可进入离线缓存', (tester) async {
    const viewportWidth = 267.0;
    final panelWidth = HomeMinusOneDrawer.panelWidthFor(viewportWidth);
    await tester.binding.setSurfaceSize(const Size(viewportWidth, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final rules = buildManyRules();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: viewportWidth,
            height: 740,
            child: HikerAccordionSidebar(
              rules: rules,
              currentRule: rules.first,
              basePanelWidth: panelWidth,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('缓存'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_downloads')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const ValueKey('downloads_type_dropdown')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面宽屏与手机端主界面均隐藏「主页 / 搜索 / 最近 / 设置」导航栏，保留极简顶栏', (tester) async {
    Future<void> verifyScreen(Size size) async {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: (_) {},
            showNavigationBar: false,
            useTopBarNavigation: true,
            destinations: const [
              AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
              AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
              AdaptiveNavigationItem(icon: Icons.history_outlined, selectedIcon: Icons.history, label: '最近'),
              AdaptiveNavigationItem(icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: '设置'),
            ],
            body: const Center(child: Text('Body')),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DeepCloudTitleBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('主页'), findsNothing);
      expect(find.text('搜索'), findsNothing);
      expect(find.text('最近'), findsNothing);
      expect(find.text('设置'), findsNothing);
    }

    addTearDown(() => tester.binding.setSurfaceSize(null));
    await verifyScreen(const Size(1280, 800));
    await verifyScreen(const Size(390, 844));
  });

  testWidgets('手机第二栏 200px 极窄宽度下：播放足迹、最近小程序、我的收藏与仓库更新横幅零像素溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final sampleRules = buildManyRules();
    final longHistory = [
      {
        'id': 'h1',
        'rule_title': '超长名称的小程序动漫共和国',
        'series_title': '[4K HDR高码率] 这是超长标题的作品名称',
        'episode_title': '第1271集 终极决战篇',
        'progress': 620,
        'duration': 1440,
      },
      {
        'id': 'h2',
        'rule_title': '影客',
        'series_title': '江南·第二天堂（无损母带版）',
        'episode_title': '第01曲',
        'media_type': 'audio',
        'progress': 95,
        'duration': 260,
      },
    ];
    final recentEntries = [
      (rule: sampleRules[0], visitedAt: DateTime.now().millisecondsSinceEpoch),
      (rule: sampleRules[1], visitedAt: DateTime.now().millisecondsSinceEpoch - 60000),
    ];
    final favItems = [
      {'id': 'f1', 'title': '超长收藏影片标题测试卡片', 'rule_title': '动漫共和国', 'detail_url': 'hiker://empty'},
      {'id': 'f2', 'title': '第二收藏项', 'rule_title': '影客', 'detail_url': 'hiker://empty'},
      {'id': 'f3', 'title': '第三收藏项', 'rule_title': '影客', 'detail_url': 'hiker://empty'},
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 900,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  MarketUpdateBanner(
                    updatableCount: 5,
                    isBatchUpdating: false,
                    doneCount: 0,
                    totalCount: 5,
                    onBatchUpdate: () {},
                  ),
                  SizedBox(
                    height: 220,
                    child: HistoryListTabView(
                      history: longHistory,
                      historyRules: const ['全部', '超长名称的小程序动漫共和国', '影客'],
                      historyRuleCounts: const {'超长名称的小程序动漫共和国': 1, '影客': 1},
                      displayList: longHistory,
                      selectedHistoryRule: '全部',
                      rulesByTitle: {'影客': sampleRules[0]},
                      hasMore: false,
                      isLoadingMore: false,
                      onLoadMore: () {},
                      onSelectHistoryRule: (_) {},
                      onOpenHistoryItem: (_) {},
                    ),
                  ),
                  SizedBox(
                    height: 160,
                    child: RecentRulesTabView(
                      entries: recentEntries,
                      currentRuleId: sampleRules[0].id,
                      onSelectRule: (_) {},
                      onRemoveRule: (_) {},
                    ),
                  ),
                  SizedBox(
                    height: 160,
                    child: FavoritesGridTabView(
                      favorites: favItems,
                      rulesByTitle: {'影客': sampleRules[0]},
                      onRemoveFavorite: (_) {},
                      onRefresh: () {},
                    ),
                  ),
                  DownloadTaskCard(
                    task: const {
                      'id': 'dl_1',
                      'series_title': '[4K 高码率] 超长片名测试下载任务卡片',
                      'episode_title': '第12集 决战',
                      'rule_title': '动漫共和国',
                      'status': 'completed',
                      'progress': 1.0,
                      'total_bytes': 104857600,
                      'downloaded_bytes': 104857600,
                    },
                    mediaType: DownloadMediaType.video,
                    liveStatus: 'completed',
                    liveProgress: 1.0,
                    liveBytes: 104857600,
                    onOpenCompleted: () {},
                    onDelete: () {},
                  ),
                  DownloadSeriesGroupCard(
                    group: const DownloadSeriesGroup(
                      groupKey: 'g_1',
                      seriesName: '超长剧集名称防溢出聚合分组卡片',
                      mediaType: DownloadMediaType.video,
                      tasks: [
                        {
                          'id': 'dl_g1',
                          'series_title': '超长剧集名称防溢出聚合分组卡片',
                          'episode_title': '第01集',
                          'status': 'completed',
                          'progress': 1.0,
                          'total_bytes': 52428800,
                        },
                      ],
                      totalBytes: 52428800,
                      completedCount: 1,
                      activeCount: 0,
                      averageProgress: 1.0,
                      latestCreatedAt: 1700000000,
                    ),
                    isCollapsed: true,
                    statusResolver: (t) => t['status'] as String? ?? 'completed',
                    progressResolver: (t) => (t['progress'] as num?)?.toDouble() ?? 1.0,
                    bytesResolver: (t) => (t['total_bytes'] as num?)?.toInt() ?? 0,
                    onToggleCollapse: () {},
                    onDeleteSeries: () {},
                    onDeleteTask: (_) {},
                  ),
                  const SizedBox(
                    height: 360,
                    child: FeedbackDialog(embedded: true),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('history_rule_dropdown')), findsOneWidget);
    expect(find.text('来源: 全部 (2)'), findsOneWidget);
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('一键全部更新'), findsOneWidget);
    expect(find.text('应用_影视_0'), findsOneWidget);
    expect(find.text('超长剧集名称防溢出聚合分组卡片'), findsOneWidget);
  });
}
