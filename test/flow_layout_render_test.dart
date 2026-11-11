import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  group('流体排版聚合与渲染专项测试 (Flow Layout & Grouping Test)', () {
    testWidgets('1. 连续 10 个 scroll_button 自动聚类为单个跨 60 栅格水平滚动条，绝不切碎为 10 行', (tester) async {
      final items = List.generate(10, (i) => RuleItem(
        title: i == 2 ? '““全部””' : '源$i',
        url: 'hiker://filter/$i',
        colType: ArticleColType.scrollButton,
      ));

      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                final tiles = ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  onItemTap: (it) {},
                );
                return StaggeredGrid.count(
                  crossAxisCount: 60,
                  children: tiles,
                );
              },
            ),
          ),
        ),
      );

      // 验证总共只生成了 1 个聚合 StaggeredGridTile，而不是 10 个单独 tile！
      final tiles = ColTypeResolver.buildFlowTiles(
        context: capturedCtx,
        items: items,
        onItemTap: (it) {},
      );
      expect(tiles.length, 1);

      // 验证内部存在水平滑动的 ListView
      final listViewFinder = find.byType(ListView);
      expect(listViewFinder, findsOneWidget);

      final lv = tester.widget<ListView>(listViewFinder);
      expect(lv.scrollDirection, Axis.horizontal);

      // 验证高亮选中状态已正确剥除无语义空引号并优雅展示
      expect(find.text('全部'), findsOneWidget);
    });

    testWidgets('2. 连续 flex_button 自动聚类为单个 Wrap 弹性自适应流容器', (tester) async {
      final items = [
        RuleItem(title: '模式：本地解析', url: 'hiker://empty', colType: ArticleColType.flexButton),
        RuleItem(title: '模式：官方APP', url: 'hiker://empty', colType: ArticleColType.flexButton),
        RuleItem(title: '登录阿里账号', url: 'hiker://empty', colType: ArticleColType.flexButton),
      ];

      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                final tiles = ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  onItemTap: (it) {},
                );
                return StaggeredGrid.count(
                  crossAxisCount: 60,
                  children: tiles,
                );
              },
            ),
          ),
        ),
      );

      final tiles = ColTypeResolver.buildFlowTiles(
        context: capturedCtx,
        items: items,
        onItemTap: (it) {},
      );
      expect(tiles.length, 1);

      final wrapFinder = find.byType(Wrap);
      expect(wrapFinder, findsOneWidget);

      expect(find.text('模式：本地解析'), findsOneWidget);
      expect(find.text('模式：官方APP'), findsOneWidget);
      expect(find.text('登录阿里账号'), findsOneWidget);
    });

    testWidgets('3. input 渲染为可交互真实输入框，支持文字输入与回车/点击提交', (tester) async {
      RuleItem? submittedItem;
      final inputItem = RuleItem(
        title: '搜索',
        desc: '请输入关键词...',
        url: 'hiker://search',
        colType: ArticleColType.input,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                return StaggeredGrid.count(
                  crossAxisCount: 60,
                  children: ColTypeResolver.buildFlowTiles(
                    context: ctx,
                    items: [inputItem],
                    onItemTap: (it) => submittedItem = it,
                  ),
                );
              },
            ),
          ),
        ),
      );

      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);

      // 模拟用户打字
      await tester.enterText(textFieldFinder, '庆余年');
      await tester.pump();

      // 点击搜索按钮
      final searchBtnFinder = find.text('搜索');
      expect(searchBtnFinder, findsOneWidget);
      await tester.tap(searchBtnFinder);
      await tester.pump();

      expect(submittedItem != null, true);
      expect(submittedItem!.input, '庆余年');
    });

    testWidgets('4. hiker://images/icon_* 智能映射为语义图标，绝不触发网络图片报错', (tester) async {
      final items = [
        RuleItem(title: '搜索：默认', img: 'hiker://images/icon_search6', colType: ArticleColType.icon3RoundFill),
        RuleItem(title: '我的阿里', img: 'hiker://images/icon_cloud6', colType: ArticleColType.icon3RoundFill),
        RuleItem(title: '切换热搜', img: 'hiker://images/icon_fire', colType: ArticleColType.icon3RoundFill),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                return StaggeredGrid.count(
                  crossAxisCount: 60,
                  children: ColTypeResolver.buildFlowTiles(
                    context: ctx,
                    items: items,
                    onItemTap: (it) {},
                  ),
                );
              },
            ),
          ),
        ),
      );

      // 验证各个语义图标成功渲染
      expect(find.byIcon(Icons.search_rounded), findsOneWidget);
      expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
      expect(find.byIcon(Icons.local_fire_department_rounded), findsOneWidget);

      expect(find.text('搜索：默认'), findsOneWidget);
      expect(find.text('我的阿里'), findsOneWidget);
      expect(find.text('切换热搜'), findsOneWidget);
    });
  });
}
