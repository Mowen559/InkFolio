import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/media_webview_tile.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    MediaWebviewTile.debugWebviewBuilderOverride = (_, __, ___) => const ColoredBox(
          key: ValueKey('mock_fullscreen_webview'),
          color: Colors.black,
        );
  });

  tearDown(() {
    MediaWebviewTile.debugWebviewBuilderOverride = null;
  });

  group('独立与全视口 WebView 识别与大屏全宽全高适配', () {
    test('1. 夹带空白分隔符与 0 高度隐藏 x5 占位时仍识别为独立全屏 WebView', () {
      final items = [
        RuleItem(title: '', url: 'https://helper.example.com', colType: ArticleColType.x5WebviewSingle, desc: '0'),
        RuleItem(title: '', colType: ArticleColType.lineBlank),
        RuleItem(title: '', colType: ArticleColType.bigBlankBlock),
        RuleItem(title: '库库光影', url: 'https://m.kzzy.fun/', colType: ArticleColType.x5WebviewSingle, desc: ''),
      ];
      final resolved = HomeInlinePlayerHost.resolveStandaloneWebviewItem(items);
      expect(resolved, isNotNull);
      expect(resolved!.url, 'https://m.kzzy.fun/');

      final mixedWithCard = [
        RuleItem(title: '普通文本', url: 'https://example.com', colType: ArticleColType.text1),
        RuleItem(title: '网页', url: 'https://m.kzzy.fun/', colType: ArticleColType.x5WebviewSingle, desc: ''),
      ];
      expect(HomeInlinePlayerHost.resolveStandaloneWebviewItem(mixedWithCard), isNull);
    });

    testWidgets('2. 1920x1080 桌面全屏/最大化模式下全视口 WebView 无 1200px 收缩且无 680px 底部截断', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = [
        RuleItem(title: '网页门户', url: 'https://m.kzzy.fun/', colType: ArticleColType.x5WebviewSingle, desc: '100%'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1920, 1080)),
            child: Scaffold(
              body: ColTypeSliverBuilder.buildPortalScrollView(
                horizontalPadding: 20.0,
                verticalPadding: 6.0,
                maxWidth: 1180.0,
                mainAxisSpacing: 8.0,
                crossAxisSpacing: 8.0,
                items: items,
                onItemTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final frameFinder = find.byType(EmbeddedWebviewCardFrame);
      expect(frameFinder, findsOneWidget);
      final frameWidget = tester.widget<EmbeddedWebviewCardFrame>(frameFinder);
      expect(frameWidget.flushEdge, isTrue);

      final rect = tester.getRect(frameFinder);
      expect(rect.left, 0.0);
      expect(rect.width, 1920.0);
      expect(rect.top, 0.0);
      expect(rect.height, 1080.0);
    });

    testWidgets('3. 超高桌面屏 (1920x1080) 未标关键字时的兜底高度不再被 680px 矮封顶', (tester) async {
      late double resolvedHeight;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1920, 1080)),
            child: Builder(
              builder: (ctx) {
                resolvedHeight = MediaWebviewTile.resolveWebviewItemHeight(
                  ctx,
                  RuleItem(title: '桌面站点', url: 'https://example.com', colType: ArticleColType.x5WebviewSingle, desc: ''),
                );
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(resolvedHeight, greaterThan(950.0));
    });
  });
}
