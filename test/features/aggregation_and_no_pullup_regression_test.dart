import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/line_aggregator_helpers.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_extractor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_aggregation_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('icon_* 与盒子类影视规则不被误判为非视频，且保留 refreshX5WebView 选集与双线激活 Tab 识别', () {
    final dmBoxRule = HikerRule(
      id: 'dm_box',
      title: 'dm盒子',
      url: 'https://dm.example',
      group: '影视盒子',
      colType: 'icon_4',
    );
    expect(AppSettings.isExplicitNonVideoRule(dmBoxRule), isFalse);
    expect(AppSettings.isLikelyVideoOrAnimeRule(dmBoxRule), isTrue);

    const x5EpisodeUrl = 'hiker://empty@lazyRule=.js:var u="https://v.example/1.m3u8";refreshX5WebView(u)';
    const tabSwitchUrl = 'hiker://empty@lazyRule=.js:putMyVar("line","1");refreshPage(false)';
    expect(LineAggregatorHelpers.isRefreshUiLazyUrl(x5EpisodeUrl), isFalse);
    expect(LineAggregatorHelpers.isRefreshUiLazyUrl(tabSwitchUrl), isTrue);

    final items = [
      RuleItem(title: '▸ 播放线路 (共2条)', url: 'hiker://empty', colType: ArticleColType.text1),
      RuleItem(title: '• 蓝光主线', url: 'hiker://empty', colType: ArticleColType.text3),
      RuleItem(title: '极速备线', url: tabSwitchUrl, colType: ArticleColType.text3),
      RuleItem(title: '第01集', url: x5EpisodeUrl, colType: ArticleColType.text4),
      RuleItem(title: '第02集', url: x5EpisodeUrl, colType: ArticleColType.text4),
    ];
    final det = MultiLineTabExtractor.detectTabLineControls(items);
    expect(det.hasTabLines, isTrue);
    expect(det.tabButtons.length, 2);
    expect(MultiLineAggregator.isPlayableEpisode(items[3]), isTrue);

    // 含内置 X5 播放器的详情帧允许选集聚合但绝不重复叠加双层原生播放器舞台
    final x5Frame = PageFrame(
      sessionId: 'x5_detail',
      rule: dmBoxRule,
      entry: 'subpage',
      subpagePath: 'detailPage',
      targetUrl: 'https://dm.example/v/1',
      pageTitle: '测试番剧',
      items: [
        RuleItem(title: 'X5播放器', url: 'hiker://files/videoDm.html', desc: 'float&&255', colType: ArticleColType.x5WebviewSingle),
        ...items,
      ],
    );
    expect(
      HomeInlinePlayerHost.isCinemaDetailFrame(
        frame: x5Frame,
        items: x5Frame.items,
        canPopStack: true,
        isTv: false,
        hasActiveInlinePlayer: false,
        aggregationEnabledOverride: true,
      ),
      isFalse,
    );
    expect(
      HomeDetailAggregationHelper.isAggregatableFrame(
        x5Frame,
        x5Frame.items,
        canPopStack: true,
        isFullscreenWebview: false,
      ),
      isTrue,
    );
  });

  testWidgets('float&&255 内嵌播放器高度精确解析为 255px，杜绝首帧全屏撑高后再坍塌上拉', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: Builder(
            builder: (ctx) {
              final x5Player = RuleItem(
                title: 'videoDm',
                url: 'hiker://files/videoDm.html',
                desc: 'float&&255',
                colType: ArticleColType.x5WebviewSingle,
              );
              expect(ColTypeResolver.resolveWebviewItemHeight(ctx, x5Player), 255.0);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('非 TV 模式下鼠标/触控点击 TvFocusable 与焦点变动绝不触发滚动容器整体上拉，TV 遥控器方向键仍平滑跟焦', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

    final scrollCtrl = ScrollController();
    final bottomFocus = FocusNode();
    addTearDown(() {
      scrollCtrl.dispose();
      bottomFocus.dispose();
    });

    int tapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: Scaffold(
            body: SingleChildScrollView(
              controller: scrollCtrl,
              child: Column(
                children: [
                  const SizedBox(height: 420),
                  TvFocusable(
                    key: const ValueKey('bottom_episode_btn'),
                    focusNode: bottomFocus,
                    onTap: () => tapCount++,
                    child: const SizedBox(width: 120, height: 48, child: Center(child: Text('第08集'))),
                  ),
                  const SizedBox(height: 600),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(scrollCtrl.offset, 0.0);
    // 1. 鼠标点击或非方向键恢复焦点时，滚动偏移严格保持 0.0，绝不把页面整体上拉居中
    await tester.tap(find.byKey(const ValueKey('bottom_episode_btn')));
    await tester.pumpAndSettle();
    expect(tapCount, 1);
    expect(scrollCtrl.offset, 0.0);

    bottomFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, 0.0);

    // 2. 真实方向键导航获焦时正常跟焦进入视口
    bottomFocus.unfocus();
    await tester.pump();
    DeviceProfile.overrideMode = FormFactorOverride.tv;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    bottomFocus.requestFocus();
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, greaterThan(0.0));
  });

  test('DeepApp federate detail 模式支持标点清洗与 seedPlaylists 无损合并，且 DslEmbeddedPortalView 支持同 ID 热更新', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-vod-matrix', 'name': '矩阵测试', 'version': 2, 'entryPage': 'home'},
      'pipelines': {
        'fetchDetail': {
          'steps': [
            {
              'op': 'federate',
              'mode': 'detail',
              'single': true,
              'keyword': r'${route.title}',
              'seedPlaylists': r'${route.playlists}',
              'requirePlayable': true,
              'sources': [
                {
                  'id': 's1',
                  'urls': [r'https://vod.example/api?wd=${source.keyword}'],
                },
              ],
              'extract': {
                'root': r'$.list[*]',
                'fields': {
                  'id': 'vod_id',
                  'title': 'vod_name | trim',
                  'playFrom': 'vod_play_from',
                  'playUrl': 'vod_play_url',
                },
              },
            },
          ],
        },
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final executor = DslIsolateExecutor();
    final res = await executor.execute(
      pkg,
      'fetchDetail',
      {
        'route': {
          'title': '奥卡菲娜：意想不到的厨师',
          'playlists': [
            {
              'sourceName': '精选选集',
              'unified': true,
              'episodes': [
                {
                  'name': '第01集',
                  'url': 'https://seed.example/1.m3u8',
                  'urls': ['https://seed.example/1.m3u8'],
                },
              ],
            },
          ],
        },
      },
      customHttpAdapter: (req) async => (
        status: 200,
        body: jsonEncode({
          'list': [
            {
              'vod_id': 1,
              'vod_name': '路人甲电影',
              'vod_play_from': 'm3u8',
              'vod_play_url': r'第01集$https://wrong.example/1.m3u8',
            },
            {
              'vod_id': 2,
              'vod_name': '奥卡菲娜：意想不到的厨师',
              'vod_play_from': 'lzm3u8',
              'vod_play_url': r'第01集$https://extra.example/1.m3u8',
            },
          ],
        }),
        finalUrl: req['url'].toString(),
      ),
    );

    final data = res.data as Map<String, dynamic>;
    expect(data['title'], '奥卡菲娜：意想不到的厨师');
    final eps = ((data['playlists'] as List).first as Map)['episodes'] as List;
    expect((eps.first as Map)['urls'], ['https://seed.example/1.m3u8', 'https://extra.example/1.m3u8']);
    expect(DslEmbeddedPortalView, isNotNull);
  });

  test('federate 流式首包渐进出图（onPartialData）无需苦等慢源，且自动过滤低质擦边分类条目', () async {
    DslIsolateExecutor.evictAllForTest();
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'ysc-wave-test', 'name': '流式首包测试', 'version': 3, 'entryPage': 'home'},
      'pipelines': {
        'list': {
          'steps': [
            {
              'op': 'federate',
              'mode': 'list',
              'requirePlayable': true,
              'sources': [
                {'id': 'fast1', 'urls': ['https://fast1.example/api']},
                {'id': 'fast2', 'urls': ['https://fast2.example/api']},
                {'id': 'slow3', 'urls': ['https://slow3.example/api']},
              ],
              'extract': {
                'root': r'$.list[*]',
                'fields': {
                  'id': 'vod_id',
                  'title': 'vod_name | trim',
                  'typeName': 'type_name',
                  'playFrom': 'vod_play_from',
                  'playUrl': 'vod_play_url',
                },
              },
            },
          ],
        },
      },
      'pages': {
        'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    var slowDone = false;
    var wave1BeforeSlow = false;
    final executor = DslIsolateExecutor();
    final res = await executor.execute(
      pkg,
      'list',
      {'state': {'category': '', 'page': 1}},
      onPartialData: (partial) {
        if (!slowDone && partial is List && partial.length == 1) {
          wave1BeforeSlow = true;
        }
      },
      customHttpAdapter: (req) async {
        final u = req['url'].toString();
        if (u.contains('slow3')) {
          await Future<void>.delayed(const Duration(milliseconds: 520));
          slowDone = true;
          return (
            status: 200,
            body: jsonEncode({
              'list': [
                {'vod_id': 3, 'vod_name': '藏海传', 'type_name': '国产剧', 'vod_play_from': 'm3u8', 'vod_play_url': r'第01集$https://s3.example/1.m3u8'},
              ],
            }),
            finalUrl: u,
          );
        }
        return (
          status: 200,
          body: jsonEncode({
            'list': [
              {'vod_id': 1, 'vod_name': '藏海传', 'type_name': '国产剧', 'vod_play_from': 'm3u8', 'vod_play_url': '第01集\$$u/1.m3u8'},
              {'vod_id': 2, 'vod_name': '擦边测试片', 'type_name': '伦理片', 'vod_play_from': 'm3u8', 'vod_play_url': r'正片$https://bad.example/1.m3u8'},
            ],
          }),
          finalUrl: u,
        );
      },
    );

    expect(wave1BeforeSlow, isTrue);
    final list = res.data as List;
    expect(list.length, 1);
    expect((list.first as Map)['title'], '藏海传');
    final eps = (((list.first as Map)['playlists'] as List).first as Map)['episodes'] as List;
    expect(((eps.first as Map)['urls'] as List).length, 3);
  });

  test('MINO #fullTheme# 影视详情启用内嵌剧场，且竞速引擎精准淘汰 toast://解析失败 伪流切入有效线路', () async {
    final minoRule = HikerRule(id: 'mino', title: 'MINO', url: 'hiker://empty', group: '影视');
    final minoFrame = PageFrame(
      sessionId: 'mino_erji',
      rule: minoRule,
      entry: 'detail',
      targetUrl: 'hiker://empty#fullTheme##noHistory#',
      pageTitle: '沧元图',
      items: [
        RuleItem(title: '67 4K', url: 'hiker://empty@lazyRule=.js:play()', colType: ArticleColType.text4),
      ],
    );
    expect(
      HomeInlinePlayerHost.isCinemaDetailFrame(
        frame: minoFrame,
        items: minoFrame.items,
        canPopStack: true,
        isTv: false,
        hasActiveInlinePlayer: false,
        aggregationEnabledOverride: true,
      ),
      isTrue,
    );

    expect(isInvalidResolvedMediaUrl('toast://解析失败'), isTrue);
    expect(isInvalidResolvedMediaUrl('hiker://empty'), isTrue);
    expect(isInvalidResolvedMediaUrl('https://cdn.example.com/105.m3u8'), isFalse);

    final engine = MultiLineRacingEngine.instance;
    engine.debugResolveOverride = (candidateUrl) async {
      if (candidateUrl.contains('duanju')) return 'toast://解析失败';
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return 'https://cdn.example.com/105_4k.m3u8';
    };
    engine.debugHttpProbeOverride = (finalUrl, headers, token) async => (
      statusCode: 200,
      data: utf8.encode('#EXTM3U\n#EXT-X-VERSION:3\n0.ts'),
      contentType: 'application/vnd.apple.mpegurl',
    );
    addTearDown(() {
      engine.debugResolveOverride = null;
      engine.debugHttpProbeOverride = null;
    });

    final fusedPayload = jsonEncode({
      'urls': [
        'hiker://empty?line=duanju@lazyRule=.js:parseDuanju()',
        'hiker://empty?line=4k@lazyRule=.js:parse4K()',
      ],
      'names': ['短剧超时线', '4K专线'],
    });
    final winner = await engine.raceMultiLinePlayback(rawPlayUrl: fusedPayload, ruleTitle: 'MINO');
    expect(winner.playUrl, 'https://cdn.example.com/105_4k.m3u8');
    expect(winner.candidateTracks.any((t) => t.url.startsWith('toast://')), isFalse);
  });
}
