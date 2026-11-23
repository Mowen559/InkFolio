import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/media_webview_tile.dart';

void main() {
  group('x5_webview_single 别名映射与规范化测试', () {
    test('正确识别 x5, webview, x5_webview 等别名', () {
      expect(ArticleColType.fromString('x5'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('x5_webview'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('x5_webview_single'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('x5_webview_single_no_js'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('webview'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('web_view'), ArticleColType.x5WebviewSingle);
      expect(ArticleColType.fromString('x5{height: 60}'), ArticleColType.x5WebviewSingle);
    });
  });

  group('MediaWebviewTile 高度计算测试', () {
    testWidgets('精确解析带 px/dp 单位的紧凑高度 (如 40px)', (tester) async {
      await tester.pumpWidget(
        TestContextWrapper(
          child: Builder(
            builder: (context) {
              final item = RuleItem(
                title: '分类',
                colType: ArticleColType.x5WebviewSingle,
                url: 'data:text/html;charset=utf-8,%3Cdiv%3Etest%3C%2Fdiv%3E',
                desc: '40px',
              );
              final height = MediaWebviewTile.resolveWebviewItemHeight(context, item);
              expect(height, 40.0);
              return const SizedBox();
            },
          ),
        ),
      );
    });

    testWidgets('分类语义未指定高度时保底 48px/56px 紧凑高度，杜绝 480px 巨石拉伸', (tester) async {
      await tester.pumpWidget(
        TestContextWrapper(
          child: Builder(
            builder: (context) {
              final item = RuleItem(
                title: '分类',
                colType: ArticleColType.x5WebviewSingle,
                url: 'data:text/html;charset=utf-8,%3Cdiv%3Etest%3C%2Fdiv%3E',
              );
              final height = MediaWebviewTile.resolveWebviewItemHeight(context, item);
              expect(height <= 56.0, isTrue);
              expect(height >= 48.0, isTrue);
              return const SizedBox();
            },
          ),
        ),
      );
    });

    testWidgets('常规内嵌网页未指定高度时保持大屏自适应保底', (tester) async {
      await tester.pumpWidget(
        TestContextWrapper(
          child: Builder(
            builder: (context) {
              final item = RuleItem(
                title: '外部大网页',
                colType: ArticleColType.x5WebviewSingle,
                url: 'https://example.com',
              );
              final height = MediaWebviewTile.resolveWebviewItemHeight(context, item);
              expect(height >= 400.0, isTrue);
              return const SizedBox();
            },
          ),
        ),
      );
    });
  });
}

class TestContextWrapper extends StatelessWidget {
  final Widget child;
  const TestContextWrapper({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(body: child),
    );
  }
}
