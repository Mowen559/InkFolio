import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/router/action/action_search_rules_resolver.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_engine_controller.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_featured_hero_card.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_featured_hero_gate.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_results_body.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_scope.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_top_hit_hydrator.dart';

void main() {
  group('搜索页影视巨幕卡主动准入门控与原生排版回退测试', () {
    test('dm盒子（即使处于影视盒子/动漫分组且条目带图）在搜索中绝不准入影视巨幕卡与异步选集水合', () {
      final dmBoxRule = HikerRule(
        id: 'dm_box',
        title: 'dm盒子',
        url: 'https://dm.example',
        group: '影视盒子',
        colType: 'icon_4',
      );
      final dmItemWithPic = RuleItem(
        title: '凡人修仙传 弹幕源',
        desc: '弹幕匹配 12000 条',
        img: 'https://cdn.example/poster.jpg',
        url: 'https://dm.example/danmu/1',
        colType: ArticleColType.movie3,
      );

      // 详情页兼容性判断仍保持不变，不破坏既有详情聚合行为
      expect(AppSettings.isLikelyVideoOrAnimeRule(dmBoxRule), isTrue);

      // 搜索巨幕卡与异步选集水合必须严格拦截 dm盒子
      expect(SearchFeaturedHeroGate.shouldRenderAsFeaturedHero(dmBoxRule, dmItemWithPic), isFalse);
      expect(SearchTopHitHydrator.isEligibleForEpisodeHydration(dmBoxRule, dmItemWithPic), isFalse);
      expect(
        SearchTopHitHydrator.tryBuildFeaturedDetail(item: dmItemWithPic, rule: dmBoxRule),
        isNull,
      );
    });

    test('网盘/聚合/工具类及非海报 col_type 或无封面提示条目均不套用影视巨幕卡', () {
      final panRule = HikerRule(
        id: 'ypj',
        title: '云盘君.简',
        url: 'hiker://empty',
        type: 'all',
        colType: 'movie_3',
      );
      final panItem = RuleItem(
        title: '凡人修仙传 4K 夸克',
        img: 'https://cdn.example/pan.jpg',
        url: 'https://pan.example/share/1',
        colType: ArticleColType.movie1VerticalPic,
      );
      expect(SearchTopHitHydrator.tryBuildFeaturedDetail(item: panItem, rule: panRule), isNull);

      final movieRule = HikerRule(
        id: 'movie_1',
        title: '全看影视',
        url: 'https://vod.example',
        group: '影视',
        colType: 'movie_3',
      );
      final textMenuItem = RuleItem(
        title: '点击切换搜索线路',
        url: 'hiker://page/switch',
        colType: ArticleColType.text1,
      );
      final noCoverMovieItem = RuleItem(
        title: '无封面测试剧集',
        url: 'https://vod.example/detail/1',
        colType: ArticleColType.movie3,
      );
      final promptMovieItem = RuleItem(
        title: '⚠️ 站点触发验证，请点击过盾',
        img: 'https://vod.example/captcha.jpg',
        url: 'https://vod.example/verify',
        colType: ArticleColType.movie3,
      );

      expect(SearchTopHitHydrator.tryBuildFeaturedDetail(item: textMenuItem, rule: movieRule), isNull);
      expect(SearchTopHitHydrator.tryBuildFeaturedDetail(item: noCoverMovieItem, rule: movieRule), isNull);
      expect(SearchTopHitHydrator.tryBuildFeaturedDetail(item: promptMovieItem, rule: movieRule), isNull);
    });

    test('标准影视/动漫规则返回带有效海报与详情 URL 的海报卡时正常准入巨幕卡与水合', () {
      final animeRule = HikerRule(
        id: 'sakura_anime',
        title: '樱花动漫',
        url: 'https://anime.example',
        group: '动漫',
        colType: 'movie_3',
        detailFindRule: 'js:setResult([])',
      );
      final animeItem = RuleItem(
        title: '葬送的芙莉莲',
        desc: '更新至28集',
        img: 'https://cdn.example/frieren.jpg',
        url: 'https://anime.example/detail/100',
        colType: ArticleColType.movie3,
      );

      expect(SearchFeaturedHeroGate.shouldRenderAsFeaturedHero(animeRule, animeItem), isTrue);
      expect(SearchTopHitHydrator.isEligibleForEpisodeHydration(animeRule, animeItem), isTrue);

      final detail = SearchTopHitHydrator.tryBuildFeaturedDetail(item: animeItem, rule: animeRule);
      expect(detail, isNotNull);
      expect(detail!.title, '葬送的芙莉莲');
      expect(detail.needsAsyncHydration, isTrue);
    });

    test('toolkit-* 无媒体播放清单的 DeepApp 不误套巨幕卡，结构化媒体 DeepApp 正常准入', () {
      final toolkitRule = HikerRule(
        id: 'toolkit-netdisk-resolver',
        title: '网盘解析工具箱',
        url: 'deepapp://toolkit-netdisk-resolver',
        type: 'deep_app',
      );
      final toolkitItem = RuleItem(
        title: '解析任务记录',
        url: 'deepdsl://detail',
        extra: {
          'deepAppItem': {'id': '1', 'title': '解析任务记录'},
        },
      );
      expect(SearchTopHitHydrator.tryBuildFeaturedDetail(item: toolkitItem, rule: toolkitRule), isNull);

      final mediaDeepRule = HikerRule(
        id: 'ysc-vod-matrix',
        title: '影视仓多源矩阵',
        url: 'deepapp://ysc-vod-matrix',
        type: 'deep_app',
        sourceJson: jsonEncode({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'engine': 'deep-dsl-v1',
          'app': {'id': 'ysc-vod-matrix', 'name': '影视仓多源矩阵', 'entryPage': 'home'},
          'pipelines': {},
          'pages': {'home': {'title': '首页', 'root': {'type': 'Page', 'children': []}}},
        }),
      );
      final mediaDeepItem = RuleItem(
        title: '流浪地球 2',
        url: 'deepdsl://detail',
        extra: {
          'deepAppItem': {
            'id': '2',
            'title': '流浪地球 2',
            'cover': 'https://cdn.example/earth2.jpg',
          },
        },
      );
      expect(
        SearchTopHitHydrator.tryBuildFeaturedDetail(item: mediaDeepItem, rule: mediaDeepRule),
        isNotNull,
      );
    });

    testWidgets('SearchResultsBody 在 topHitDetail 为 null 时不渲染巨幕卡和「更多相关结果」，且从首条完整渲染所有条目',
        (tester) async {
      final items = [
        RuleItem(
          title: 'dm盒子 · 弹幕接口 A',
          desc: '点击进入弹幕检索',
          url: 'hiker://page/dmA',
          colType: ArticleColType.text1,
        ),
        RuleItem(
          title: 'dm盒子 · 弹幕接口 B',
          desc: 'B站弹幕专线',
          url: 'hiker://page/dmB',
          colType: ArticleColType.text1,
        ),
      ];

      RuleItem? tappedItem;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchResultsBody(
              items: items,
              topHitDetail: null,
              isTv: false,
              isExpanded: true,
              hotKeywords: const ['热词1'],
              activeKeyword: '凡人',
              onOpenTopDetail: () {},
              onPlayEpisode: (_) {},
              onItemTap: (it) => tappedItem = it,
              onSelectHotKeyword: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SearchFeaturedHeroCard), findsNothing);
      expect(find.text('更多相关结果'), findsNothing);
      expect(find.text('立即播放'), findsNothing);
      expect(find.text('立即打开'), findsNothing);
      expect(find.text('dm盒子 · 弹幕接口 A'), findsOneWidget);
      expect(find.text('dm盒子 · 弹幕接口 B'), findsOneWidget);

      await tester.tap(find.text('dm盒子 · 弹幕接口 A'));
      await tester.pump();
      expect(tappedItem?.title, 'dm盒子 · 弹幕接口 A');
    });

    test('dm盒子 extra.rules 派生的子规则继承工具身份，全网聚合过滤工具插件且拦截 input:// 控制栏', () {
      final dmBoxParent = HikerRule(
        id: 'rule_dmbox',
        title: 'dm盒子',
        url: 'hiker://empty##',
        type: 'tool',
        group: '工具',
        searchUrl: 'hiker://empty##**##fypage',
        searchFind: 'js:setResult([])',
      );
      final vodRule = HikerRule(
        id: 'rule_vod',
        title: '樱花动漫',
        url: 'https://vod.example',
        type: 'video',
        group: '动漫',
        searchUrl: 'https://vod.example/search?wd=**',
      );

      final subRules = ActionSearchRulesResolver.parseRulesPayload(
        [
          {'title': '奇Y', 'url': 'hiker://empty##**', 'col_type': 'movie_1_left_pic'},
          {'title': '腾X', 'url': 'hiker://empty##**', 'col_type': 'movie_1_left_pic'},
        ],
        inheritFromParent: dmBoxParent,
      );
      expect(subRules.length, 2);
      expect(subRules.first.type, 'tool');
      expect(subRules.first.group, '工具');

      final subResultItem = RuleItem(
        title: '斗破苍穹 动态漫画 第5季',
        desc: '★来源：爱奇艺',
        img: 'https://cdn.example/poster.jpg',
        url: 'hiker://page/filmerji#immersiveTheme#',
        colType: ArticleColType.movie1LeftPic,
      );
      expect(SearchFeaturedHeroGate.shouldRenderAsFeaturedHero(subRules.first, subResultItem), isFalse);
      expect(SearchFeaturedHeroGate.isNonCinemaCustomLabel('dm盒子·聚合搜索'), isTrue);

      final ctrl = SearchEngineController();
      expect(
        ctrl.getSearchableRules([dmBoxParent, vodRule], scope: SearchScope.all()).map((r) => r.title),
        ['樱花动漫'],
      );
      expect(
        ctrl.getSearchableRules([dmBoxParent, vodRule], scope: SearchScope.group('工具')).map((r) => r.title),
        containsAll(['dm盒子', '樱花动漫']),
      );

      final batchInputControlItem = RuleItem(
        title: '斗破苍穹 动态漫画 第5季（👇️单项下载 🫱批量下载 *️⃣长按设置）',
        url: 'input://请输入下载范围?@lazyRule=.js:toast("ok")',
        colType: ArticleColType.avatar,
      );
      expect(MultiLineAggregator.isPlayableEpisode(batchInputControlItem), isFalse);
    });
  });
}
