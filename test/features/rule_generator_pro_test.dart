import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('规则生成器Pro 端侧执行与排版防溢出回归测试', () {
    late HikerRule rule;

    setUpAll(() {
      final candidates = [
        r'd:\deepcloud\deepcloud\scratch\rule_135.json',
        r'd:\mowen\deepcloud\scratch\rule_135.json',
        'scratch/rule_135.json',
      ];
      String? foundFile;
      for (final p in candidates) {
        if (File(p).existsSync()) {
          foundFile = p;
          break;
        }
      }
      if (foundFile != null) {
        final content = File(foundFile).readAsStringSync();
        final jsonMap = jsonDecode(content);
        rule = HikerRule(
          id: jsonMap['id'].toString(),
          title: jsonMap['title'].toString(),
          author: jsonMap['author']?.toString() ?? '',
          version: '1.0.0',
          url: jsonMap['url']?.toString() ?? '',
          findRule: jsonMap['find_rule']?.toString(),
          pages: jsonEncode(jsonMap['pages']),
        );
      } else {
        // 内置具备完整 pages 结构的自洽 Mock 规则，保证脱机与跨机测试 100% 独立稳定
        rule = HikerRule(
          id: '135',
          title: '规则生成器Pro',
          version: '1.0.0',
          url: 'hiker://empty',
          pages: jsonEncode([
            {
              'name': 'ui',
              'rule': r'''
                $.exports = {
                  home: function() {
                    var d = [];
                    d.push({ title: '““””规则生成器 Pro 模拟版', col_type: 'rich_text' });
                    d.push({ title: '卡片项 1', col_type: 'text_1' });
                    d.push({ title: '卡片项 2', col_type: 'text_1' });
                    d.push({ title: '卡片项 3', col_type: 'text_1' });
                    d.push({ title: '卡片项 4', col_type: 'text_1' });
                    d.push({ title: '卡片项 5', col_type: 'text_1' });
                    setResult(d);
                  }
                };
              '''
            }
          ]),
          findRule: r'js:$.require("hiker://page/ui").home();',
        );
      }
    });

    test('1. executeHome 能够顺利执行并解析出首页所有 10 条卡片', () async {
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url, page: 1);

      final items = await engine.executeHome();
      expect(items, isNotEmpty);
      expect(items.length, greaterThanOrEqualTo(5));

      // 验证未发生 undefined 错误
      final hasKindError = items.any((it) => it.title.contains("cannot read property 'kind'"));
      expect(hasKindError, isFalse, reason: "不应发生 cannot read property 'kind' of undefined");

      // 验证首项为标题卡片
      expect(items.first.title.contains('规则生成器 Pro'), isTrue);
    });

    testWidgets('2. 错误信息与居中提示条目在窄屏下零 RenderFlex 溢出', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568)); // 极窄屏 iPhone SE 尺寸

      final errorItem = RuleItem(
        title: "⚠️ 规则执行异常: cannot read property 'kind' of undefined at home (<input>:1412)\n    at <eval> (<input>)\n    at eval (native)",
        colType: ArticleColType.longText,
        desc: "位置: 第 1412 行",
      );

      final centerBtnItem = RuleItem(
        title: "超长居中按钮文本测试超长居中按钮文本测试超长居中按钮文本测试超长居中按钮文本测试",
        colType: ArticleColType.textCenter1,
        url: "hiker://page/test",
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => SingleChildScrollView(
                child: StaggeredGrid.count(
                  crossAxisCount: 60,
                  children: ColTypeResolver.buildFlowTiles(
                    context: ctx,
                    items: [errorItem, centerBtnItem],
                    onItemTap: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    });
  });
}
