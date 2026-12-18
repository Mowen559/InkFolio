import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/player/line_aggregator_helpers.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_hero_header.dart';
import 'package:deepcloud_mobile/presentation/theme/system_ui_style_helper.dart';

void main() {
  group('Edge-to-Edge 透明系统栏样式辅助器', () {
    test('浅色与深色主题均配置透明导航栏并禁用自动对比度黑/白遮罩', () {
      final lightStyle = SystemUiStyleHelper.overlayStyle(Brightness.light);
      expect(lightStyle.statusBarColor, Colors.transparent);
      expect(lightStyle.systemNavigationBarColor, Colors.transparent);
      expect(lightStyle.systemNavigationBarDividerColor, Colors.transparent);
      expect(lightStyle.systemNavigationBarContrastEnforced, isFalse);
      expect(lightStyle.systemNavigationBarIconBrightness, Brightness.dark);

      final darkDockedStyle = SystemUiStyleHelper.overlayStyle(
        Brightness.light,
        forceLightStatusBar: true,
      );
      expect(darkDockedStyle.statusBarIconBrightness, Brightness.light);
      expect(darkDockedStyle.systemNavigationBarColor, Colors.transparent);
      expect(darkDockedStyle.systemNavigationBarIconBrightness, Brightness.dark);
    });
  });

  group('MINO/多线 Tab 标签清洗与防混入剧集测试', () {
    final minoLikeItems = <RuleItem>[
      RuleItem(title: '无声的回响', desc: '连续剧', colType: ArticleColType.movie1VerticalPic),
      RuleItem(title: '蓝光4K【推荐】', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","0");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '4K', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","1");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '蓝光', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","2");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '小酷', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","3");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '1080P-2', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","4");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '1080P-3', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","5");refreshPage(false)', colType: ArticleColType.text3),
      RuleItem(title: '1080P', url: 'hiker://empty#noHistory#@lazyRule=.js:putMyVar("line","6");refreshPage(false)', colType: ArticleColType.text3),
      for (int i = 1; i <= 9; i++)
        RuleItem(
          title: i.toString().padLeft(2, '0'),
          url: 'https://cdn.example/ep$i@lazyRule=.js:getResCode()',
          colType: ArticleColType.text3,
        ),
    ];

    test('text_3 类型清晰度/线路换线按钮不混入剧集（无论单线原始还是聚合模式）', () {
      final det = MultiLineTabExtractor.detectTabLineControls(minoLikeItems);
      expect(det.hasTabLines, isTrue);
      expect(det.tabButtons.length, 7);

      final singleLineEpisodes = MultiLineAggregator.aggregateAndCollapseEpisodes(
        minoLikeItems,
        enabled: false,
      );
      expect(singleLineEpisodes.length, 9);
      expect(singleLineEpisodes.map((e) => e.displayTitle).toList(), ['01', '02', '03', '04', '05', '06', '07', '08', '09']);

      final clusterSingle = EpisodeCluster.aggregateAndCollapseEpisodes(minoLikeItems, enabled: false);
      expect(clusterSingle.length, 9);
      expect(clusterSingle.any((e) => e.displayTitle.contains('1080P') || e.displayTitle == '小酷'), isFalse);
    });

    test('即使线路按钮无 refreshPage 脚本但前缀画质块位于编号剧集前，依然剔除全部 7 个换线标签', () {
      final opaqueTabItems = <RuleItem>[
        RuleItem(title: '蓝光4K【推荐】', url: 'https://cdn.example/line0', colType: ArticleColType.text3),
        RuleItem(title: '4K', url: 'https://cdn.example/line1', colType: ArticleColType.text3),
        RuleItem(title: '蓝光', url: 'https://cdn.example/line2', colType: ArticleColType.text3),
        RuleItem(title: '小酷', url: 'https://cdn.example/line3', colType: ArticleColType.text3),
        RuleItem(title: '1080P-2', url: 'https://cdn.example/line4', colType: ArticleColType.text3),
        RuleItem(title: '1080P-3', url: 'https://cdn.example/line5', colType: ArticleColType.text3),
        RuleItem(title: '1080P', url: 'https://cdn.example/line6', colType: ArticleColType.text3),
        for (int i = 1; i <= 9; i++)
          RuleItem(
            title: i.toString().padLeft(2, '0'),
            url: 'https://cdn.example/ep$i.m3u8',
            colType: ArticleColType.text3,
          ),
      ];

      final cleaned = LineAggregatorHelpers.filterPlayableCleanEpisodes(
        opaqueTabItems,
        isPlayable: MultiLineAggregator.isPlayableEpisode,
      );
      expect(cleaned.length, 9);
      expect(cleaned.first.title, '01');
      expect(cleaned.last.title, '09');
    });
  });

  group('详情页历史回溯主按钮续播与文本防截断测试', () {
    final rule = HikerRule(id: 'mino', title: 'MINO', url: 'https://mino.example');
    final rootItem = RuleItem(title: '无声的回响', desc: '连续剧');
    final eps = [
      {'title': '01', 'url': 'https://cdn.example/1.m3u8'},
      {'title': '02', 'url': 'https://cdn.example/2.m3u8'},
      {'title': '03', 'url': 'https://cdn.example/3.m3u8'},
    ];

    test('resolveDetailTarget(preferDbHistory: true) 优先采用数据库最新观看记录', () async {
      final target = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: 'MINO',
        detailUrl: 'https://mino.example/vod/1',
        episodes: eps,
        explicitEpisodeTitle: '01',
        explicitProgress: 10,
        preferDbHistory: true,
        findMatchingEpisodeIndex: (list, t) => list.indexWhere((e) => e['title'] == t),
        historyLookupOverride: (_, __) async => {
          'episode_title': '03',
          'progress': 420,
        },
      );
      expect(target, isNotNull);
      expect(target!.fromHistory, isTrue);
      expect(target.episodeIndex, 2);
      expect(target.episodeTitle, '03');
      expect(target.initialPosition, const Duration(seconds: 420));
    });

    testWidgets('DetailHeroHeader 在有历史进度时展示续播文案且窄屏无溢出截断报错', (tester) async {
      final errors = <FlutterErrorDetails>[];
      final origOnError = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = origOnError);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: DetailHeroHeader(
                item: rootItem,
                rule: rule,
                isFavorite: false,
                isNovel: false,
                isComic: false,
                isAudio: false,
                isOpeningMedia: false,
                openingEpisodeIndex: null,
                episodes: eps,
                resumeEpisodeIndex: 1,
                resumeEpisodeTitle: '02',
                resumeProgressSeconds: 185,
                onToggleFavorite: () {},
                onPlayFirstEpisode: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('继续播放 02 · 03:05'), findsOneWidget);
      expect(find.text('立即播放 第一集'), findsNothing);
      expect(errors, isEmpty);
    });
  });
}
