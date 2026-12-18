import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/toolkits/bangumi_toolkit_service.dart';
import 'package:deepcloud_mobile/core/toolkits/detail_credits_and_reviews_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_detail_enrichment_service.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_models.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_credits_and_reviews.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_episode_tile.dart';

class _MockAdapter implements HttpClientAdapter {
  final Map<String, dynamic> responses;
  _MockAdapter(this.responses);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final key = '${options.method} ${options.uri.path}';
    final payload = responses[key];
    if (payload == null) {
      return ResponseBody.fromString('{"title":"Not Found"}', 404, headers: {
        Headers.contentTypeHeader: ['application/json'],
      });
    }
    return ResponseBody.fromString(jsonEncode(payload), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }
}

void main() {
  group('DetailCreditsAndReviewsHelper & BangumiToolkitService', () {
    test('extracts TMDB directors, cast avatars, and reviews (including gravatar path)', () {
      const cfg = TmdbConfig(apiKey: 'demo');
      final credits = {
        'crew': [
          {'id': 1, 'name': 'Christopher Nolan', 'job': 'Director', 'profile_path': '/nolan.jpg'},
          {'id': 2, 'name': 'Hans Zimmer', 'job': 'Music', 'profile_path': '/zimmer.jpg'},
        ],
        'cast': [
          {'id': 10, 'name': 'Cillian Murphy', 'character': 'J. Robert Oppenheimer', 'profile_path': '/cillian.jpg'},
          {'id': 11, 'name': 'Emily Blunt', 'character': 'Kitty Oppenheimer', 'profile_path': '/emily.jpg'},
        ],
      };
      final castList = DetailCreditsAndReviewsHelper.extractTmdbCastList(credits, cfg);
      expect(castList.length, equals(3));
      expect(castList[0]['name'], equals('Christopher Nolan'));
      expect(castList[0]['character'], equals('导演'));
      expect(castList[0]['avatar'], contains('/w185/nolan.jpg'));
      expect(castList[1]['name'], equals('Cillian Murphy'));
      expect(castList[1]['character'], equals('J. Robert Oppenheimer'));

      final reviews = DetailCreditsAndReviewsHelper.extractTmdbReviews({
        'results': [
          {
            'id': 'r1',
            'author': 'moviebuff',
            'author_details': {
              'name': '影迷甲',
              'avatar_path': '/https://secure.gravatar.com/avatar/abc.jpg',
              'rating': 9.0,
            },
            'content': '节奏紧凑，视听震撼。',
            'created_at': '2026-10-01T12:00:00Z',
          },
        ],
      }, cfg);
      expect(reviews.length, equals(1));
      expect(reviews[0]['author'], equals('影迷甲'));
      expect(reviews[0]['avatar'], equals('https://secure.gravatar.com/avatar/abc.jpg'));
      expect(reviews[0]['rating'], equals('9'));
      expect(reviews[0]['createdAt'], equals('2026-10-01'));
      expect(reviews[0]['source'], equals('TMDB'));
    });

    test('parses source actor/director strings when TMDB/Bangumi absent', () {
      final fallback = DetailCreditsAndReviewsHelper.parseSourceCastFallback({
        'vod_director': '导演甲',
        'vod_actor': '演员A, 演员B/未知/演员C',
      });
      expect(fallback.length, equals(4));
      expect(fallback[0]['name'], equals('导演甲'));
      expect(fallback[0]['character'], equals('导演'));
      expect(fallback[1]['name'], equals('演员A'));
      expect(fallback[3]['name'], equals('演员C'));
    });

    test('BangumiToolkitService fetches subject, characters CV, and staff cleanly', () async {
      BangumiToolkitService.clearCacheForTest();
      final dio = Dio()
        ..httpClientAdapter = _MockAdapter({
          'POST /v0/search/subjects': {
            'data': [
              {'id': 425909, 'name': '葬送のフリーレン', 'name_cn': '葬送的芙莉莲'},
            ],
          },
          'GET /v0/subjects/425909': {
            'id': 425909,
            'summary': '魔王被打倒之后的故事。',
            'rating': {'score': 8.9},
            'tags': [
              {'name': '奇幻'},
              {'name': '治愈'},
            ],
            'images': {'large': 'https://lain.bgm.tv/pic/cover/l/demo.jpg'},
          },
          'GET /v0/subjects/425909/characters': [
            {
              'name': '芙莉莲',
              'relation': '主角',
              'actors': [
                {
                  'id': 7575,
                  'name': '种崎敦美',
                  'images': {'medium': 'https://lain.bgm.tv/pic/crt/m/tanezaki.jpg'},
                },
              ],
            },
          ],
          'GET /v0/subjects/425909/persons': [
            {
              'id': 27999,
              'name': '斋藤圭一郎',
              'relation': '导演',
              'images': {'medium': 'https://lain.bgm.tv/pic/crt/m/saito.jpg'},
            },
          ],
        });

      final res = await BangumiToolkitService.fetchEnrichment(dio, title: '葬送的芙莉莲');
      expect(res['bgmId'], equals(425909));
      expect(res['bgmScore'], equals('8.9'));
      expect(res['bgmTags'], equals(['奇幻', '治愈']));
      final castList = res['castList'] as List<Map<String, dynamic>>;
      expect(castList.length, equals(2));
      expect(castList[0]['name'], equals('斋藤圭一郎'));
      expect(castList[0]['character'], equals('导演'));
      expect(castList[1]['name'], equals('种崎敦美'));
      expect(castList[1]['character'], equals('CV: 芙莉莲'));

      final merged = DslDetailEnrichmentService.mergeBangumiIntoDetail({'title': '葬送的芙莉莲'}, res);
      expect(merged['castList'], isNotEmpty);
      expect(merged['bgmTags'], equals(['奇幻', '治愈']));
    });

    test('extractTmdbBackdrops and mergeTmdbIntoDetail fill movie episode stills', () {
      const cfg = TmdbConfig(apiKey: 'demo');
      final backdrops = DetailCreditsAndReviewsHelper.extractTmdbBackdrops({
        'backdrops': [
          {'file_path': '/bg1.jpg'},
          {'file_path': '/bg2.jpg'},
        ],
      }, cfg);
      expect(backdrops.length, equals(2));
      expect(backdrops[0], contains('/w780/bg1.jpg'));

      final merged = DslDetailEnrichmentService.mergeTmdbIntoDetail(
        {
          'title': '复仇者联盟4：终局之战',
          'playlists': [
            {
              'name': '线路1',
              'episodes': [
                {'name': '正片', 'url': 'https://example.com/1.mp4'},
                {'name': 'HD中字', 'url': 'https://example.com/2.mp4'},
              ],
            },
          ],
        },
        {
          'tmdbId': 299534,
          'mediaType': 'movie',
          'backdrop': 'https://image.tmdb.org/t/p/w1280/main.jpg',
          'backdrops': backdrops,
        },
      );
      final pls = merged['playlists'] as List;
      final eps = (pls.first as Map)['episodes'] as List;
      expect((eps[0] as Map)['still'], equals(backdrops[0]));
      expect((eps[1] as Map)['still'], equals(backdrops[1]));
      expect((eps[0] as Map)['stillFromTmdb'], isTrue);
    });
  });

  group('DslDetailCreditsAndReviews Widget', () {
    testWidgets('renders cast rail, Bangumi tags, and expandable review card', (tester) async {
      final longReview = '这是一段很长的外部影评内容，用来测试折叠与展开功能是否正常工作。' * 5;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslDetailCreditsAndReviews(
                detail: {
                  'castList': const [
                    {'name': '张译', 'character': '饰 安欣', 'avatar': ''},
                    {'name': '徐纪周', 'character': '导演', 'avatar': ''},
                  ],
                  'bgmTags': const ['悬疑', '剧情'],
                  'bgmScore': '8.5',
                  'reviews': [
                    {
                      'id': 'rev1',
                      'author': '豆瓣路人',
                      'avatar': '',
                      'rating': '9',
                      'createdAt': '2026-12-01',
                      'source': 'TMDB',
                      'content': longReview,
                    },
                  ],
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('演职员'), findsOneWidget);
      expect(find.text('张译'), findsOneWidget);
      expect(find.text('饰 安欣'), findsOneWidget);
      expect(find.text('影评参考'), findsOneWidget);
      expect(find.text('悬疑'), findsOneWidget);
      expect(find.text('豆瓣路人'), findsOneWidget);
      expect(find.text('展开全文'), findsOneWidget);

      await tester.tap(find.text('展开全文'));
      await tester.pump();
      expect(find.text('收起'), findsOneWidget);
    });

    testWidgets('renders nothing when castList, reviews, and bgmTags are empty', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslDetailCreditsAndReviews(detail: {'title': '空详情'}),
          ),
        ),
      );
      expect(find.text('演职员'), findsNothing);
      expect(find.text('影评参考'), findsNothing);
    });

    testWidgets('DslEpisodeStillCard falls back to DslDetailContextScope backdrop/cover when ep still is empty', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslDetailContextScope.fromState(
              state: const {
                'detail': {
                  'backdrop': '',
                  'cover': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aW0cAAAAASUVORK5CYII=',
                  'referer': 'https://example.com/',
                },
              },
              route: const {},
              child: Builder(
                builder: (ctx) {
                  final scope = DslDetailContextScope.maybeOf(ctx)!;
                  return DslEpisodeStillCard(
                    title: '第1集',
                    imageUrl: '',
                    fallbackImageUrl: scope.backdrop.isNotEmpty ? scope.backdrop : scope.cover,
                    isPosterFallback: scope.backdrop.isEmpty && scope.cover.isNotEmpty,
                    referer: scope.referer,
                    onTap: () {},
                  );
                },
              ),
            ),
          ),
        ),
      );
      expect(find.byType(HikerImage), findsWidgets);
    });
  });
}
