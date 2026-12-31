import 'dart:convert';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/together/together_room_api.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CapabilityBaseRegistry.instance.resetForTesting();
    ContributionRegistry.instance.resetAllForTest();
  });

  group('一起听看鉴权、底座隐藏与搜索悬浮抑制', () {
    test('TogetherRoomApiClient 透传每请求 DPoP 设备证明请求头', () async {
      final capturedHeaders = <Map<String, dynamic>>[];
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedHeaders.add(Map<String, dynamic>.from(options.headers));
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': '200', 'data': []},
          ));
        },
      ));
      final api = TogetherRoomApiClient(
        dioProvider: () => dio,
        authProvider: () => (
          baseUrl: 'https://example.com',
          token: 'jwt-1',
          userId: '10',
          nickname: 'tester',
          avatar: '',
          isLoggedIn: true,
        ),
        headersProvider: (method, path) async => {
          'Authorization': 'Bearer jwt-1',
          'X-Device-Public-Key': 'pub-key',
          'X-Device-Timestamp': '1700000000',
          'X-Device-Nonce': 'nonce-$method-$path',
          'X-Device-Proof': 'sig',
        },
      );

      await api.listRooms();
      expect(capturedHeaders, hasLength(1));
      expect(capturedHeaders.first['X-Device-Public-Key'], equals('pub-key'));
      expect(capturedHeaders.first['X-Device-Nonce'], equals('nonce-GET-/api/music/room/list'));
    });

    test('轻量规则元数据缺失 sourceJson 时仍隐藏能力底座并抑制全网搜索悬浮', () {
      const togetherJson = '''
{
  "kind": "DeepApp",
  "schemaVersion": "1.0",
  "engine": "deep-dsl-v1",
  "capabilityBase": true,
  "app": { "id": "together-room", "name": "一起听 · 一起看", "version": 2, "entryPage": "sidebar_room", "capabilityBase": true, "hiddenInLauncher": true },
  "contributes": { "slots": [{ "id": "s1", "slot": "sidebar.panel", "label": "一起听·看", "entryPage": "sidebar_room" }] },
  "pages": { "sidebar_room": { "title": "一起听 · 一起看", "root": { "id": "r1", "type": "Column" } } }
}''';
      expect(DeepAppPackage.shouldHideHomeSearchForSourceJson(togetherJson), isTrue);

      CapabilityBaseRegistry.instance.recordDeclaredKeys(['together-room', 'rule-together-1']);
      final lightweightRule = HikerRule(
        id: 'rule-together-1',
        title: '一起听 · 一起看',
        author: 'DeepCloud',
        type: 'deep_app',
        url: 'deepapp://together-room',
      );
      expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(lightweightRule), isTrue);

      // #1166 契约：仅声明 sidebar.panel 不再隐式判定为隐藏能力底座，需显式 capabilityBase 或 recordDeclaredKeys
      CapabilityBaseRegistry.instance.resetForTesting();
      ContributionRegistry.instance.registerDeepApp(
        DeepAppPackage.fromJson(Map<String, dynamic>.from(jsonDecode(togetherJson) as Map)),
      );
      expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(lightweightRule), isFalse);
    });
  });

  group('侧边栏窄屏友好收起交互', () {
    testWidgets('窄屏保留右侧可点遮罩，并支持左滑与独立「收起」按钮关闭', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ctrl = AnimationController(vsync: const TestVSync(), duration: const Duration(milliseconds: 200))
        ..value = 1.0;
      addTearDown(ctrl.dispose);

      var closeCalls = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              HomeMinusOneDrawer(
                animation: ctrl,
                controller: ctrl,
                panelWidth: HomeMinusOneDrawer.panelWidthFor(390),
                rules: [HikerRule(id: '1', title: '测试规则', author: 'a', url: 'hiker://empty')],
                currentRule: null,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onClose: () => closeCalls++,
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '初始渲染不应溢出');

      // 1. 点击右缘露出的遮罩区（x=380）即可关闭
      await tester.tapAt(const Offset(380, 400));
      await tester.pump();
      expect(closeCalls, equals(1));

      // 2. 在抽屉内部向左滑动手势即可触发关闭
      ctrl.value = 1.0;
      await tester.fling(find.byKey(const ValueKey('sidebar_close_btn')), const Offset(-260, 0), 900);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '初始渲染不应溢出');
      expect(closeCalls, greaterThanOrEqualTo(2));

      // 3. 点击左侧底部清晰的「收起」按钮关闭
      ctrl.value = 1.0;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '初始渲染不应溢出');
      await tester.tap(find.text('收起'));
      await tester.pump();
      expect(closeCalls, greaterThanOrEqualTo(3));
    });
  });

  group('影视剧集完整提取防漏选与特辑不合并', () {
    test('保留带副标题、画质后缀、text_1 列表及番外/彩蛋分集', () {
      final items = <RuleItem>[
        RuleItem(title: '第01集 暴雨夜的秘密', url: 'https://example.com/v/1', colType: ArticleColType.flexButton),
        RuleItem(title: '第02集 4K超清', url: 'https://example.com/v/2', colType: ArticleColType.flexButton),
        RuleItem(title: 'EP03 官方直连', url: 'https://example.com/v/3', colType: ArticleColType.scrollButton),
        RuleItem(title: '第04集 终局之战：漫长的告别与新生', url: 'https://example.com/v/4', colType: ArticleColType.text1),
        RuleItem(title: '第01集 番外篇', url: 'https://example.com/v/sp1', colType: ArticleColType.flexButton),
      ];

      for (final it in items) {
        expect(MultiLineAggregator.isPlayableEpisode(it), isTrue, reason: 'MultiLineAggregator missed: ${it.title}');
        expect(EpisodeCluster.isPlayableEpisode(it), isTrue, reason: 'EpisodeCluster missed: ${it.title}');
      }

      final aggregated = MultiLineAggregator.aggregateAndCollapseEpisodes(items, enabled: true);
      expect(aggregated.length, equals(5));
      expect(aggregated.map((e) => e.episodeKey).toSet().length, equals(5));
    });

    test('红果短剧多季 1-1/1-40/2-1 分集全量保留且不误收季标题与分页按钮', () {
      const playLazy = 'https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/bookmall/tab/v?fq=detail&v=v1#noLoading#@lazyRule=.js:1';
      final items = <RuleItem>[
        RuleItem(
          title: '第1季 · 共 80 集',
          url: playLazy,
          colType: ArticleColType.text1,
          extra: const {'id': 'rgst1_0', 'cls': 'rgsh'},
        ),
        RuleItem(title: '1-40', url: "hiker://empty@lazyRule=.js:putMyVar('p','1');refreshPage(true);", colType: ArticleColType.scrollButton),
        for (int i = 1; i <= 45; i++)
          RuleItem(
            title: '1-$i',
            url: 'https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/bookmall/tab/v?fq=detail&v=s1e$i#noLoading#@lazyRule=.js:1',
            colType: ArticleColType.text5,
          ),
        for (int i = 1; i <= 5; i++)
          RuleItem(
            title: '2-$i',
            url: 'https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/bookmall/tab/v?fq=detail&v=s2e$i#noLoading#@lazyRule=.js:1',
            colType: ArticleColType.text5,
          ),
      ];

      final aggregated = MultiLineAggregator.aggregateAndCollapseEpisodes(items, enabled: true);
      expect(aggregated.length, equals(50));
      expect(aggregated.first.displayTitle, equals('1-1'));
      expect(aggregated[39].displayTitle, equals('1-40'));
      expect(aggregated.last.displayTitle, equals('2-5'));
      expect(aggregated.map((e) => e.episodeKey).toSet().length, equals(50));
    });

    testWidgets('窄屏激活一起听·看面板时左栏自动收窄为54px图标轨，宽屏保持双栏并触发抽屉扩宽回调', (tester) async {
      ContributionRegistry.instance.registerBundle(
        const ContributionBundle(
          providerId: 'together-room',
          slots: [
            ContributedSlotDescriptor(
              id: 'together_sidebar',
              providerId: 'together-room',
              slot: 'sidebar.panel',
              label: '一起听·看',
              icon: 'groups',
              entryPage: 'sidebar_room',
            ),
          ],
        ),
      );

      expect(HomeMinusOneDrawer.panelWidthFor(1200), equals(400.0));
      expect(HomeMinusOneDrawer.widePanelWidthFor(1200), equals(576.0));
      expect(HomeMinusOneDrawer.widePanelWidthFor(420), closeTo(369.6, 0.01));

      final sampleRule = HikerRule(
        id: 'sample_1',
        title: '示例规则',
        group: '影视',
        author: 'tester',
        url: 'hiker://empty',
      );

      bool? expandedWide;
      await tester.binding.setSurfaceSize(const Size(440, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 380,
              height: 820,
              child: HikerAccordionSidebar(
                rules: [sampleRule],
                currentRule: sampleRule,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onOpenCloudPassport: () {},
                onOpenHistory: () {},
                onOpenDownloads: () {},
                onOpenSettings: () {},
                onRichPanelExpandedChanged: (v) => expandedWide = v,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '初始渲染不应溢出');

      final dynFinder = find.text('一起听·看');
      if (dynFinder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          dynFinder,
          120,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(dynFinder, findsOneWidget);
      await tester.tap(dynFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      expect(tester.takeException(), isNull);
      expect(expandedWide, isTrue);
      final tooltipFinder = find.byTooltip('一起听·看');
      expect(tooltipFinder, findsOneWidget);
      final narrowTileWidth = tester.getSize(tooltipFinder).width;
      expect(narrowTileWidth, lessThanOrEqualTo(54.0));

      await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 't=0 帧不应溢出');
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.takeException(), isNull, reason: 't=220ms 帧不应溢出');
      expect(expandedWide, isFalse);
      final restoredTileWidth = tester.getSize(find.byKey(const ValueKey('sidebar_nav_apps'))).width;
      expect(restoredTileWidth, greaterThan(100.0));
    });

    testWidgets('桌面宽屏在普通项、宽面板项与动态插槽间切换时左栏宽度恒定不抖动', (tester) async {
      ContributionRegistry.instance.registerBundle(
        const ContributionBundle(
          providerId: 'together-room',
          slots: [
            ContributedSlotDescriptor(
              id: 'together_sidebar',
              providerId: 'together-room',
              slot: 'sidebar.panel',
              label: '一起听·看',
              icon: 'groups',
              entryPage: 'sidebar_room',
            ),
          ],
        ),
      );
      addTearDown(() => ContributionRegistry.instance.unregisterPackage('together-room'));

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final ctrl = AnimationController(vsync: const TestVSync(), duration: const Duration(milliseconds: 200))
        ..value = 1.0;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                HomeMinusOneDrawer(
                  animation: ctrl,
                  controller: ctrl,
                  panelWidth: HomeMinusOneDrawer.panelWidthFor(1280),
                  rules: [HikerRule(id: '1', title: '测试规则', author: 'a', url: 'hiker://empty')],
                  currentRule: null,
                  onSelectRule: (_) {},
                  onRefreshRules: () {},
                  onOpenImport: () {},
                  onClose: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      final baseTileWidth = tester.getSize(find.byKey(const ValueKey('sidebar_nav_history'))).width;

      for (final target in [
        find.byKey(const ValueKey('sidebar_nav_guide')),
        find.byKey(const ValueKey('sidebar_nav_apps')),
        find.text('一起听·看'),
        find.byKey(const ValueKey('sidebar_nav_history')),
      ]) {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pump();
        expect(tester.getSize(find.byKey(const ValueKey('sidebar_nav_history'))).width, closeTo(baseTileWidth, 0.01), reason: 't=0 target=$target');
        await tester.pump(const Duration(milliseconds: 90));
        expect(tester.getSize(find.byKey(const ValueKey('sidebar_nav_history'))).width, closeTo(baseTileWidth, 0.01), reason: 't=90 target=$target');
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.getSize(find.byKey(const ValueKey('sidebar_nav_history'))).width, closeTo(baseTileWidth, 0.01), reason: 't=290 target=$target');
        expect(tester.takeException(), isNull);
      }
    });
  });
}
