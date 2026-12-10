import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/player/hls_remux_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_router.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    PlayerQualityMemory.instance.clearForTesting();
    await LocalMediaProxyService.instance.stop();
  });

  group('网盘流媒体本地代理强制接管与 412/403 自愈', () {
    test('needsCloudProxyForUrl 精准识别夸克/UC/百度等网盘直链并通过 LocalMediaProxy', () async {
      expect(
        PlayerRecoveryCoordinator.needsCloudProxyForUrl(
          'https://dl-pc-zb.drive.quark.cn/download/123?filename=E180.mp3',
        ),
        isTrue,
      );
      expect(
        PlayerRecoveryCoordinator.needsCloudProxyForUrl(
          'https://d.baidupcs.com/file/abc.mp4',
        ),
        isTrue,
      );
      expect(
        PlayerRecoveryCoordinator.needsCloudProxyForUrl(
          'https://cdn.example.com/video/ep1.mp4',
        ),
        isFalse,
      );

      final prepared = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'https://dl-pc-zb.drive.quark.cn/download/123?filename=E180.mp3',
        headers: {
          'Cookie': '__puus=abc',
          'Referer': 'https://pan.quark.cn/',
          'User-Agent': 'Mozilla/5.0 quark-cloud-drive/2.5.20',
        },
      );
      expect(prepared.proxied, isTrue);
      expect(prepared.url, startsWith('http://127.0.0.1:'));
      expect(prepared.url, contains('headers='));
      expect(prepared.headers, isEmpty);
    });

    test('openWithQuark412Fallback 在 *.quark.cn 返回 412 或持续 403 时剥离 Referer 并以 LogStatistic 重试', () async {
      var uaList = <String>[];
      final hdrs = <String, String>{
        'Cookie': '__puus=xyz',
        'Referer': 'https://pan.quark.cn/',
        'User-Agent': 'Mozilla/5.0 quark-cloud-drive/2.5.20',
      };
      final status = await HlsRemuxHelper.openWithQuark412Fallback<int>(
        targetUri: Uri.parse('https://dl-pc-zb.drive.quark.cn/download/item.mp4'),
        requestHeaders: hdrs,
        open: () async {
          uaList.add(hdrs['User-Agent'] ?? '');
          return hdrs['User-Agent'] == 'LogStatistic' ? 206 : 412;
        },
        statusCodeOf: (s) => s,
        discard: (_) {},
      );
      expect(status, 206);
      expect(uaList, ['Mozilla/5.0 quark-cloud-drive/2.5.20', 'LogStatistic']);
      expect(hdrs.containsKey('Referer'), isFalse);
      expect(hdrs['User-Agent'], 'LogStatistic');

      var calls403 = 0;
      final hdrs403 = <String, String>{
        'Cookie': '__puus=xyz',
        'Referer': 'https://pan.quark.cn/',
        'User-Agent': 'Mozilla/5.0 quark-cloud-drive/2.5.20',
      };
      final status403 = await HlsRemuxHelper.openWithQuark412Fallback<int>(
        targetUri: Uri.parse('https://dl-pc-zb.drive.quark.cn/download/item2.mp4'),
        requestHeaders: hdrs403,
        open: () async {
          calls403++;
          return hdrs403['User-Agent'] == 'LogStatistic' ? 200 : 403;
        },
        statusCodeOf: (s) => s,
        discard: (_) {},
      );
      expect(status403, 200);
      expect(calls403, greaterThan(1));
      expect(hdrs403.containsKey('Referer'), isFalse);
      expect(hdrs403['User-Agent'], 'LogStatistic');
    });

    test('openWithManualRedirects 在夸克同域 302 跳转时完整保留 Cookie 与 User-Agent，跨域第三方仅传 UA', () async {
      expect(
        LocalMediaProxyRedirectHelper.shouldCarrySensitiveHeaders(
          Uri.parse('https://dl-pc-zb.drive.quark.cn/download/a'),
          Uri.parse('https://cdn-edge.quark.cn/file/b'),
        ),
        isTrue,
      );
      expect(
        LocalMediaProxyRedirectHelper.shouldCarrySensitiveHeaders(
          Uri.parse('https://dl-pc-zb.drive.quark.cn/download/a'),
          Uri.parse('https://other-oss.example.com/file/b'),
        ),
        isFalse,
      );
      expect(
        LocalMediaProxyRouter.shouldPreferDirectFirst(
          Uri.parse('https://dl-pc-zb.drive.quark.cn/download/a'),
        ),
        isTrue,
      );

      final watchdog = PlayerStallWatchdog();
      watchdog.setStreamMode(isP2pStream: false, isCloudStream: true);
      final t0 = DateTime(2026, 12, 10, 3, 0, 0);
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: false, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration.zero, now: t0,
        ),
        StallRecoveryAction.none,
      );
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: false, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration.zero, now: t0.add(const Duration(seconds: 22)),
        ),
        StallRecoveryAction.none,
      );

      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind('127.0.0.1', 0);
        var hop2Cookie = '';
        var hop2Ua = '';
        server.listen((req) async {
          if (req.uri.path == '/hop1') {
            req.response.statusCode = 302;
            req.response.headers.set('Location', 'http://localhost:${server.port}/hop2');
            await req.response.close();
          } else if (req.uri.path == '/same1') {
            req.response.statusCode = 302;
            req.response.headers.set('Location', '/hop2');
            await req.response.close();
          } else {
            hop2Cookie = req.headers.value('cookie') ?? '';
            hop2Ua = req.headers.value('user-agent') ?? '';
            req.response.write('ok');
            await req.response.close();
          }
        });
        final client = HttpClient();
        try {
          final out = await LocalMediaProxyRedirectHelper.openWithManualRedirects(
            client: client,
            initialUri: Uri.parse('http://127.0.0.1:${server.port}/hop1'),
            requestHeaders: {'Cookie': '__puus=tok99', 'User-Agent': 'LogStatistic'},
          );
          await out.response.drain<void>();
          expect(hop2Ua, 'LogStatistic');
          expect(hop2Cookie, ''); // 127.0.0.1 -> localhost 不同 host 非同主域，安全剥离 Cookie 但保留 UA

          final outSame = await LocalMediaProxyRedirectHelper.openWithManualRedirects(
            client: client,
            initialUri: Uri.parse('http://127.0.0.1:${server.port}/same1'),
            requestHeaders: {'Cookie': '__puus=tok99', 'User-Agent': 'LogStatistic'},
          );
          await outSame.response.drain<void>();
          expect(hop2Ua, 'LogStatistic');
          expect(hop2Cookie, '__puus=tok99'); // 同域/同主域重定向完整保留 Cookie 与 UA
        } finally {
          client.close(force: true);
          await server.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });

  group('同分享链接多集切换与轨道记忆隔离', () {
    test('PlayerQualityMemory 按 episodeIndex 隔离同分享链不同分集的已解析轨道', () {
      const shareUrl = 'https://pan.quark.cn/s/5130b366832f';
      const ep0Track = M3u8Track(
        label: '原画',
        url: 'https://dl-pc-zb.drive.quark.cn/ep1.mp4',
        bandwidth: 0,
        isDefault: true,
      );
      const ep1Track = M3u8Track(
        label: '原画',
        url: 'https://dl-pc-zb.drive.quark.cn/ep2.mp4',
        bandwidth: 0,
        isDefault: true,
      );

      PlayerQualityMemory.instance.rememberEpisodeTracks(
        ruleTitle: '云深',
        detailUrl: 'deepapp://rule-yunshen/episodes',
        rawPlayUrl: shareUrl,
        tracks: const [ep0Track],
        activeTrack: ep0Track,
        episodeIndex: 0,
      );
      PlayerQualityMemory.instance.rememberEpisodeTracks(
        ruleTitle: '云深',
        detailUrl: 'deepapp://rule-yunshen/episodes',
        rawPlayUrl: shareUrl,
        tracks: const [ep1Track],
        activeTrack: ep1Track,
        episodeIndex: 1,
      );

      final recalled0 = PlayerQualityMemory.instance.recallEpisodeTracks(
        ruleTitle: '云深',
        detailUrl: 'deepapp://rule-yunshen/episodes',
        rawPlayUrl: shareUrl,
        episodeIndex: 0,
      );
      final recalled1 = PlayerQualityMemory.instance.recallEpisodeTracks(
        ruleTitle: '云深',
        detailUrl: 'deepapp://rule-yunshen/episodes',
        rawPlayUrl: shareUrl,
        episodeIndex: 1,
      );
      expect(recalled0?.tracks.single.url, 'https://dl-pc-zb.drive.quark.cn/ep1.mp4');
      expect(recalled1?.tracks.single.url, 'https://dl-pc-zb.drive.quark.cn/ep2.mp4');
    });

    test('extractDrawerEpisodes 与 withEpisodeParams 完整保留并透传单集 fid/stoken 至第 2 集', () {
      final scope = <String, dynamic>{
        'state': {
          'detail': {
            'playlists': [
              {
                'sourceName': '夸克分享',
                'episodes': [
                  {
                    'name': 'E180.mp3',
                    'url': 'https://pan.quark.cn/s/5130b366832f',
                    'fid': 'fid_180',
                    'shareFidToken': 'tok_180',
                    'stoken': 'stk_1',
                    'pdirFid': 'dir_0',
                    'pwd': '',
                    'provider': 'quark',
                  },
                  {
                    'name': 'E181.mp3',
                    'url': 'https://pan.quark.cn/s/5130b366832f',
                    'fid': 'fid_181',
                    'shareFidToken': 'tok_181',
                    'stoken': 'stk_1',
                    'pdirFid': 'dir_0',
                    'pwd': '',
                    'provider': 'quark',
                  },
                ],
              },
            ],
          },
        },
        'route': const <String, dynamic>{},
      };

      final drawerEps = DslActionExecutor.extractDrawerEpisodes(scope);
      expect(drawerEps, isNotNull);
      expect(drawerEps!.length, 2);
      expect(jsonDecode(drawerEps[1]['dslItem']!), containsPair('fid', 'fid_181'));

      final matchedIdx = DslEpisodePlayResolver.resolveEpisodeIndex(
        scope: {'index': 0, 'item': {'name': 'E181.mp3', 'fid': 'fid_181'}},
        drawerEpisodes: drawerEps,
        epTitle: '',
      );
      expect(matchedIdx, 1);

      final ep1Params = DslEpisodePlayResolver.withEpisodeParams(
        const {'__dslAppId': 'rule-yunshen'},
        drawerEps,
        1,
      );
      expect(ep1Params?['__dslTrackItem'], isA<Map>());
      expect((ep1Params!['__dslTrackItem'] as Map)['fid'], 'fid_181');
      expect((ep1Params['__dslTrackItem'] as Map)['shareFidToken'], 'tok_181');
    });

    testWidgets('DslEpisodeMatrixCard 开启倒序后点击剧集仍传递原始真实下标', (tester) async {
      const dummyNode = DeepNodeDefinition(id: 'ep-mat', type: 'EpisodeMatrix', props: {});
      int? tappedIdx;
      String? tappedName;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslEpisodeMatrixCard(
              node: dummyNode,
              playlists: const [
                {
                  'sourceName': '夸克分享',
                  'episodes': [
                    {'name': '第1集', 'fid': 'fid_1'},
                    {'name': '第2集', 'fid': 'fid_2'},
                    {'name': '第3集', 'fid': 'fid_3'},
                  ],
                },
              ],
              onTrigger: (_, {item, index, event}) {
                tappedIdx = index;
                tappedName = item?['name']?.toString();
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('正序'));
      await tester.pumpAndSettle();
      expect(find.text('倒序'), findsOneWidget);
      await tester.tap(find.text('第3集'));
      await tester.pumpAndSettle();

      expect(tappedName, '第3集');
      expect(tappedIdx, 2);
    });
  });
}

class _RealHttpOverrides extends HttpOverrides {}
