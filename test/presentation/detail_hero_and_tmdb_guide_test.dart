import 'package:deepcloud_mobile/core/dsl/dsl_host_navigation_helper.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_hero_header.dart';
import 'package:deepcloud_mobile/presentation/toolkits/tmdb_match_and_settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DslDetailHeroHeader uses compact top padding when fullBleed is false', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: DslDetailHeroHeader(
              fullBleed: false,
              props: const {
                'title': '测试剧集',
                'backdrop': 'https://example.com/bg.jpg',
                'cover': 'https://example.com/cover.jpg',
                'year': '2026',
                'rating': 8.7,
                'tmdbMatched': true,
                'description': '简介文本',
              },
              quickPlayLabel: '继续播放 第01集',
              onQuickPlayFirst: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final paddings = tester.widgetList<Padding>(find.byType(Padding)).map((w) => w.padding);
    final hasCompactTop = paddings.any(
      (p) => p is EdgeInsets && p.top == 16 && p.bottom == 16,
    );
    expect(hasCompactTop, isTrue);
    expect(find.text('继续播放 第01集'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('openBrowser host target rejects non-http URLs', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () async {
              result = await DslHostNavigationHelper.handleOpenHost(
                ctx,
                'openBrowser',
                params: const {'url': 'javascript:alert(1)'},
              );
            },
            child: const Text('GO'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('GO'));
    await tester.pump();
    expect(result, isFalse);
  });

  test('TmdbMatchAndSettingsSheet exposes official TMDB apply URL', () {
    expect(
      TmdbMatchAndSettingsSheet.tmdbApiApplyUrl,
      'https://www.themoviedb.org/settings/api',
    );
  });
}
