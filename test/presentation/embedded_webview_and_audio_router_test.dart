import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_media_router.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HikerMediaRouter Audio Preference & Sniffing Tests', () {
    test('prefersAudio correctly identifies FM, podcast, audio rules', () {
      final fmRule = HikerRule(
        id: '1',
        title: '心理FM酷炫',
        url: 'https://example.com/fm',
      );
      expect(HikerMediaRouter.prefersAudio(fmRule), isTrue);

      final musicRule = HikerRule(
        id: '2',
        title: '网易云音乐',
        url: 'https://example.com/music',
      );
      expect(HikerMediaRouter.prefersAudio(musicRule), isTrue);

      final videoRule = HikerRule(
        id: '3',
        title: '爱奇艺影视',
        url: 'https://example.com/video',
      );
      expect(HikerMediaRouter.prefersAudio(videoRule), isFalse);
    });

    test('classifyDetected routes to audio when rule prefers audio even without extension', () {
      final fmRule = HikerRule(
        id: '1',
        title: '心理FM酷炫',
        url: 'https://example.com/fm',
      );
      // 无后缀的流媒体直链
      final nav = HikerMediaRouter.classifyDetected(
        'https://stream.example.com/live_audio?token=xyz123',
        rule: fmRule,
      );
      expect(nav.kind, equals(HikerNavKind.audio));
    });

    test('classifyDetected routes standard video to video', () {
      final videoRule = HikerRule(
        id: '3',
        title: '电影天堂',
        url: 'https://example.com/movie',
      );
      final nav = HikerMediaRouter.classifyDetected(
        'https://stream.example.com/video.mp4',
        rule: videoRule,
      );
      expect(nav.kind, equals(HikerNavKind.video));
    });
  });

  group('ColTypeResolver Responsive & Carousel Tests', () {
    testWidgets('resolveWebviewItemHeight recognizes carousel vs compact nav', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              // 1. 热门播单 / 轮播图卡片
              final carouselItem = RuleItem(
                title: '热门播单',
                desc: '左右滑动 · 点击进入',
                url: 'data:text/html;charset=utf-8,<html>...</html>',
                colType: ArticleColType.x5WebviewSingle,
              );
              final carouselHeight = ColTypeResolver.resolveWebviewItemHeight(context, carouselItem);
              expect(carouselHeight >= 200.0, isTrue);

              // 2. 紧凑分类导航卡片
              final navItem = RuleItem(
                title: '分类导航',
                desc: '',
                url: 'data:text/html;charset=utf-8,<div>menu</div>',
                colType: ArticleColType.x5WebviewSingle,
              );
              final navHeight = ColTypeResolver.resolveWebviewItemHeight(context, navItem);
              expect(navHeight <= 60.0, isTrue);

              return const SizedBox();
            },
          ),
        ),
      );
    });

    testWidgets('HikerEmbeddedWebview defaults showToolbar to false', (tester) async {
      const webview = HikerEmbeddedWebview(
        url: 'data:text/html;charset=utf-8,<html></html>',
      );
      expect(webview.showToolbar, isFalse);
    });

    testWidgets('HikerEmbeddedWebview supports onBack and onPlayVideos callbacks', (tester) async {
      bool backTriggered = false;
      String? playedPlaylist;

      final webview = HikerEmbeddedWebview(
        url: 'data:text/html;charset=utf-8,<html></html>',
        onBack: () => backTriggered = true,
        onPlayVideos: (json) => playedPlaylist = json,
      );

      expect(webview.onBack, isNotNull);
      expect(webview.onPlayVideos, isNotNull);

      webview.onBack!();
      expect(backTriggered, isTrue);

      webview.onPlayVideos!('[{"title":"心理FM","url":"https://example.com/audio.mp3","use":true}]');
      expect(playedPlaylist, contains('心理FM'));
    });
  });
}
