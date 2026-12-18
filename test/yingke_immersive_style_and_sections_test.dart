import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/dsl/dsl_home_sections_loader.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_v2_action_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_atomic_and_cards.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_clean_poster_card.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_capsule_shell.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_immersive_hero_banner.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_shell_widgets.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_v3_widgets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_bottom_controls_layout.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DslHomeSectionsLoader filters placeholders, caps counts, and falls back to categories stage', () async {
    final dio = Dio();
    final calls = <String>[];

    Future<dynamic> mockQuery(
      Map<String, dynamic> step, {
      required String hostAppId,
      required Dio dio,
      CancelToken? cancelToken,
    }) async {
      final stage = '${step['stage']}';
      calls.add('$stage:${step['category'] ?? ''}');
      if (stage == 'categories') {
        return [
          {'label': '全部', 'value': '0'},
          {'label': '推荐', 'value': 'rec'},
          {'label': '电影', 'value': '1'},
          {'label': '空分类', 'value': 'empty'},
          {'label': '电视剧', 'value': '2'},
          {'label': '动漫', 'value': '3'},
        ];
      }
      final cat = '${step['category']}';
      if (cat == 'empty') return const <Map<String, dynamic>>[];
      return List.generate(
        8,
        (i) => {'id': '${cat}_$i', 'title': '$cat-$i', 'cover': ''},
      );
    }

    final sections = await DslHomeSectionsLoader.load(
      const {'stage': 'homeSections', 'maxCategories': 2, 'maxItemsPerCategory': 6},
      hostAppId: 'biecuile-shell-template',
      dio: dio,
      queryStage: mockQuery,
    );

    expect(calls.first, 'categories:');
    expect(sections.length, 2);
    expect(sections[0]['title'], '电影');
    expect((sections[0]['items'] as List).length, 6);
    expect(sections[1]['title'], '电视剧');
    expect((sections[1]['items'] as List).length, 6);
  });

  test('DslHomeSectionsLoader emits progressive partial sections and unwraps Map list payloads', () async {
    final dio = Dio();
    final partials = <int>[];
    final slowGate = Completer<void>();

    final future = DslHomeSectionsLoader.load(
      const {
        'stage': 'homeSections',
        'bypassCache': true,
        'categories': [
          {'label': '电影', 'value': '1'},
          {'label': '缓慢分类', 'value': 'slow'},
        ],
        'maxCategories': 4,
        'maxItemsPerCategory': 6,
      },
      hostAppId: 'biecuile-shell-template',
      dio: dio,
      onPartial: (list) => partials.add(list.length),
      queryStage: (step, {required hostAppId, required dio, cancelToken}) async {
        if ('${step['category']}' == '1') {
          return {
            'list': [
              {'id': 'm1', 'title': '电影1'},
            ],
          };
        }
        await slowGate.future;
        return [
          {'id': 's1', 'title': '慢片1'},
        ];
      },
    );

    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(partials, [1]);

    slowGate.complete();
    final done = await future;
    expect(done.length, 2);
    expect(partials.last, 2);
  });

  testWidgets('DslCleanPosterCard renders title & top-right badge without subtitle clutter', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 120,
            child: DslCleanPosterCard(
              node: DeepNodeDefinition.fromJson(const {'id': 'c1', 'type': 'MediaCard', 'variant': 'clean-poster'}),
              props: const {},
              record: const {'id': 'm1', 'title': '复仇者联盟5', 'badge': '电影', 'subtitle': '不应展示副标题'},
              index: 0,
              onTrigger: (_, {item, index, event}) {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('复仇者联盟5'), findsOneWidget);
    expect(find.text('电影'), findsOneWidget);
    expect(find.text('不应展示副标题'), findsNothing);
  });

  testWidgets('DslImmersiveHeroBanner renders slide title, indicators, and fires click', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DslImmersiveHeroBanner(
            node: DeepNodeDefinition.fromJson(const {
              'id': 'hero1',
              'type': 'HeroBanner',
              'variant': 'immersive-backdrop',
              'props': {'height': 340},
              'onClick': [
                {'type': 'toast', 'message': 'ok'},
              ],
            }),
            slides: const [
              {'id': 's1', 'title': '测试大片 A', 'cover': ''},
              {'id': 's2', 'title': '测试大片 B', 'cover': ''},
            ],
            onTrigger: (_, {item, index, event}) => tapped++,
          ),
        ),
      ),
    );

    expect(find.text('测试大片 A'), findsOneWidget);
    await tester.tap(find.text('测试大片 A'));
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('Section category-more-row renders pill trailing button with chevron', (tester) async {
    var clicked = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => buildDslSectionHeaderWidget(
              context,
              const {'title': '电视剧', 'trailingText': '全部 >'},
              variant: 'category-more-row',
              onTrailingTap: () => clicked++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('电视剧'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pump();
    expect(clicked, 1);
  });

  testWidgets('SidebarShell floating-capsule uses floating mobile dock and desktop sidebar', (tester) async {
    final sections = [
      {
        'items': [
          {'label': '搜索', 'value': 'search', 'icon': 'search'},
        ],
      },
      {
        'title': '媒体库',
        'items': [
          {'label': '首页', 'value': 'home', 'icon': 'home'},
          {'label': '我的', 'value': 'mine', 'icon': 'favorite'},
        ],
      },
    ];
    final footer = [
      {'label': '设置', 'value': 'settings', 'icon': 'settings'},
    ];

    Widget buildShell(Size size) {
      return MediaQuery(
        data: MediaQueryData(size: size),
        child: MaterialApp(
          home: Scaffold(
            body: DslSidebarShell(
              brandTitle: '影客',
              activeValue: 'home',
              variant: 'floating-capsule',
              sections: sections,
              footerItems: footer,
              sidebarWidth: 208,
              loading: false,
              stageFocusNode: FocusNode(),
              onSelect: (_, __) {},
              child: const SizedBox(height: 100, child: Text('Stage')),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildShell(const Size(390, 844)));
    expect(find.byType(DslFloatingCapsuleMobileShell), findsOneWidget);
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    await tester.pumpWidget(buildShell(const Size(1280, 800)));
    expect(find.byType(DslFloatingCapsuleMobileShell), findsNothing);
    expect(find.text('影客'), findsOneWidget);
  });

  test('biecuile-shell-template v18 and toolkit-ui-kit v6 parse as valid DeepAppPackage', () {
    final ykFile = File('../deepcloud-rules/rules/tool/biecuile-shell-template/rule.json');
    final kitFile = File('../deepcloud-rules/rules/tool/toolkit-ui-kit/rule.json');
    if (!ykFile.existsSync() || !kitFile.existsSync()) return;

    final ykPkg = DeepAppPackage.fromJson(jsonDecode(ykFile.readAsStringSync()) as Map<String, dynamic>);
    expect(ykPkg.version, 18);
    expect(ykPkg.pages.containsKey('category'), isTrue);
    expect(ykPkg.styleRecipe.heroVariant, 'immersive-backdrop');
    expect(ykPkg.pipelineCachePolicy('fetchHome'), 'swr-disk');
    expect(ykPkg.pipelineCachePolicy('fetchCategories'), 'swr-disk');
    expect(ykPkg.pipelineCachePolicy('fetchHomeSections'), 'swr-disk');
    expect(ykPkg.pipelineCachePolicy('fetchDetail'), 'swr-disk');

    final stage1Acts = (ykPkg.pages['home']!.onLoad.first['actions'] as List).cast<Map>();
    final stage1Pipes = stage1Acts.map((a) => '${a['pipeline']}').toSet();
    expect(stage1Pipes.contains('loadSources'), isTrue);
    expect(stage1Pipes.contains('loadTmdbTrending'), isFalse);
    expect(stage1Pipes.contains('fetchHomeSections'), isFalse);

    final detailLoad = ykPkg.pages['detail']!.onLoad;
    final detailParallel = detailLoad.firstWhere((a) => a['type'] == 'parallel')['actions'] as List;
    expect(detailParallel.map((a) => (a as Map)['pipeline']).toSet(), containsAll(['fetchDetail', 'checkFavorite', 'checkTrack']));

    final kitPkg = DeepAppPackage.fromJson(jsonDecode(kitFile.readAsStringSync()) as Map<String, dynamic>);
    expect(kitPkg.version, 6);
    expect(kitPkg.pages.containsKey('home'), isTrue);
  });

  test('DslV2ActionHelper.executeParallel flushes fast branches progressively before slow branches complete', () async {
    final gate = Completer<void>();
    final snapshots = <Map<String, dynamic>>[];

    final future = DslV2ActionHelper.executeParallel(
      subActs: const [
        {'id': 'fast'},
        {'id': 'slow'},
      ],
      workingState: const {'sources': [], 'tmdb': []},
      runSub: (acts, {baseState}) async {
        final id = acts.first['id'];
        if (id == 'fast') {
          return {...?baseState, 'sources': ['src1']};
        }
        await gate.future;
        return {...?baseState, 'tmdb': ['t1']};
      },
      onStateUpdated: snapshots.add,
    );

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(snapshots.length, 1);
    expect(snapshots.first['sources'], ['src1']);

    gate.complete();
    final merged = await future;
    expect(merged['sources'], ['src1']);
    expect(merged['tmdb'], ['t1']);
  });

  testWidgets('DslAtomicAndCards Row(justify: between) wraps cleanly on narrow mobile without overflow', (tester) async {
    final rowNode = DeepNodeDefinition.fromJson(const {
      'id': 'live_header',
      'type': 'Row',
      'props': {'justify': 'between', 'gap': 10},
      'children': [
        {'id': 'title', 'type': 'Text', 'props': {'text': '直播频道'}},
        {'id': 'actions', 'type': 'Text', 'props': {'text': '收藏当前频道 · 上一台 · 下一台 · 刷新列表 · 操作栏'}},
      ],
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(390, 844)),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => DslAtomicAndCards.buildAtomicOrCard(
                context: context,
                node: rowNode,
                props: rowNode.props,
                boundData: null,
                variant: 'default',
                onTrigger: (_, {item, index, event}) {},
                buildChild: (child, {item, index, siblingItems}) => SizedBox(
                  width: child.id == 'title' ? 120 : 340,
                  height: 36,
                  child: Text('${child.props['text']}'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('直播频道'), findsOneWidget);
  });

  testWidgets('DslImmersiveHeroBanner shows sharp right portrait poster on wide screen without dedicated backdrop',
      (tester) async {
    expect(
      DslImmersiveHeroBanner.hasDedicatedWideBackdrop(const {
        'cover': 'https://img.example.com/poster.jpg',
        'banner': 'https://img.example.com/poster.jpg',
      }),
      isFalse,
    );
    expect(
      DslImmersiveHeroBanner.hasDedicatedWideBackdrop(const {
        'cover': 'https://img.example.com/poster.jpg',
        'backdrop': 'https://img.example.com/landscape.jpg',
      }),
      isTrue,
    );

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1280, 720)),
        child: MaterialApp(
          home: Scaffold(
            body: DslImmersiveHeroBanner(
              node: DeepNodeDefinition.fromJson(const {'id': 'hero_wide', 'type': 'HeroBanner'}),
              slides: const [
                {
                  'id': 's1',
                  'title': '第二个信号',
                  'badge': '(5/8)',
                  'cover': 'https://img.example.com/poster1.jpg',
                  'banner': 'https://img.example.com/poster1.jpg',
                },
                {
                  'id': 's2',
                  'title': '鬼灭之刃',
                  'badge': '全26话',
                  'cover': 'https://img.example.com/poster2.jpg',
                  'banner': 'https://img.example.com/poster2.jpg',
                },
                {
                  'id': 's3',
                  'title': '间谍过家家',
                  'badge': '全12话',
                  'cover': 'https://img.example.com/poster3.jpg',
                  'banner': 'https://img.example.com/poster3.jpg',
                },
              ],
              onTrigger: (_, {item, index, event}) {},
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('immersive_hero_wide_poster_card')), findsOneWidget);
    expect(find.byKey(const ValueKey('immersive_hero_peek_poster_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('immersive_hero_peek_poster_2')), findsOneWidget);
    expect(find.text('立即观看'), findsOneWidget);
    expect(find.text('第二个信号'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('immersive_hero_peek_poster_1')));
    await tester.pumpAndSettle();
    expect(find.text('鬼灭之刃'), findsOneWidget);
  });

  testWidgets('TV mode embedded or desktop player keeps focusable fullscreen maximize button', (tester) async {
    expect(
      PlayerBottomControlsLayout.shouldShowLargeFullscreenButton(
        isTv: true,
        embeddedMode: true,
        isDesktop: false,
      ),
      isTrue,
    );
    expect(
      PlayerBottomControlsLayout.shouldShowLargeFullscreenButton(
        isTv: true,
        embeddedMode: false,
        isDesktop: true,
      ),
      isTrue,
    );
    expect(
      PlayerBottomControlsLayout.shouldShowLargeFullscreenButton(
        isTv: true,
        embeddedMode: false,
        isDesktop: false,
      ),
      isFalse,
    );

    var toggled = 0;
    final focusNode = FocusNode();
    addTearDown(focusNode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: PlayerBottomControlsLayout.buildTvFullscreenButton(
            focusNode: focusNode,
            onCustomKeyEvent: (_, __) => KeyEventResult.ignored,
            isFullscreen: false,
            onToggle: () => toggled++,
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.fullscreen), findsOneWidget);
    await tester.tap(find.byIcon(Icons.fullscreen));
    await tester.pump();
    expect(toggled, 1);
  });
}
