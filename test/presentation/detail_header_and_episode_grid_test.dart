import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/player/dash_mpd_resolver.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_detail_enrichment_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_editorial_theme_scope.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_episode_tile.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';

void main() {
  group('DetailHeader inline icons & EpisodeMatrix styling', () {
    test('stripSharedEpisodePrefix removes repeated bracketed show titles', () {
      expect(
        DslEpisodeMatrixCard.stripSharedEpisodePrefix([
          '《鬼灭之刃 游郭篇》 1',
          '《鬼灭之刃 游郭篇》 2 潜入游郭',
          '《鬼灭之刃 游郭篇》 第3集',
        ]),
        ['第1集', '2 潜入游郭', '第3集'],
      );
      expect(
        DslEpisodeMatrixCard.stripSharedEpisodePrefix(['OVA 1']),
        ['OVA 1'],
      );
    });

    testWidgets('DslDetailHeroHeader renders download, favorite and calendar icon buttons inline', (tester) async {
      final buttons = [
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_dl', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '离线缓存', 'icon': 'download', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_fav', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入收藏', 'icon': 'favorite', 'iconOnly': true, 'active': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_trk', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入追更', 'icon': 'calendar', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslDetailHeroHeader(
              props: const {'title': '鬼灭之刃 游郭篇', 'description': '游郭篇简介'},
              onQuickPlayFirst: () {},
              actionButtons: buttons,
            ),
          ),
        ),
      );

      expect(find.text('立即播放正片'), findsOneWidget);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.byIcon(Icons.calendar_month_rounded), findsOneWidget);
      expect(find.text('离线缓存'), findsNothing);
      expect(find.text('加入收藏'), findsNothing);
      expect(find.text('加入追更'), findsNothing);
    });

    testWidgets('DslEpisodeMatrixCard renders uniform-height tiles with cleaned episode labels', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslEpisodeMatrixCard(
                node: const DeepNodeDefinition(id: 'detail_episodes', type: 'EpisodeMatrix'),
                playlists: const [
                  {
                    'name': '默认线路',
                    'episodes': [
                      {'name': '《鬼灭之刃 游郭篇》 1', 'url': 'u1'},
                      {'name': '《鬼灭之刃 游郭篇》 2 潜入游郭', 'url': 'u2'},
                      {'name': '《鬼灭之刃 游郭篇》 第3集', 'url': 'u3'},
                    ],
                  },
                ],
                onTrigger: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('第1集'), findsOneWidget);
      expect(find.text('2 潜入游郭'), findsOneWidget);
      expect(find.text('第3集'), findsOneWidget);

      final size0 = tester.getSize(find.byType(DslEpisodeTile).at(0));
      final size1 = tester.getSize(find.byType(DslEpisodeTile).at(1));
      expect(size0.height, closeTo(52.0, 0.5));
      expect(size1.height, closeTo(size0.height, 0.5));
    });

    testWidgets('DslDetailHeroHeader places quick play and 3 icons on one row on 390px phone screen', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final buttons = [
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_dl', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '离线缓存', 'icon': 'download', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_fav', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入收藏', 'icon': 'favorite', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_trk', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入追更', 'icon': 'calendar', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslDetailHeroHeader(
                props: const {
                  'title': '鬼灭之刃 刀匠村篇',
                  'cover': 'https://example.com/poster.jpg',
                  'genres': '动画/动作/奇幻',
                  'year': '2025',
                  'rating': '7.2',
                  'description': '故事来到了新的地方——炭治郎的目的地是刀匠村，与霞柱与恋柱再会，而鬼也悄然逼近。',
                },
                fullBleed: true,
                onQuickPlayFirst: () {},
                actionButtons: buttons,
              ),
            ),
          ),
        ),
      );

      final playCenterY = tester.getCenter(find.text('立即播放正片')).dy;
      final dlCenterY = tester.getCenter(find.byIcon(Icons.download_rounded)).dy;
      final favCenterY = tester.getCenter(find.byIcon(Icons.favorite_border_rounded)).dy;
      final calCenterY = tester.getCenter(find.byIcon(Icons.calendar_month_rounded)).dy;
      expect(dlCenterY, closeTo(playCenterY, 2.0));
      expect(favCenterY, closeTo(playCenterY, 2.0));
      expect(calCenterY, closeTo(playCenterY, 2.0));
      // Flush ColorScheme.fromImageProvider internal timeout timer created by NetworkImage in fake_async
      await tester.pump(const Duration(seconds: 6));
    });

    test('stripSharedEpisodePrefix cleans netdisk extensions and repeated series prefix while keeping size tags', () {
      expect(
        DslEpisodeMatrixCard.stripSharedEpisodePrefix([
          '云初令 S01E01 [1.9GB].mp4',
          '云初令 S01E02 [1.8GB].mkv',
          '云初令 S01E01 [675.2MB].mp4',
          '终极预告一朝梦醒.mp4',
        ]),
        [
          'S01E01 [1.9GB]',
          'S01E02 [1.8GB]',
          'S01E01 [675.2MB]',
          '终极预告一朝梦醒',
        ],
      );
    });

    test('mergeTmdbIntoDetail enriches matching episodes with TMDB stills and skips trailers', () {
      final merged = DslDetailEnrichmentService.mergeTmdbIntoDetail(
        {
          'title': '鬼灭之刃 游郭篇',
          'playlists': [
            {
              'name': '默认线路',
              'episodes': [
                {'name': '1上 音柱 宇髄天元 (上)', 'url': 'u1'},
                {'name': '第2话 潜入游郭', 'url': 'u2'},
                {'name': '终极预告 [14MB]', 'url': 'u3'},
              ],
            },
          ],
        },
        {
          'tmdbId': 85937,
          'mediaType': 'tv',
          'title': '鬼灭之刃',
          'episodes': [
            {'episodeNumber': 1, 'name': '音柱・宇髄天元', 'overview': '前往花街潜入调查', 'runtime': 46, 'still': 'https://image.tmdb.org/t/p/w300/ep1.jpg'},
            {'episodeNumber': 2, 'name': '潜入游郭', 'overview': '炭治郎乔装进入', 'runtime': 24, 'still': 'https://image.tmdb.org/t/p/w300/ep2.jpg'},
            {'episodeNumber': 3, 'name': '什么人', 'overview': '堕姬现身', 'runtime': 24, 'still': 'https://image.tmdb.org/t/p/w300/ep3.jpg'},
          ],
        },
      );
      final eps = ((merged['playlists'] as List).first as Map)['episodes'] as List;
      expect((eps[0] as Map)['still'], 'https://image.tmdb.org/t/p/w300/ep1.jpg');
      expect((eps[0] as Map)['stillFromTmdb'], isTrue);
      expect((eps[1] as Map)['still'], 'https://image.tmdb.org/t/p/w300/ep2.jpg');
      expect((eps[2] as Map)['still'], isNull);
    });

    testWidgets('DslEpisodeMatrixCard renders borderless without outer DslGlassSurface and toggles TMDB still cards', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslEpisodeMatrixCard(
                node: const DeepNodeDefinition(id: 'detail_episodes', type: 'EpisodeMatrix'),
                playlists: const [
                  {
                    'name': '默认线路',
                    'episodes': [
                      {'name': '第1话', 'still': 'https://image.tmdb.org/t/p/w300/s1.jpg', 'stillFromTmdb': true, 'subtitle': '第一话简介', 'url': 'u1'},
                      {'name': '第2话', 'still': 'https://image.tmdb.org/t/p/w300/s2.jpg', 'stillFromTmdb': true, 'subtitle': '第二话简介', 'url': 'u2'},
                    ],
                  },
                ],
                onTrigger: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      );

      expect(find.byType(DslGlassSurface), findsNothing);
      expect(find.byType(DslEpisodeTile), findsNWidgets(2));
      expect(find.text('剧照'), findsOneWidget);

      await tester.tap(find.text('剧照'));
      await tester.pump();
      expect(find.byType(DslEpisodeStillCard), findsNWidgets(2));
      expect(find.text('第一话简介'), findsOneWidget);
    });

    test('buildDeepCloudStreamingProperties disables http_persistent and multiple_requests on Windows', () {
      final winProps = buildDeepCloudStreamingProperties(isMobile: false, isWindows: true);
      expect(winProps['demuxer-lavf-o'], isNot(contains('http_persistent')));
      expect(winProps['demuxer-lavf-o'], isNot(contains('multiple_requests')));
      expect(winProps['demuxer-lavf-o'], contains('reconnect=1'));
    });

    testWidgets('DslActionExecutor routes video playMedia to onPlayInlineVideo when provided', (tester) async {
      Map<String, dynamic>? capturedArgs;
      final executor = DslActionExecutor(
        pipelineExecutor: DslIsolateExecutor(),
        onPlayInlineVideo: (args) {
          capturedArgs = args;
          return true;
        },
      );
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'test-inline-play', 'name': '影客', 'version': 1, 'entryPage': 'detail'},
        'pages': {
          'detail': {'title': '详情', 'root': {'id': 'r', 'type': 'Page', 'children': []}},
        },
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () {
                executor.executeActions(
                  actions: const [
                    {
                      'type': 'playMedia',
                      'mediaType': 'video',
                      'url': 'https://cdn.example.com/ep1.m3u8',
                      'title': '测试剧集',
                      'episodeTitle': '第1集',
                    },
                  ],
                  pkg: pkg,
                  state: {
                    'detail': {
                      'title': '测试剧集',
                      'playlists': [
                        {
                          'sourceName': '默认',
                          'episodes': [
                            {'name': '第1集', 'url': 'https://cdn.example.com/ep1.m3u8'},
                          ],
                        },
                      ],
                    },
                  },
                  route: const {'sourceId': 's1', 'id': 'v1'},
                  form: const {},
                  index: 0,
                  item: const {'name': '第1集', 'url': 'https://cdn.example.com/ep1.m3u8'},
                  uiContext: ctx,
                  onStateUpdated: (_) {},
                  onAppStateUpdated: (_) {},
                  onNavigate: (_, __) {},
                );
              },
              child: const Text('play'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('play'));
      await tester.pumpAndSettle();
      expect(capturedArgs, isNotNull);
      expect(capturedArgs!['videoUrl'], 'https://cdn.example.com/ep1.m3u8');
      expect(capturedArgs!['seriesTitle'], '测试剧集');
      expect((capturedArgs!['episodes'] as List).length, 1);
    });

    test('DashMpdResolver unwraps CatVod biliys CDATA MPD into video + audio BaseURLs and blocks unparseable MPD on Windows', () async {
      const xml = '''
<MPD type="static">
  <Period>
    <AdaptationSet>
      <ContentComponent contentType="video"/>
      <Representation id="80" bandwidth="2500000" height="1080" codecs="avc1" mimeType="video/mp4">
        <BaseURL><![CDATA[https://upos-sz-mirror.bilivideo.com/v1080.m4s?a=1&amp;b=2]]></BaseURL>
      </Representation>
    </AdaptationSet>
    <AdaptationSet>
      <ContentComponent contentType="audio"/>
      <Representation id="30280" bandwidth="192000" codecs="mp4a" mimeType="audio/mp4">
        <BaseURL><![CDATA[https://upos-sz-mirror.bilivideo.com/a192.m4s?x=3&amp;y=4]]></BaseURL>
      </Representation>
    </AdaptationSet>
  </Period>
</MPD>
''';
      final parsed = DashMpdResolver.parseMpdXml(xml, baseUrl: 'http://127.0.0.1:9988/spider/biliys/3/proxy/mpd/0');
      expect(parsed, isNotNull);
      expect(parsed!.videoUrl, 'https://upos-sz-mirror.bilivideo.com/v1080.m4s?a=1&b=2');
      expect(parsed.audioUrl, 'https://upos-sz-mirror.bilivideo.com/a192.m4s?x=3&y=4');

      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = _AllowRealHttpOverrides();
      addTearDown(() => HttpOverrides.global = prevOverrides);
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => srv.close(force: true));
      srv.listen((req) async {
        req.response.statusCode = 200;
        req.response.write(xml);
        await req.response.close();
      });
      final res = await DashMpdResolver.unwrapForPlayback(
        'http://127.0.0.1:${srv.port}/spider/biliys/3/proxy/mpd/0?id=1',
        isWindowsOverride: true,
      );
      expect(res.blocked, isFalse);
      expect(res.videoUrl, 'https://upos-sz-mirror.bilivideo.com/v1080.m4s?a=1&b=2');
      expect(res.audioUrl, 'https://upos-sz-mirror.bilivideo.com/a192.m4s?x=3&y=4');

      final badRes = await DashMpdResolver.unwrapForPlayback(
        'http://127.0.0.1:1/spider/biliys/3/proxy/mpd/0',
        isWindowsOverride: true,
      );
      expect(badRes.blocked, isTrue);
    });
  });
}

class _AllowRealHttpOverrides extends HttpOverrides {}
