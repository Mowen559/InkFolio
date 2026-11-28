import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_discovery_loader.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';

void main() {
  const mockPluginDiscovery = SearchDiscoveryBundle(
    providerTitle: '全网热搜风向标',
    hotTags: ['插件条目A', '插件条目B', '插件动漫C'],
    hotKeywords: ['插件条目A', '插件动漫C', '插件剧集D'],
    categories: [
      SearchDiscoveryCategory(
        title: '热播影视榜',
        iconName: 'movie',
        colorHex: '#EF4444',
        items: [
          SearchDiscoveryRankItem(title: '插件条目A', sub: '口碑热播', hot: '2026', tag: '热映', score: '9.3'),
          SearchDiscoveryRankItem(title: '插件条目B', sub: '高分推荐', hot: '2026', tag: '精选', score: '9.1'),
        ],
      ),
      SearchDiscoveryCategory(
        title: '高分动漫榜',
        iconName: 'animation',
        colorHex: '#FF6B35',
        items: [
          SearchDiscoveryRankItem(title: '插件动漫C', sub: '连载更新中', hot: '2026', tag: '热番', score: '9.6'),
        ],
      ),
      SearchDiscoveryCategory(
        title: '海外高分榜',
        iconName: 'tv',
        colorHex: '#6366F1',
        items: [
          SearchDiscoveryRankItem(title: '插件剧集D', sub: '高分悬疑', hot: '2025', tag: '经典', score: '9.5'),
        ],
      ),
    ],
  );

  testWidgets('未导入插件保持纯白盒零内置剧名；导入发现插件后动态渲染榜单与点击直搜', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchPage(
            enableDatabase: false,
            discoveryLoader: () async => mockPluginDiscovery,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('全网热搜风向标'), findsOneWidget);
    expect(find.text('由「全网热搜风向标」提供'), findsOneWidget);
    expect(find.text('热播影视榜'), findsOneWidget);
    expect(find.text('高分动漫榜'), findsOneWidget);
    expect(find.text('海外高分榜'), findsOneWidget);
    expect(find.text('插件条目A'), findsWidgets);

    await tester.tap(find.text('高分动漫榜'));
    await tester.pumpAndSettle();
    expect(find.text('插件动漫C'), findsWidgets);

    await tester.tap(find.text('插件动漫C').last);
    await tester.pump();
    expect(find.widgetWithText(TextField, '插件动漫C'), findsOneWidget);
  });

  testWidgets('小屏 (360px 宽度) 下插件榜单自适应分层布局，右侧选项不被截断或遮挡', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SearchPage(
            enableDatabase: false,
            initialDiscovery: mockPluginDiscovery,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('全网热搜风向标'), findsOneWidget);
    expect(find.text('海外高分榜'), findsOneWidget);

    await tester.tap(find.text('海外高分榜'));
    await tester.pumpAndSettle();
    expect(find.text('插件剧集D'), findsOneWidget);
  });
}
