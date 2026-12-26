import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/router/action/action_loading_overlay.dart';
import 'package:deepcloud_mobile/core/router/action/action_script_result_dispatcher.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/rule_item_filter.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/text_layout_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_body_view.dart';

void main() {
  testWidgets('Renders movieDetailHeader and expandableIntro from extra.nativeView', (tester) async {
    final headerItem = RuleItem(
      title: ' ',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
      extra: {
        'nativeView': {
          'kind': 'movieDetailHeader',
          'item': {
            'title': '转生成为魔剑了第二季',
            'original': 'Tensei shitara Ken Deshita 2',
            'cover': '',
            'score': 8.6,
            'meta': '2026 · 日本 · 动画',
            'tags': ['奇幻', '冒险'],
            'director': '石平信司',
            'actors': '三木真一郎、加隈亚衣',
          },
        },
      },
    );

    final introItem = RuleItem(
      title: ' ',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
      extra: {
        'nativeView': {
          'kind': 'expandableIntro',
          'title': '剧情简介',
          'previewLines': 2,
          'item': {'text': '师父与芙兰踏上新的冒险旅程。'},
        },
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Column(
              children: [
                TextLayoutTile.buildTextCenter(ctx, headerItem, () {}),
                TextLayoutTile.buildTextCenter(ctx, introItem, () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('转生成为魔剑了第二季'), findsOneWidget);
    expect(find.text('8.6'), findsOneWidget);
    expect(find.text('奇幻'), findsOneWidget);
    expect(find.text('剧情简介'), findsOneWidget);
    expect(find.text('师父与芙兰踏上新的冒险旅程。'), findsOneWidget);
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);

    final filtered = RuleItemFilter.filterDisplayItems(
      items: [headerItem, introItem],
      isRootHome: false,
      hideRuleSearch: true,
      entry: 'detail',
    );
    expect(filtered.length, 2);
  });

  testWidgets('DetailBodyView preserves all line buttons when aggregation is disabled (单线原始)', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final rule = HikerRule(id: 'test_agg_off', title: 'TestMultiLineRule', url: 'hiker://empty');
    await tester.runAsync(() => AppSettings.instance.setRuleAggregationOverride(rule.title, false));

    final items = [
      RuleItem(title: '蓝光4K【推荐】', url: 'hiker://empty@lazyRule=.js:1', colType: ArticleColType.flexButton),
      RuleItem(title: '4K', url: 'hiker://empty@lazyRule=.js:2', colType: ArticleColType.flexButton),
      RuleItem(title: '蓝光-1', url: 'hiker://empty@lazyRule=.js:3', colType: ArticleColType.flexButton),
      RuleItem(title: '蓝光-2', url: 'hiker://empty@lazyRule=.js:4', colType: ArticleColType.flexButton),
      RuleItem(title: '01', url: 'https://example.com/1.mp4', colType: ArticleColType.text4),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetailBodyView(
            rule: rule,
            rootItem: RuleItem(title: '凡人修仙传2025', url: 'hiker://empty', colType: ArticleColType.movie3),
            cleanTargetUrl: 'hiker://empty',
            pageTitle: '凡人修仙传2025',
            detailItems: items,
            episodes: const [
              {'title': '01', 'url': 'https://example.com/1.mp4'},
            ],
            clusteredEpisodes: const [],
            maxLineCount: 4,
            isSeriesDetailMode: true,
            isFavorite: false,
            isNovel: false,
            isComic: false,
            isAudio: false,
            isEpisodesReversed: false,
            isOpeningMedia: false,
            openingEpisodeIndex: null,
            autoPlayEpisodeTitle: null,
            initialProgress: null,
            findMatchingEpisodeIndex: (_, __) => -1,
            onRefresh: () async {},
            onToggleFavorite: () {},
            onPlayFirstEpisode: () {},
            onToggleReversed: () {},
            onOpenBatchDownload: () {},
            onToggleMultiLineAggregation: () {},
            onSelectEpisode: ({required url, required title, required index, initialPosition}) {},
            onItemTap: (_) {},
            onPlayDetectedMedia: (_, __) {},
            onItemLongPress: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('蓝光4K【推荐】'), findsOneWidget);
    expect(find.text('4K'), findsOneWidget);
    expect(find.text('蓝光-1'), findsOneWidget);
    expect(find.text('蓝光-2'), findsOneWidget);
    expect(find.text('单线原始 · 切回聚合 (4线)'), findsOneWidget);
  });

  testWidgets('ActionScriptResultDispatcher does not push SubpagePage or overwrite page when hasUiActions is true', (tester) async {
    bool updatedWholePage = false;
    bool pushedNewRoute = false;
    final rule = HikerRule(id: 'ui_act_dispatch', title: 'TestRule', url: 'hiker://empty');
    final btn = RuleItem(title: '蓝光-2', url: 'hiker://empty', colType: ArticleColType.flexButton);
    final sideEffectItems = [
      RuleItem(title: '第1集', url: 'https://e.com/1', colType: ArticleColType.text4),
      RuleItem(title: '第2集', url: 'https://e.com/2', colType: ArticleColType.text4),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () async {
              await ActionScriptResultDispatcher.dispatch(
                context: ctx,
                jsResult: sideEffectItems,
                rule: rule,
                item: btn,
                currentUrl: 'hiker://empty',
                currentHtml: '',
                loading: ActionLoadingOverlay(),
                didTriggerBack: false,
                didTriggerRefresh: false,
                hasUiActions: true,
                invalidatePoolOnRefresh: false,
                dispatchClick: ({
                  required context,
                  required item,
                  required rule,
                  required onVarChanged,
                  required onRefresh,
                  required onPlayVideo,
                  onBack,
                  onUpdateItems,
                  onReplaceSingleItem,
                  onUiAction,
                  onForwardSubpage,
                  onForwardDetail,
                  onSwitchRule,
                  currentUrl,
                  currentHtml,
                  currentItems,
                }) async {},
                onVarChanged: (_, __) {},
                onRefresh: () {},
                onPlayVideo: (_, __) {},
                onUpdateItems: (_) => updatedWholePage = true,
              );
              pushedNewRoute = Navigator.of(ctx).canPop();
            },
            child: const Text('Switch'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();

    expect(updatedWholePage, isFalse);
    expect(pushedNewRoute, isFalse);
  });

  testWidgets('Renders nativeCarousel and floatingCategories fallback (通用原生组件降级)', (tester) async {
    final carouselItem = RuleItem(
      title: ' ',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
      extra: {
        'id': 'native.workshop.v1.demo.banner.home.carousel',
        'lineVisible': false,
        'nativeCarousel': {
          'tokenKey': 'native.workshop.v1.native.carousel.token.v1',
          'portrait': false,
          'style': 'overlay',
          'height': 200,
          'inset': 8,
          'autoplay': false,
          'noLoop': false,
          'items': [
            {
              'id': 'b1',
              'title': '轮播一',
              'pic': '',
              'score': 0,
              'blurb': '简介一',
              'url': 'hiker://page/erji?rule=DemoRule&vid=1',
            },
            {
              'id': 'b2',
              'title': '轮播二',
              'pic': '',
              'score': 8.5,
              'blurb': '',
              'url': 'hiker://page/erji?rule=DemoRule&vid=2',
            },
          ],
        },
      },
    );
    final floatingItem = RuleItem(
      title: '',
      url: 'hiker://empty',
      colType: ArticleColType.blankBlock,
      extra: {
        'id': 'native.workshop.v1.floatingCategories.demo.category',
        'height': 96,
        'lineVisible': false,
        'nativeView': {
          'kind': 'floatingCategories',
          'tokenKey': 'k',
          'stateKey': 's',
          'rowHeight': 44,
          'maxHeight': 360,
          'position': 'top',
          'groups': [
            {
              'id': 'type',
              'title': '频道',
              'selected': '1',
              'items': [
                {
                  'id': '1',
                  'title': '连续剧',
                  'url': '#fc_cate_type_1#noLoading#@lazyRule=.js:1',
                  'actionUrl': '#fc_cate_type_1#noLoading#@lazyRule=.js:1',
                },
                {
                  'id': '2',
                  'title': '电影',
                  'url': '#fc_cate_type_2#noLoading#@lazyRule=.js:2',
                  'actionUrl': '#fc_cate_type_2#noLoading#@lazyRule=.js:2',
                },
              ],
            },
          ],
        },
      },
    );

    RuleItem? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => SingleChildScrollView(
              child: Column(
                children: [
                  TextLayoutTile.buildTextCenter(
                    ctx,
                    carouselItem,
                    () {},
                    onItemTapWithParam: (it) => tapped = it,
                  ),
                  TextLayoutTile.buildBlankBlock(
                    ctx,
                    floatingItem,
                    () {},
                    onItemTapWithParam: (it) => tapped = it,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('轮播一'), findsOneWidget);
    expect(find.text('简介一'), findsOneWidget);
    expect(find.text('频道'), findsOneWidget);
    expect(find.text('连续剧'), findsOneWidget);
    expect(find.text('电影'), findsOneWidget);

    await tester.tap(find.text('轮播一'));
    await tester.pump();
    expect(tapped?.url, 'hiker://page/erji?rule=DemoRule&vid=1');
    expect(tapped?.title, '轮播一');

    tapped = null;
    await tester.tap(find.text('电影'));
    await tester.pump();
    expect(tapped?.url, '#fc_cate_type_2#noLoading#@lazyRule=.js:2');
    expect(tapped?.title, '电影');

    tapped = null;
    await tester.tap(find.text('连续剧'));
    await tester.pump();
    expect(tapped, isNull);

    final filtered = RuleItemFilter.filterDisplayItems(
      items: [carouselItem, floatingItem],
      isRootHome: true,
      hideRuleSearch: true,
      entry: 'home',
    );
    expect(filtered.length, 2);
  });

  testWidgets('Flow tiles and sliver builder keep native blank_block rows (不丢弃悬浮分类行)', (tester) async {
    final floatingItem = RuleItem(
      title: '',
      url: 'hiker://empty',
      colType: ArticleColType.blankBlock,
      extra: {
        'id': 'fc_row',
        'nativeView': {
          'kind': 'floatingCategories',
          'position': 'top',
          'rowHeight': 44,
          'maxHeight': 360,
          'groups': [
            {
              'id': 'area',
              'title': '地区',
              'selected': 'all',
              'items': [
                {'id': 'all', 'title': '全部', 'url': ''},
                {'id': 'cn', 'title': '大陆', 'url': 'hiker://empty@lazyRule=.js:area'},
              ],
            },
          ],
        },
      },
    );
    final plainItem = RuleItem(title: '普通条目', url: 'hiker://empty', colType: ArticleColType.text1);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              final tiles = ColTypeResolver.buildFlowTiles(
                context: ctx,
                items: [floatingItem, plainItem],
                onItemTap: (_) {},
              );
              expect(tiles.length, 2);
              return CustomScrollView(
                slivers: [
                  ColTypeSliverBuilder.buildSliverList(
                    context: ctx,
                    items: [floatingItem, plainItem],
                    availableWidth: 360,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    onItemTap: (_) {},
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('地区'), findsWidgets);
    expect(find.text('大陆'), findsWidgets);
    expect(find.text('普通条目'), findsOneWidget);
  });
}
