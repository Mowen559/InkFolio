import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';

void main() {
  group('《云盘君.简》首屏免责与主页渲染端到端测试', () {
    testWidgets('1. 首屏使用前须知渲染：彻底消除““””杂质引号，文字换行分明，按钮优雅呈现', (tester) async {
      final items = [
        RuleItem(
          title: '<big>““””<strong>使用前须知</strong></big>',
          url: 'hiker://empty',
          colType: ArticleColType.textCenter1,
          extra: {'lineVisible': false},
        ),
        RuleItem(
          title: '1. 本小程序所有代码全部开源，且本规则为学习目的，请于导入24小时内删除！！！<br>2. 本小程序<b>完全免费</b>，如果你是付费购买的恭喜你被骗了。<br>当然如果有能力想鼓励作者的可以<a href="hiker://page/Donate.v">支持一下</a>。<br>3. 本小程序是在原版「云盘君」的基础进行的二次修改，请支持原版。<br>4. 请「云盘君.简」的二次修改尊重一下原版，谢谢。<br><br><b>开始使用本规则即代表遵守规则条例</b><br>当前版本：183',
          colType: ArticleColType.richText,
        ),
        RuleItem(
          title: '',
          colType: ArticleColType.line,
        ),
        RuleItem(
          title: '““我同意以上要求””',
          url: 'lazyRule=.js:setItem("first", "183"); refreshPage(); return "toast://感谢您的理解";',
          colType: ArticleColType.textCenter1,
          extra: {'id': '123timer'},
        ),
      ];

      RuleItem? clickedItem;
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
                    onItemTap: (it) => clickedItem = it,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // 验证标题：纯净“使用前须知”，绝对不存在““””
      expect(find.text('使用前须知'), findsOneWidget);
      expect(find.textContaining('““””'), findsNothing);

      // 验证正文：文本渲染且支持一下链接可点击
      expect(find.textContaining('本小程序所有代码全部开源'), findsOneWidget);
      expect(find.textContaining('支持一下'), findsOneWidget);

      // 验证分割线存在
      expect(find.byType(Divider), findsOneWidget);

      // 验证操作按钮已更新为“我同意以上要求”（剥离双引号）
      final agreeFinder = find.text('我同意以上要求');
      expect(agreeFinder, findsOneWidget);

      await tester.tap(agreeFinder);
      await tester.pump();
      expect(clickedItem != null, isTrue);
      expect(clickedItem!.title, contains('我同意以上要求'));
      expect(clickedItem!.url, contains('lazyRule'));
    });

    testWidgets('2. 通关进入第二页聚合搜索：分类水平滚动、输入框与图标流体渲染正常', (tester) async {
      final items = [
        RuleItem(
          title: '<font color="#13B61B">▐ </font><b>温馨提示<b>',
          colType: ArticleColType.richText,
        ),
        RuleItem(
          title: '未检测到登录信息，点我跳转登录账号页面',
          colType: ArticleColType.text1,
        ),
        RuleItem(
          title: '搜索：默认',
          img: 'hiker://images/icon_search6',
          colType: ArticleColType.icon3RoundFill,
        ),
        RuleItem(
          title: '我的阿里',
          img: 'hiker://images/icon_cloud6',
          colType: ArticleColType.icon3RoundFill,
        ),
        RuleItem(
          title: '设置|本地解析',
          img: 'hiker://images/icon_settings',
          colType: ArticleColType.icon3RoundFill,
        ),
        RuleItem(
          title: '搜索',
          desc: '请输入影视关键词',
          url: 'lazyRule=.js:putMyVar("s", input); refreshPage(); return "hiker://empty";',
          colType: ArticleColType.input,
        ),
        RuleItem(
          title: '🌟',
          url: 'hiker://collection?rule=云盘君.简',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '““全部””',
          url: 'lazyRule=.js:clearItem("rule"); refreshPage(); return "hiker://empty";',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '小云',
          url: 'lazyRule=.js:setItem("rule", "小云"); refreshPage(); return "hiker://empty";',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '易搜',
          url: 'lazyRule=.js:setItem("rule", "易搜"); refreshPage(); return "hiker://empty";',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '盘搜',
          url: 'lazyRule=.js:setItem("rule", "盘搜"); refreshPage(); return "hiker://empty";',
          colType: ArticleColType.scrollButton,
        ),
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
      await tester.pump();

      // 验证水平滚动分类条
      expect(find.byType(ListView), findsOneWidget);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('小云'), findsOneWidget);
      expect(find.text('易搜'), findsOneWidget);
      expect(find.text('盘搜'), findsOneWidget);

      // 验证真实输入框
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('搜索'), findsOneWidget);

      // 验证无任何异常抛出
      expect(tester.takeException(), isNull);
    });
  });
}
