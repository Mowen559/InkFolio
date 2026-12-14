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
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_tv_focus.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';

class _PortalWithSidebarHarness extends StatefulWidget {
  final List<RuleItem> items;
  final ScrollController scrollController;

  const _PortalWithSidebarHarness({
    required this.items,
    required this.scrollController,
  });

  @override
  State<_PortalWithSidebarHarness> createState() =>
      _PortalWithSidebarHarnessState();
}

class _PortalWithSidebarHarnessState extends State<_PortalWithSidebarHarness>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drawer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  final List<HikerRule> _rules = [
    HikerRule(
        id: 'r1',
        title: '测试站点',
        author: '测试',
        group: '影视',
        url: 'hiker://empty'),
  ];

  @override
  void dispose() {
    _drawer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open =
        _drawer.value > 0 || _drawer.status == AnimationStatus.forward;
    return MaterialApp(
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
                  onNavigationChanged: (_) {},
                  useTopBarNavigation: true,
                  showTitleBar: true,
                  showSearch: true,
                  showMenuButton: true,
                  onMenuTap: () => _drawer.forward(),
                  onSearchTap: () {},
                  body: ColTypeSliverBuilder.buildPortalScrollView(
                    controller: widget.scrollController,
                    horizontalPadding: 24,
                    verticalPadding: 8,
                    maxWidth: 1200,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    items: widget.items,
                    onItemTap: (_) {},
                  ),
                ),
              ),
            ),
            HomeMinusOneDrawer(
              animation: _drawer,
              controller: _drawer,
              panelWidth: 380,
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

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() {
    MediaWebviewTile.debugWebviewBuilderOverride = null;
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });

  testWidgets('内嵌 x5_webview_single 卡片可被遥控器识别、响应左右与确认并上下退场',
      (tester) async {
    final steps = <int>[];
    var activations = 0;
    final top = FocusNode(debugLabel: 'top-item');
    final webNode = FocusNode(debugLabel: 'webview-item');
    final bottom = FocusNode(debugLabel: 'bottom-item');
    addTearDown(() {
      top.dispose();
      webNode.dispose();
      bottom.dispose();
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TvNavigationScope(
          child: Column(
            children: [
              TvFocusable(
                focusNode: top,
                autoFocus: true,
                onTap: () {},
                child: const SizedBox(width: 200, height: 48, child: Text('顶部')),
              ),
              EmbeddedWebviewTvFocusFrame(
                height: 220,
                focusNode: webNode,
                onTvStep: steps.add,
                onTvActivate: () => activations++,
                child: const ColoredBox(
                  key: ValueKey('embedded-surface'),
                  color: Colors.black,
                  child: Center(child: Text('WebView 轮播')),
                ),
              ),
              TvFocusable(
                focusNode: bottom,
                onTap: () {},
                child: const SizedBox(width: 200, height: 48, child: Text('底部')),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(top.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(webNode.hasPrimaryFocus, isTrue, reason: '下键应聚焦内嵌 WebView 卡片');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(steps, [1, -1]);
    expect(activations, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(bottom.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(webNode.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(top.hasPrimaryFocus, isTrue);

    expect(EmbeddedWebviewScripts.tvDpadNavigationScript, contains('__dcTvStep'));
    expect(
        EmbeddedWebviewScripts.tvDpadNavigationScript, contains('__dcTvActivate'));
  });

  testWidgets('虚拟化长列表底部含顶部内嵌 WebView 时，一路按上键可到达顶栏并打开侧边栏',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    MediaWebviewTile.debugWebviewBuilderOverride = (_, item, height) =>
        Container(height: height, color: Colors.black87, child: Text(item.title));

    final tappedItems = <String>[];
    final items = <RuleItem>[
      RuleItem(
        title: '顶部轮播网页',
        url: 'https://example.com/banner.html',
        desc: '220',
        colType: ArticleColType.x5WebviewSingle,
      ),
      ...List.generate(
        54,
        (i) => RuleItem(
          title: '片单 $i',
          url: 'hiker://empty#$i',
          colType: ArticleColType.movie3,
        ),
      ),
    ];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      _PortalWithSidebarHarness(items: items, scrollController: scroll),
    );
    await tester.pumpAndSettle();

    // 确认顶部 WebView 可经由 MediaWebviewTile 聚焦并响应确认
    final webFinder = find.text('顶部轮播网页');
    expect(webFinder, findsOneWidget);

    // 直接通过下键滚到底部（跨 18+ 行片单）
    for (var i = 0; i < 24; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(scroll.offset, greaterThan(200), reason: '列表应已向下滚动到底部区域');

    // 从底部持续按上键，直到到达顶栏（菜单或搜索栏）
    var reachedWebview = false;
    var reachedMenu = false;
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
      if (label == 'embedded-webview-card') reachedWebview = true;
      final ctx = FocusManager.instance.primaryFocus?.context;
      final inScroll = ctx != null &&
          (ctx.findAncestorWidgetOfExactType<SingleChildScrollView>() != null ||
              ctx.findAncestorWidgetOfExactType<CustomScrollView>() != null);
      if (ctx != null && !inScroll) {
        if (ctx.findAncestorWidgetOfExactType<Tooltip>()?.message?.contains('负一屏') !=
            true) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
        }
        reachedMenu = true;
        break;
      }
    }

    expect(reachedWebview, isTrue, reason: '从底部往上应识别并经过顶部内嵌 WebView 卡片');
    expect(reachedMenu, isTrue, reason: '从底部持续按上键应到达顶栏菜单按钮');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('测试站点'), findsWidgets, reason: '按下确认后应成功呼出侧边栏');
    expect(tappedItems, isEmpty);
  });

  testWidgets('虚拟化长列表第 0 行为不可聚焦占位时，按上键仍能越过并打开侧边栏',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final items = <RuleItem>[
      RuleItem(title: '不可聚焦标题行', url: '', colType: ArticleColType.text1),
      ...List.generate(
        54,
        (i) => RuleItem(
          title: '剧集 $i',
          url: 'hiker://empty#$i',
          colType: ArticleColType.text4,
        ),
      ),
    ];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      _PortalWithSidebarHarness(items: items, scrollController: scroll),
    );
    await tester.pumpAndSettle();

    // 向下到底部
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }

    var reachedTopBar = false;
    for (var i = 0; i < 25; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx != null &&
          ctx.findAncestorWidgetOfExactType<SingleChildScrollView>() == null &&
          ctx.findAncestorWidgetOfExactType<CustomScrollView>() == null) {
        reachedTopBar = true;
        break;
      }
    }
    expect(reachedTopBar, isTrue, reason: '即使第 0 行不可聚焦，也必须越过滚动区回到顶栏');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('测试站点'), findsWidgets);
  });

  testWidgets('非虚拟化短列表滚动到底部后，按上键优先回溯页内顶部 WebView 再到达顶栏开侧边栏',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    MediaWebviewTile.debugWebviewBuilderOverride = (_, item, height) =>
        Container(height: height, color: Colors.black87, child: Text(item.title));

    final items = <RuleItem>[
      RuleItem(
        title: '短列表轮播',
        url: 'https://example.com/banner.html',
        desc: '240',
        colType: ArticleColType.x5WebviewSingle,
      ),
      ...List.generate(
        18,
        (i) => RuleItem(
          title: '卡片 $i',
          url: 'hiker://empty#$i',
          colType: ArticleColType.movie3,
        ),
      ),
    ];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      _PortalWithSidebarHarness(items: items, scrollController: scroll),
    );
    await tester.pumpAndSettle();

    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(scroll.offset, greaterThan(100));

    var visitedWebview = false;
    var opened = false;
    for (var i = 0; i < 14; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      final primary = FocusManager.instance.primaryFocus;
      if (primary?.debugLabel == 'embedded-webview-card') {
        visitedWebview = true;
      }
      final inScroll = primary?.context
              ?.findAncestorWidgetOfExactType<SingleChildScrollView>() !=
          null;
      if (!inScroll) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        opened = find.text('测试站点').evaluate().isNotEmpty;
        break;
      }
    }

    expect(visitedWebview, isTrue, reason: '短列表从底往上也应停靠并识别顶部内嵌 WebView');
    expect(opened, isTrue, reason: '到达顶部后再按上即可打开侧边栏');
  });
}
