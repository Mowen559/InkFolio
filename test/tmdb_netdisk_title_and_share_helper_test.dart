import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_detail_enrichment_service.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';

void main() {
  group('TMDB Netdisk Title Cleaning & DetailHeader Integration', () {
    test('parseMediaFilename cleans Quark share prefix, CJK dots, fullwidth tags, and rejects hex IDs', () {
      final p1 = TmdbToolkitService.parseMediaFilename('F^凡.人.修.仙.传（2022国漫）');
      expect(p1.title, '凡人修仙传');
      expect(p1.year, 2022);

      final p2 = TmdbToolkitService.parseMediaFilename('[4K] 庆.余.年.第二季（2024全集）');
      expect(p2.title, contains('庆余年'));
      expect(p2.year, 2024);

      final p3 = TmdbToolkitService.parseMediaFilename('3443b55d8ab62a5c7d8d7dc3bd38ebca');
      expect(p3.title, '3443b55d8ab62a5c7d8d7dc3bd38ebca');
    });

    testWidgets('showDslModal captures input for both field and key definitions', (tester) async {
      Map<String, dynamic>? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                submitted = await DslHostBridge.showDslModal(ctx, {
                  'title': '配置 TMDB',
                  'fields': [
                    {'key': 'apiKey', 'label': 'Key'},
                    {'field': 'apiProxy', 'label': 'Proxy'},
                  ],
                });
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), 'demo_tmdb_key');
      await tester.enterText(find.byType(TextField).at(1), 'https://tmdb-proxy.example');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(submitted?['apiKey'], 'demo_tmdb_key');
      expect(submitted?['apiProxy'], 'https://tmdb-proxy.example');
    });

    test('mergeTmdbIntoDetail preserves playlists while enriching metadata', () {
      final base = {
        'title': 'F^凡.人.修.仙.传（2022国漫）',
        'summary': '已全量扫描 4 个目录，清洗出 193 集视频',
        'playlists': [
          {
            'name': '001-100',
            'episodes': [
              {'name': '001.mp4', 'fid': 'f1', 'url': 'https://pan.quark.cn/s/4306cedfe0e8'},
            ],
          },
        ],
      };
      final enriched = DslDetailEnrichmentService.mergeTmdbIntoDetail(base, {
        'tmdbId': 106651,
        'mediaType': 'tv',
        'title': '凡人修仙传',
        'cover': 'https://image.tmdb.org/t/p/w500/poster.jpg',
        'backdrop': 'https://image.tmdb.org/t/p/w1280/bg.jpg',
        'year': '2020',
        'rating': '8.4',
        'genres': '动画 / 奇幻 / 武侠',
        'description': '一个普通的山村穷小子韩立进入修仙门派的故事。',
      });
      expect(enriched['tmdbMatched'], isTrue);
      expect(enriched['rating'], '8.4');
      expect(enriched['cover'], 'https://image.tmdb.org/t/p/w500/poster.jpg');
      expect((enriched['playlists'] as List).length, 1);
      expect(((enriched['playlists'] as List).first['episodes'] as List).first['fid'], 'f1');
    });

    testWidgets('DslDetailHeroHeader renders TMDB badge, rating, genres and description', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslDetailHeroHeader(
              props: {
                'title': '凡人修仙传',
                'tmdbMatched': true,
                'year': '2020',
                'genres': '动画 / 奇幻',
                'rating': '8.4',
                'description': '凡人修仙故事简介',
              },
            ),
          ),
        ),
      );
      expect(find.text('凡人修仙传'), findsOneWidget);
      expect(find.text('TMDB'), findsOneWidget);
      expect(find.text('★ 8.4'), findsOneWidget);
      expect(find.text('动画 / 奇幻'), findsOneWidget);
    });
  });
}
