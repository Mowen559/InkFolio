import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/media_webview_tile.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_embedded_webview.dart';

void main() {
  setUp(() {
    MediaWebviewTile.debugWebviewBuilderOverride = (_, __, ___) => const ColoredBox(
          key: ValueKey('mock_webview_body'),
          color: Colors.black87,
        );
  });

  tearDown(() {
    MediaWebviewTile.debugWebviewBuilderOverride = null;
  });

  test('1. isFullBleedWebviewItem 精确区分真实内嵌网页与 0 高度/轮播/海报拦截/空占位', () {
    expect(
      MediaWebviewTile.isFullBleedWebviewItem(
        RuleItem(title: '开心视频', url: 'https://www.kaixinvod.com/vod/1/', colType: ArticleColType.x5WebviewSingle, desc: 'float&&500'),
      ),
      isTrue,
    );
    expect(
      MediaWebviewTile.isFullBleedWebviewItem(
        RuleItem(title: '隐藏', url: 'https://example.com', colType: ArticleColType.x5WebviewSingle, desc: '0'),
      ),
      isFalse,
    );
    expect(
      MediaWebviewTile.isFullBleedWebviewItem(
        RuleItem(title: '轮播', url: 'hiker://files/SlideX.html', colType: ArticleColType.x5WebviewSingle),
      ),
      isFalse,
    );
    expect(
      MediaWebviewTile.isFullBleedWebviewItem(
        RuleItem(title: '海报横幅', url: 'https://example.com', colType: ArticleColType.x5WebviewSingle, desc: 'list&&240'),
      ),
      isFalse,
    );
    expect(
      MediaWebviewTile.isFullBleedWebviewItem(
        RuleItem(title: '空占位', url: '', colType: ArticleColType.x5WebviewSingle),
      ),
      isFalse,
    );
  });

  testWidgets('2. 手机端 (390x844) 内嵌 x5_webview_single 横向左右全宽撑满且底部保留安全留白', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final items = [
      RuleItem(title: '📌 书签收藏', url: 'hiker://empty', colType: ArticleColType.text1),
      RuleItem(title: '开心视频', url: 'https://www.kaixinvod.com/vod/1/', colType: ArticleColType.x5WebviewSingle),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 30, bottom: 16),
          ),
          child: Scaffold(
            body: ColTypeSliverBuilder.buildPortalScrollView(
              horizontalPadding: 12.0,
              verticalPadding: 8.0,
              maxWidth: double.infinity,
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

    final webFrameFinder = find.byType(EmbeddedWebviewCardFrame);
    expect(webFrameFinder, findsOneWidget);
    final frameRect = tester.getRect(webFrameFinder);
    expect(frameRect.left, 0.0);
    expect(frameRect.right, 390.0);
    expect(frameRect.width, 390.0);

    // 上方普通文本条仍保持 horizontalPadding = 12 两侧对称内边距（390 - 24 = 366）
    final textCardFinder = find.text('📌 书签收藏');
    final textRect = tester.getRect(textCardFinder);
    expect(textRect.left, greaterThanOrEqualTo(12.0));
    expect(textRect.right, lessThanOrEqualTo(378.0));

    // 滚动容器底部保留 verticalPadding (8) + safeAreaBottom (16) + 24 = 48px 留白
    final scrollView = tester.widget<SingleChildScrollView>(find.byType(SingleChildScrollView));
    final resolvedPad = scrollView.padding!.resolve(TextDirection.ltr);
    expect(resolvedPad.bottom, 48.0);
  });

  testWidgets('3. 超阈值长列表 (CustomScrollView) 与大屏 (1440px) 同步保持手机全宽与桌面 maxWidth=1200 居中', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final manyItems = [
      for (int i = 0; i < 50; i++) RuleItem(title: '集数 $i', url: 'https://example.com/$i', colType: ArticleColType.text1),
      RuleItem(title: '内嵌页', url: 'https://www.kaixinvod.com/', colType: ArticleColType.x5WebviewSingle),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1440, 900)),
          child: Scaffold(
            body: ColTypeSliverBuilder.buildPortalScrollView(
              horizontalPadding: 24.0,
              verticalPadding: 8.0,
              maxWidth: 1680.0,
              mainAxisSpacing: 8.0,
              crossAxisSpacing: 8.0,
              items: manyItems,
              onItemTap: (_) {},
            ),
          ),
        ),
      ),
    );

    final scrollCtrl = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    expect(scrollCtrl, isNotNull);

    // 单测宽屏下 MediaWebviewTile 直接收敛在 maxWidth=1200 内居中，且容器主动撑满 1200px 不回缩为 0
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1440, 900)),
          child: Scaffold(
            body: Builder(
              builder: (ctx) => MediaWebviewTile.buildEmbeddedWebviewItem(ctx, manyItems.last, null),
            ),
          ),
        ),
      ),
    );
    final wideRect = tester.getRect(find.byType(EmbeddedWebviewCardFrame));
    expect(wideRect.width, 1200.0);
    expect(wideRect.left, 120.0);
  });
}
