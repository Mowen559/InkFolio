import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/media_webview_tile.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/scroll_button_bar.dart';
import 'package:deepcloud_mobile/presentation/components/device_simulator_wrapper.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_memory.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_remote_input_host.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';

class _PhoneTvWebPosterHarness extends StatefulWidget {
  final List<RuleItem> items;
  final ScrollController scrollController;
  final TvFocusMemoryController memoryController;

  const _PhoneTvWebPosterHarness({
    required this.items,
    required this.scrollController,
    required this.memoryController,
  });

  @override
  State<_PhoneTvWebPosterHarness> createState() => _PhoneTvWebPosterHarnessState();
}

class _PhoneTvWebPosterHarnessState extends State<_PhoneTvWebPosterHarness>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drawer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  final List<HikerRule> _rules = [
    HikerRule(id: 'r1', title: '疯狂影视', author: '测试', group: '影视', url: 'hiker://empty'),
  ];

  @override
  void dispose() {
    _drawer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = _drawer.value > 0 || _drawer.status == AnimationStatus.forward;
    final portalBody = TvFocusMemoryScope(
      contextId: 'poster_harness',
      controller: widget.memoryController,
      scrollController: widget.scrollController,
      items: widget.items,
      ready: true,
      child: ColTypeSliverBuilder.buildPortalScrollView(
        controller: widget.scrollController,
        horizontalPadding: 10,
        verticalPadding: 6,
        maxWidth: double.infinity,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        items: widget.items,
        onItemTap: (_) {},
      ),
    );
    return MaterialApp(
      builder: (ctx, child) => TvRemoteInputHost(
        child: DeviceSimulatorWrapper(
          child: Transform.scale(
            scale: 0.75,
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 30, bottom: 16),
                viewPadding: EdgeInsets.only(top: 30, bottom: 16),
              ),
              child: child!,
            ),
          ),
        ),
      ),
      home: AnimatedBuilder(
        animation: _drawer,
        builder: (ctx, _) => Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: open,
              child: TvNavigationScope(
                child: AdaptiveScaffold(
                  currentIndex: 0,
                  destinations: const [],
                  showNavigationBar: false,
                  onNavigationChanged: (_) {},
                  useTopBarNavigation: true,
                  showTitleBar: true,
                  showSearch: true,
                  showMenuButton: true,
                  onMenuTap: () => _drawer.forward(),
                  onSearchTap: () {},
                  body: portalBody,
                ),
              ),
            ),
            HomeMinusOneDrawer(
              animation: _drawer,
              controller: _drawer,
              panelWidth: 300,
              rules: _rules,
              currentRule: _rules.first,
              onSelectRule: (_) => _drawer.reverse(),
              onRefreshRules: () {},
              onOpenImport: () {},
              onClose: () => _drawer.reverse(),
            ),
          ],
        ),
      ),
    );
  }
}

List<RuleItem> _buildCrazyMoviesItems(RuleItem posterItem) => [
      posterItem,
      for (final t in ['最新', '电影', '剧集', '综艺', '动漫', '短剧', '纪录片', '少儿'])
        RuleItem(title: t, url: 'hiker://empty#$t', colType: ArticleColType.scrollButton),
      RuleItem(title: '', colType: ArticleColType.lineBlank),
      for (final g in ['电影', '动作片', '喜剧片', '爱情片', '科幻片', '恐怖片', '剧情片', '战争片', '动画片', '悬疑片', '犯罪片', '奇幻片', '家庭片'])
        RuleItem(title: g, url: 'hiker://empty#$g', colType: ArticleColType.scrollButton),
      RuleItem(title: '疯狂影视 · 最新 · 本页 125 部', colType: ArticleColType.text1),
      ...List.generate(
        125,
        (i) => RuleItem(title: '影片 $i', url: 'hiker://empty#m$i', colType: ArticleColType.movie3),
      ),
    ];

void main() {
  setUp(() {
    ScrollButtonBar.clearExpandedMemoryForTest();
  });
  tearDown(() {
    MediaWebviewTile.debugWebviewBuilderOverride = null;
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.overrideModeNotifier.value = FormFactorOverride.auto;
  });

  for (final override in [FormFactorOverride.phone, FormFactorOverride.tv]) {
    testWidgets('顶部含内嵌 WebView 海报(含内部平台视图焦点)且滚动至综艺置顶时，按上键可回焦并抵达顶栏 (${override.name})',
        (tester) async {
      DeviceProfile.overrideMode = override;
      DeviceProfile.overrideModeNotifier.value = override;
      await tester.binding.setSurfaceSize(const Size(1200, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final childPlatformFocus = FocusNode(debugLabel: 'platform-webview-swallow');
      addTearDown(childPlatformFocus.dispose);

      MediaWebviewTile.debugWebviewBuilderOverride = (_, item, height) => Focus(
            focusNode: childPlatformFocus,
            onKeyEvent: (_, __) => KeyEventResult.handled,
            child: SizedBox(height: height, child: Center(child: Text(item.title))),
          );

      final items = _buildCrazyMoviesItems(
        RuleItem(
          title: 'WebView海报',
          url: 'https://example.com/poster.html',
          desc: '260',
          colType: ArticleColType.x5WebviewSingle,
        ),
      );
      final scroll = ScrollController();
      final memory = TvFocusMemoryController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _PhoneTvWebPosterHarness(items: items, scrollController: scroll, memoryController: memory),
      );
      await tester.pumpAndSettle();

      // 模拟向下滚动，使 WebView 海报完全滚出顶部，第一行「综艺」停在顶栏下方
      scroll.jumpTo(268);
      await tester.pumpAndSettle();

      final varietyFinder = find.ancestor(of: find.text('综艺'), matching: find.byType(TvFocusable)).first;
      final varietyFocus = tester.widget<Focus>(
        find.descendant(of: varietyFinder, matching: find.byType(Focus)).first,
      ).focusNode!;
      varietyFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(varietyFocus.hasPrimaryFocus, isTrue);

      // 第 1 次上键：从「综艺」回到 WebView 海报，绝不能跌入底层平台视图焦点
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(childPlatformFocus.hasPrimaryFocus, isFalse, reason: 'WebView 内部平台视图不得抢占遥控器焦点');
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'embedded-webview-card');

      // 第 2 次上键：从 WebView 海报继续上移到达顶栏菜单并打开侧边栏
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final afterTopUp = FocusManager.instance.primaryFocus;
      final stillInScroll = afterTopUp?.context?.findAncestorWidgetOfExactType<CustomScrollView>() != null;
      expect(stillInScroll, isFalse, reason: '从 WebView 海报按上键应到达顶栏');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('疯狂影视'), findsWidgets);
    });

    testWidgets('顶部含 SlideX WebView 轮播海报时，滚动至综艺后按上键不形成断点且可抵顶栏 (${override.name})',
        (tester) async {
      DeviceProfile.overrideMode = override;
      DeviceProfile.overrideModeNotifier.value = override;
      await tester.binding.setSurfaceSize(const Size(1200, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final items = _buildCrazyMoviesItems(
        RuleItem(
          title: 'SlideX海报',
          url: 'hiker://files/SlideX.html',
          colType: ArticleColType.x5WebviewSingle,
          extra: {
            'slides': [
              {'title': '海报A', 'img': '', 'url': 'hiker://empty#a'},
              {'title': '海报B', 'img': '', 'url': 'hiker://empty#b'},
              {'title': '海报C', 'img': '', 'url': 'hiker://empty#c'},
            ],
          },
        ),
      );
      final scroll = ScrollController();
      final memory = TvFocusMemoryController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _PhoneTvWebPosterHarness(items: items, scrollController: scroll, memoryController: memory),
      );
      await tester.pumpAndSettle();

      scroll.jumpTo(250);
      await tester.pumpAndSettle();

      final varietyFinder = find.ancestor(of: find.text('综艺'), matching: find.byType(TvFocusable)).first;
      final varietyFocus = tester.widget<Focus>(
        find.descendant(of: varietyFinder, matching: find.byType(Focus)).first,
      ).focusNode!;
      varietyFocus.requestFocus();
      await tester.pumpAndSettle();

      var reachedTopBar = false;
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        final primary = FocusManager.instance.primaryFocus;
        final inScroll = primary?.context?.findAncestorWidgetOfExactType<CustomScrollView>() != null;
        if (!inScroll && primary != null) {
          reachedTopBar = true;
          break;
        }
      }
      expect(reachedTopBar, isTrue, reason: 'SlideX WebView 海报上方不得形成向上断点 (${override.name})');
    });

    testWidgets('顶部含 HeroPosterBannerTile 海报且滚动至综艺后按上键可回焦并抵达顶栏 (${override.name})',
        (tester) async {
      DeviceProfile.overrideMode = override;
      DeviceProfile.overrideModeNotifier.value = override;
      await tester.binding.setSurfaceSize(const Size(1200, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final items = _buildCrazyMoviesItems(
        RuleItem(
          title: '二级海报',
          url: 'hiker://files/cache/二级X5样式.html?title=疯狂推荐&img=',
          colType: ArticleColType.x5WebviewSingle,
        ),
      );
      final scroll = ScrollController();
      final memory = TvFocusMemoryController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _PhoneTvWebPosterHarness(items: items, scrollController: scroll, memoryController: memory),
      );
      await tester.pumpAndSettle();

      scroll.jumpTo(180);
      await tester.pumpAndSettle();

      final varietyFinder = find.ancestor(of: find.text('综艺'), matching: find.byType(TvFocusable)).first;
      final varietyFocus = tester.widget<Focus>(
        find.descendant(of: varietyFinder, matching: find.byType(Focus)).first,
      ).focusNode!;
      varietyFocus.requestFocus();
      await tester.pumpAndSettle();

      var reachedTopBar = false;
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        final primary = FocusManager.instance.primaryFocus;
        final inScroll = primary?.context?.findAncestorWidgetOfExactType<CustomScrollView>() != null;
        if (!inScroll && primary != null) {
          reachedTopBar = true;
          break;
        }
      }
      expect(reachedTopBar, isTrue, reason: 'HeroPosterBannerTile 海报不得形成向上断点 (${override.name})');
    });
  }

  testWidgets('高海报与顶栏纵向交叠（通顶或回滚动画中）且存在底栏时，按上键直达顶栏而不误入底栏',
      (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.phone;
    DeviceProfile.overrideModeNotifier.value = FormFactorOverride.phone;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final menuBtn = FocusNode(debugLabel: 'top-menu-btn');
    final posterBtn = FocusNode(debugLabel: 'tall-webview-poster');
    final navBtn = FocusNode(debugLabel: 'bottom-nav-btn');
    addTearDown(() {
      menuBtn.dispose();
      posterBtn.dispose();
      navBtn.dispose();
    });

    final scrollCtrl = ScrollController(initialScrollOffset: 140);
    addTearDown(scrollCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: TvNavigationScope(
          child: Scaffold(
            extendBodyBehindAppBar: true,
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: Padding(
                padding: const EdgeInsets.only(top: 16, left: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(
                    focusNode: menuBtn,
                    onTap: () {},
                    child: const SizedBox(width: 36, height: 36, child: Icon(Icons.menu)),
                  ),
                ),
              ),
            ),
            body: SingleChildScrollView(
              controller: scrollCtrl,
              child: Column(
                children: [
                  TvFocusable(
                    focusNode: posterBtn,
                    autoFocus: true,
                    onTap: () {},
                    child: const SizedBox(height: 280, width: double.infinity, child: Text('高海报')),
                  ),
                  const SizedBox(height: 900),
                ],
              ),
            ),
            bottomNavigationBar: SizedBox(
              height: 60,
              child: Center(
                child: TvFocusable(
                  focusNode: navBtn,
                  onTap: () {},
                  child: const SizedBox(width: 80, height: 40, child: Text('首页')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(posterBtn.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(menuBtn.hasPrimaryFocus, isTrue, reason: '高海报局部上滑穿过顶栏时按上键应到达顶栏菜单，不得卡死或跳入底栏');
    expect(navBtn.hasPrimaryFocus, isFalse);
  });
}
