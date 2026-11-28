import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_discovery_loader.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_featured_hero_card.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_results_body.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_top_hit_hydrator.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';
import 'package:dio/dio.dart';

void main() {
  group('搜索首条命中巨幕选集卡、直达播放与 HTML 实体清洗测试', () {
    test('HikerRichText 与 DslDetailHeroHeader 彻底清洗双重转义 &amp;nbsp; 实体', () {
      const raw = '&amp;nbsp;2011年，西平市&amp;ldquo;九茹湖&amp;rdquo;发生命案&#160;第1集';
      final cleaned = HikerRichText.getPlainText(raw);
      expect(cleaned, isNot(contains('&nbsp;')));
      expect(cleaned, isNot(contains('&amp;')));
      expect(cleaned, contains('2011年，西平市“九茹湖”发生命案 第1集'));
    });

    testWidgets('DslDetailHeroHeader 渲染已清洗的纯正简介，绝不泄露 &amp;nbsp;', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslDetailHeroHeader(
                props: {
                  'title': '无声的回响',
                  'year': '2026',
                  'region': '大陆',
                  'rating': '9.0',
                  'description': '&amp;nbsp;2011年，西平市九茹湖发生一起命案。',
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('&amp;nbsp;'), findsNothing);
      expect(find.textContaining('&nbsp;'), findsNothing);
      expect(find.textContaining('2011年，西平市九茹湖发生一起命案。'), findsOneWidget);
    });

    test('SearchTopHitHydrator 同步提取 DeepApp 内联剧集并格式化紧凑集号', () {
      final deepRule = HikerRule(
        id: 'ysc-vod-matrix',
        title: '影视仓多源直连矩阵',
        url: 'deepapp://ysc-vod-matrix',
        type: 'deep_app',
        sourceJson: jsonEncode({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源直连矩阵', 'entryPage': 'home'},
          'pipelines': {
            'fetchDetail': {'steps': []}
          },
          'pages': {
            'home': {'title': '首页', 'root': {'type': 'Page', 'children': []}}
          },
        }),
      );

      final item = RuleItem(
        title: '无声的回响',
        url: 'deepdsl://detail',
        desc: '更新至10集',
        colType: ArticleColType.movie3Marquee,
        extra: {
          'deepAppItem': {
            'id': '101',
            'title': '无声的回响',
            'badge': '更新至10集',
            'year': '2026',
            'region': '大陆',
            'rating': 9.0,
            'subtitle': '牛超 执导 · 罗晋 王鸥',
            'description': '&amp;nbsp;2011年，西平市九茹湖发生一起命案。',
            'playlists': [
              {
                'sourceName': '默认合集',
                'episodes': [
                  {
                    'name': '第01集',
                    'url': 'https://cdn1.example/ep1.m3u8',
                    'urls': [
                      {'url': 'https://cdn1.example/ep1.m3u8'},
                      {'url': 'https://cdn2.example/ep1.m3u8'},
                    ],
                  },
                  {'name': '第02集', 'url': 'https://cdn1.example/ep2.m3u8'},
                ],
              },
            ],
          },
        },
      );

      final detail = SearchTopHitHydrator.initialFromItem(item: item, rule: deepRule);
      expect(detail.title, '无声的回响');
      expect(detail.description, '2011年，西平市九茹湖发生一起命案。');
      expect(detail.episodes.length, 2);
      expect(detail.episodes[0].lineCount, 2);
      expect(jsonDecode(detail.episodes[0].url)['urls'], [
        'https://cdn1.example/ep1.m3u8',
        'https://cdn2.example/ep1.m3u8',
      ]);
      expect(detail.episodes[1].url, 'https://cdn1.example/ep2.m3u8');
      expect(SearchFeaturedHeroCard.formatCompactEpisodeLabel('第01集'), '1');
      expect(SearchFeaturedHeroCard.formatCompactEpisodeLabel('第10集'), '10');
    });

    testWidgets('SearchResultsBody 在宽屏渲染首条命中选集卡 + 右侧热门搜索 + 直接起播与 TV D-Pad 控制', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final rule = HikerRule(id: 'ysc', title: '影视仓矩阵', url: 'deepapp://ysc', type: 'deep_app');
      final topItem = RuleItem(title: '无声的回响', url: 'deepdsl://detail', desc: '更新至10集');
      final secondItem = RuleItem(title: '无声的回响 电影版', url: 'deepdsl://detail2', desc: 'HD');

      final episodes = List.generate(
        20,
        (i) => SearchFeaturedEpisode(
          title: '第${(i + 1).toString().padLeft(2, '0')}集',
          url: 'https://cdn.example/ep${i + 1}.m3u8',
          index: i,
        ),
      );
      final topDetail = SearchTopHitDetail(
        item: topItem,
        rule: rule,
        title: '无声的回响',
        cover: '',
        subtitle: '罗晋 王鸥',
        description: '2011年，西平市九茹湖发生一起命案。',
        year: '2026',
        region: '大陆',
        badge: '更新至10集',
        rating: 9.0,
        episodes: episodes,
        isLoadingEpisodes: false,
        needsAsyncHydration: false,
        isPlayable: true,
        customSubSectionTitle: '直达入口 · 共 20 项',
      );

      final playFocusNode = FocusNode();
      addTearDown(playFocusNode.dispose);
      int openDetailCount = 0;
      SearchFeaturedEpisode? playedEp;
      String? tappedHotKw;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchResultsBody(
              items: [topItem, secondItem],
              topHitDetail: topDetail,
              primaryPlayFocusNode: playFocusNode,
              isTv: true,
              isExpanded: true,
              hotKeywords: const ['热搜测试A', '热搜测试B', '热搜测试C', '热搜测试D', '庆余年 第二季'],
              activeKeyword: '无声的回响',
              onOpenTopDetail: () => openDetailCount++,
              onPlayEpisode: (ep) => playedEp = ep,
              onItemTap: (_) {},
              onSelectHotKeyword: (kw) => tappedHotKw = kw,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 首条命中显示剧名、立即播放、查看详情、直达选集 1..18 与溢出入口「全部 20 集」
      expect(find.text('无声的回响'), findsWidgets);
      expect(find.text('立即播放'), findsOneWidget);
      expect(find.text('查看详情'), findsOneWidget);
      expect(find.text('直达入口 · 共 20 项'), findsOneWidget);
      expect(find.text('1'), findsWidgets);
      expect(find.text('18'), findsOneWidget);
      expect(find.text('全部 20 项'), findsOneWidget);
      expect(find.text('更多相关结果'), findsOneWidget);
      expect(find.text('热门搜索'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. 点击首条命中选集卡内第 5 集直接起播
      await tester.tap(
        find.descendant(of: find.byType(SearchFeaturedHeroCard), matching: find.text('5')),
      );
      await tester.pump();
      expect(playedEp?.index, 4);
      expect(playedEp?.url, 'https://cdn.example/ep5.m3u8');

      // 3. TV 遥控器聚焦立即播放并按 Enter 直接起播第 1 集
      playFocusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(playedEp?.index, 0);

      // 4. 点击查看详情打开完整详情页（图 3）
      await tester.tap(find.text('查看详情'));
      await tester.pump();
      expect(openDetailCount, 1);

      // 5. 点击右侧热门搜索项可触发快速重搜
      await tester.tap(find.text('庆余年 第二季'));
      await tester.pump();
      expect(tappedHotKw, '庆余年 第二季');
    });

    test('DslFederationEngine discovery 模式按榜分组导出且 SearchDiscoveryLoader 自动识别外部发现插件', () async {
      DslIsolateExecutor.evictAllForTest();
      final executor = DslIsolateExecutor(dio: Dio());
      final hotRule = HikerRule(
        id: 'hot-trends-board',
        title: '全网热搜风向标',
        url: 'deepapp://hot-trends-board',
        type: 'deep_app',
        sourceJson: jsonEncode({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'hot-trends-board', 'name': '全网热搜风向标', 'entryPage': 'home'},
          'roles': ['search-discovery', 'trending-provider'],
          'exports': {
            'pipelines': {
              'fetchTrending': {'description': '导出榜单'}
            }
          },
          'pipelines': {
            'fetchTrending': {
              'steps': [
                {
                  'op': 'federate',
                  'mode': 'discovery',
                  'sources': [
                    {
                      'id': 'board_a',
                      'label': '榜单一',
                      'icon': 'movie',
                      'color': '#EF4444',
                      'urls': ['https://mock.api/a'],
                    },
                    {
                      'id': 'board_b',
                      'label': '榜单二',
                      'icon': 'animation',
                      'color': '#6366F1',
                      'urls': ['https://mock.api/b'],
                    },
                  ],
                  'extract': {
                    'root': r'$.items[*]',
                    'fields': {'title': 'title', 'sub': 'sub', 'score': 'score'},
                  },
                }
              ],
            }
          },
          'pages': {
            'home': {'title': '全网热搜风向标', 'root': {'type': 'Page', 'children': []}}
          },
        }),
      );

      final outcome = await executor.execute(
        SearchDiscoveryLoader.findProviders([hotRule]).single.pkg,
        'fetchTrending',
        const {'state': {}, 'params': {}, 'route': {}},
        customHttpAdapter: (req) async {
          final url = req['url'].toString();
          if (url.endsWith('/a')) {
            return (status: 200, body: jsonEncode({'items': [{'title': '样例剧集Alpha', 'sub': '热播', 'score': 8.9}]}), finalUrl: url);
          }
          return (status: 200, body: jsonEncode({'items': [{'title': '样例动漫Beta', 'sub': '连载', 'score': 9.4}]}), finalUrl: url);
        },
      );

      final bundle = SearchDiscoveryLoader.parseOutcomeData(outcome.data, providerTitle: '全网热搜风向标');
      expect(bundle.categories.length, 2);
      expect(bundle.categories[0].title, '榜单一');
      expect(bundle.categories[0].items.first.title, '样例剧集Alpha');
      expect(bundle.categories[1].title, '榜单二');
      expect(bundle.hotKeywords, containsAll(['样例剧集Alpha', '样例动漫Beta']));
    });

    testWidgets('纯白盒模式未导入发现插件时，SearchPage 零内置影视剧名且渲染白盒引导说明', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SearchPage(enableDatabase: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('搜索与发现处于纯白盒模式'), findsOneWidget);
      expect(find.text('流浪地球 2'), findsNothing);
      expect(find.text('繁花'), findsNothing);
      expect(find.text('热播影视榜'), findsNothing);
    });
  });
}
