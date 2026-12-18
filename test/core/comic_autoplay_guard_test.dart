import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/rules/comic_media_detector.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_resume_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_resume_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

HikerRule _makeRule({
  String id = 'r1',
  String title = '二次元聚合',
  String group = '动漫',
  String? type = 'all',
  String colType = 'movie_3',
  String? detailFindRule,
}) =>
    HikerRule(
      id: id,
      title: title,
      url: 'https://example.com',
      group: group,
      type: type,
      colType: colType,
      detailFindRule: detailFindRule,
    );

void main() {
  test('AppSettings.isExplicitNonVideoRule 覆盖 cartoon/标题/pics:// 且不误伤动漫视频规则', () {
    expect(
      AppSettings.isExplicitNonVideoRule(_makeRule(type: 'cartoon', group: '默认', title: '随便看')),
      isTrue,
    );
    expect(
      AppSettings.isExplicitNonVideoRule(_makeRule(type: 'all', group: '默认', title: '拷贝漫画')),
      isTrue,
    );
    expect(
      AppSettings.isExplicitNonVideoRule(
        _makeRule(type: 'all', group: '默认', title: '聚合源', detailFindRule: 'js: putVar("pics://1.jpg")'),
      ),
      isTrue,
    );
    expect(
      AppSettings.isExplicitNonVideoRule(_makeRule(type: 'video', group: '动漫', title: '动漫共和国')),
      isFalse,
    );
  });

  test('混合规则下含「作者：」与「第N话」@lazyRule 漫画详情禁止进入视频聚合或自动起播', () async {
    final ambiguousAnimeRule = _makeRule(title: '二次元资源', group: '动漫', type: 'all');
    final comicItems = [
      RuleItem(
        title: '继母难当，王府崽崽超黏人！',
        desc: '作者：佚名\n重生换亲，逆转命运...',
        colType: ArticleColType.movie1VerticalPicBlur,
        url: 'hiker://empty',
      ),
      RuleItem(
        title: '第1话 重生换嫁',
        colType: ArticleColType.text2,
        url: 'https://example.com/ch/1@lazyRule=.js: "pics://" + input',
      ),
      RuleItem(
        title: '第2话 豪礼驯崽',
        colType: ArticleColType.text2,
        url: 'https://example.com/ch/2@lazyRule=.js: fetch(input)',
      ),
    ];
    final comicFrame = PageFrame(
      sessionId: 'f_comic',
      rule: ambiguousAnimeRule,
      entry: 'detail',
      targetUrl: 'https://example.com/book/123',
      pageTitle: '继母难当，王府崽崽超黏人！',
      items: comicItems,
      isLoading: false,
    );

    expect(
      ComicMediaDetector.isNonVideoEpisodeUrl(comicItems[1].url),
      isTrue,
    );
    expect(
      ComicMediaDetector.isNonVideoDetailFrame(
        rule: ambiguousAnimeRule,
        frame: comicFrame,
        items: comicItems,
      ),
      isTrue,
    );
    expect(
      HomeDetailAggregationHelper.isAggregatableFrame(
        comicFrame,
        comicItems,
        canPopStack: true,
        isFullscreenWebview: false,
      ),
      isFalse,
    );
    expect(
      HomeInlinePlayerHost.isCinemaDetailFrame(
        frame: comicFrame,
        items: comicItems,
        canPopStack: true,
        isTv: false,
        hasActiveInlinePlayer: false,
      ),
      isFalse,
    );
    expect(
      HomeDetailResumeHelper.canAutoPlayHomeDetail(comicFrame, comicItems, ambiguousAnimeRule.title),
      isFalse,
    );
    expect(
      await DetailAutoPlayResolver.tryPreResolveHomeFrameRequest(
        frame: comicFrame,
        isTv: false,
        hasActiveInlinePlayer: false,
        autoPlayedFrameIds: <String>{},
        detailExtra: null,
      ),
      isNull,
    );

    // 不含作者标签且带显式 m3u8 / 导演标签的真番剧视频应保持可聚合、可起播
    final realAnimeItems = [
      RuleItem(
        title: '新番动画',
        desc: '导演：新海诚\n主演：张三',
        colType: ArticleColType.movie1VerticalPicBlur,
        url: 'hiker://empty',
      ),
      RuleItem(
        title: '第01话',
        colType: ArticleColType.text2,
        url: 'https://cdn.example.com/ep1.m3u8',
      ),
      RuleItem(
        title: '第02话',
        colType: ArticleColType.text2,
        url: 'https://cdn.example.com/ep2.m3u8',
      ),
    ];
    final realAnimeFrame = PageFrame(
      sessionId: 'f_anime',
      rule: ambiguousAnimeRule,
      entry: 'detail',
      targetUrl: 'https://example.com/anime/1',
      pageTitle: '新番动画',
      items: realAnimeItems,
      isLoading: false,
    );
    expect(
      ComicMediaDetector.isNonVideoDetailFrame(
        rule: ambiguousAnimeRule,
        frame: realAnimeFrame,
        items: realAnimeItems,
      ),
      isFalse,
    );
    expect(
      HomeDetailResumeHelper.canAutoPlayHomeDetail(realAnimeFrame, realAnimeItems, ambiguousAnimeRule.title),
      isTrue,
    );
  });

  testWidgets('DetailAutoPlayResolver.dispatchHomeFrameAutoPlay 绝不拉起漫画视频播放', (tester) async {
    final ambiguousRule = _makeRule(title: '综合规则', group: '默认', type: 'all');
    final comicItems = [
      RuleItem(title: '作者：橘子', colType: ArticleColType.text1, url: 'hiker://empty'),
      RuleItem(title: '第1话', colType: ArticleColType.text2, url: 'https://example.com/c1@lazyRule=.js:getPics()'),
    ];
    final frame = PageFrame(
      sessionId: 'f_comic_dispatch',
      rule: ambiguousRule,
      entry: 'detail',
      targetUrl: 'https://example.com/c/1',
      pageTitle: '测试漫画',
      items: comicItems,
      isLoading: false,
    );

    var startedInline = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return ElevatedButton(
              onPressed: () {
                DetailAutoPlayResolver.dispatchHomeFrameAutoPlay(
                  context: context,
                  topFrame: frame,
                  ruleTitle: ambiguousRule.title,
                  items: comicItems,
                  isTv: false,
                  forceManual: false,
                  hasActiveInlinePlayer: false,
                  autoPlayedFrameIds: <String>{},
                  detailExtra: null,
                  isCurrentFrameActive: () => true,
                  onStartInline: (_) => startedInline = true,
                );
              },
              child: const Text('go'),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(startedInline, isFalse);
  });

  test('DslDetailResumeHelper 在 COMIC 或阅读动作下跳过自动起播', () async {
    const epNode = DeepNodeDefinition(
      id: 'ep_matrix',
      type: 'EpisodeMatrix',
      onClick: [
        {'type': 'openPlayer', 'url': r'${item.url}'},
      ],
    );
    const root = DeepNodeDefinition(
      id: 'root',
      type: 'Column',
      children: [epNode],
    );

    var triggered = 0;
    await DslDetailResumeHelper.syncResumeAndMaybeAutoPlay(
      root: root,
      appTitle: '测试漫画应用',
      state: {
        'detail': {
          'title': '测试漫画',
          'mediaKind': 'COMIC',
          'playlists': [
            {
              'name': '默认',
              'episodes': [
                {'title': '第1话', 'url': 'pics://a.jpg&&b.jpg'},
              ],
            },
          ],
        },
      },
      routeParams: const {'detailUrl': 'comic_1'},
      autoPlayedDetailKeys: <String>{},
      isMounted: true,
      applyHint: (_) {},
      triggerActions: (_, {item, index, event}) async => triggered++,
    );
    expect(triggered, 0);
  });
}
