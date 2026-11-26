import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  testWidgets('IconCardTile centers icon and title horizontally inside grid cell', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final iconItems = [
      RuleItem(title: '首页', colType: ArticleColType.icon3Small, url: 'hiker://empty'),
      RuleItem(title: '分类', colType: ArticleColType.icon3Small, url: 'hiker://empty'),
      RuleItem(title: '排行', colType: ArticleColType.icon3Small, url: 'hiker://empty'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 900,
            child: Builder(
              builder: (ctx) => StaggeredGrid.count(
                crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                children: ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: iconItems,
                  availableWidth: 900,
                  onItemTap: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect((tester.getCenter(find.text('首页')).dx - 150.0).abs(), lessThan(4.0));
    expect((tester.getCenter(find.text('分类')).dx - 450.0).abs(), lessThan(4.0));
    expect((tester.getCenter(find.text('排行')).dx - 750.0).abs(), lessThan(4.0));
  });

  testWidgets('ScrollButtonBar expanded Wrap packs short pills horizontally instead of stacking vertically', (tester) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final items = ['◀ 首页', '电影', '剧集', '动漫', '综艺', '筛选 ▾', '🎨 换色']
        .map((t) => RuleItem(title: t, colType: ArticleColType.scrollButton, url: 'hiker://empty'))
        .toList();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Builder(
              builder: (ctx) => LayoutBuilder(
                builder: (_, c) => StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  children: ColTypeResolver.buildFlowTiles(
                    context: ctx,
                    items: items,
                    availableWidth: c.maxWidth,
                    onItemTap: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('scroll-button-expand-toggle')));
    await tester.pump();

    final rHome = tester.getRect(find.text('◀ 首页'));
    final rMovie = tester.getRect(find.text('电影'));
    final rDrama = tester.getRect(find.text('剧集'));
    expect(rHome.top, equals(rMovie.top));
    expect(rMovie.top, equals(rDrama.top));
    expect(rDrama.left, greaterThan(rMovie.right));
  });

  testWidgets('icon_5 row stays 5 equal centered columns on wide desktop width', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final items = ['收藏', '分类', '搜索', '最新', '切换']
        .map((t) => RuleItem(title: t, colType: ArticleColType.icon5, url: 'hiker://empty'))
        .toList();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1000,
            child: Builder(
              builder: (ctx) => StaggeredGrid.count(
                crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                children: ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  availableWidth: 1000,
                  onItemTap: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect((tester.getCenter(find.text('收藏')).dx - 100.0).abs(), lessThan(4.0));
    expect((tester.getCenter(find.text('搜索')).dx - 500.0).abs(), lessThan(4.0));
    expect((tester.getCenter(find.text('切换')).dx - 900.0).abs(), lessThan(4.0));
  });

  testWidgets('avatar and text_icon render compact 28px icon inline with title and desc', (tester) async {
    final avatarItem = RuleItem(
      title: '全站热播',
      desc: '更多',
      img: '',
      url: 'hiker://empty',
      colType: ArticleColType.avatar,
    );
    final textIconItem = RuleItem(
      title: '右图条目',
      desc: '',
      img: '',
      url: 'hiker://empty',
      colType: ArticleColType.textIcon,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            child: Builder(
              builder: (ctx) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ColTypeResolver.buildItemWidget(context: ctx, item: avatarItem, onTap: () {}),
                  ColTypeResolver.buildItemWidget(context: ctx, item: textIconItem, onTap: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final titleRect = tester.getRect(find.text('全站热播'));
    final descRect = tester.getRect(find.text('更多'));
    expect((titleRect.center.dy - descRect.center.dy).abs(), lessThan(4.0));
    expect(descRect.left, greaterThan(titleRect.left));

    final iconFinder = find.byIcon(Icons.apps_rounded);
    expect(tester.getSize(iconFinder.first).width, lessThanOrEqualTo(28.0));
    expect((tester.getCenter(iconFinder.first).dy - titleRect.center.dy).abs(), lessThan(4.0));
    expect(tester.getCenter(iconFinder.last).dx, greaterThan(tester.getCenter(find.text('右图条目')).dx));
  });
}
