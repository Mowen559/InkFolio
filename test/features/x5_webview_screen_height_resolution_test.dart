import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('【Flutter功能测试 1】screen-150 视口表达式在 PC 桌面端 (900px) 动态高度自适应计算', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: Builder(
            builder: (context) {
              final item = RuleItem(
                title: '夸克网盘',
                url: 'https://pan.quark.cn',
                colType: ArticleColType.x5WebviewSingle,
                desc: 'list&&screen-150',
              );

              final height = ColTypeResolver.resolveWebviewItemHeight(context, item);

              // 优化后海阔规范：900 - 150 - 24 = 726px，不再重复过度扣减 120px
              expect(height >= 680.0, true, reason: '在 900px 屏幕下，screen-150 必须获得 >= 680px 的充裕可用高度');
              expect(height, 726.0, reason: '精确计算值应为 900 - 150 - 24 = 726.0');
              expect(height != 320.0, true, reason: '严禁退化回硬编码的 320px 矮小截断');

              return const SizedBox();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('【Flutter功能测试 2】纯 screen 与 100%/float/flex 关键字在移动与桌面大屏的弹性撑满', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800)),
          child: Builder(
            builder: (context) {
              final screenItem = RuleItem(
                title: '纯屏幕',
                url: 'https://pan.quark.cn',
                colType: ArticleColType.x5WebviewSingle,
                desc: 'screen',
              );
              final screenH = ColTypeResolver.resolveWebviewItemHeight(context, screenItem);
              expect(screenH >= 580.0, true, reason: '纯 screen 必须自适应屏幕高度');

              final floatItem = RuleItem(
                title: 'float组件',
                url: 'https://pan.quark.cn',
                colType: ArticleColType.x5WebviewSingle,
                desc: '100%&&float',
              );
              final floatH = ColTypeResolver.resolveWebviewItemHeight(context, floatItem);
              expect(floatH >= 600.0, true, reason: 'float/100% 必须自适应充满视口');

              return const SizedBox();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('【Flutter功能测试 3】显式数字高度与 extra.height 兼容性测试', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: Builder(
            builder: (context) {
              // 场景 A: desc 纯数字
              final numItem = RuleItem(
                title: '固定520',
                url: 'https://example.com',
                colType: ArticleColType.x5WebviewSingle,
                desc: 'list&&520',
              );
              final numH = ColTypeResolver.resolveWebviewItemHeight(context, numItem);
              expect(numH, 520.0);

              // 场景 B: extra.height 优先
              final extraItem = RuleItem(
                title: 'Extra高度',
                url: 'https://example.com',
                colType: ArticleColType.x5WebviewSingle,
                desc: 'list&&400',
                extra: const {'height': 650},
              );
              final extraH = ColTypeResolver.resolveWebviewItemHeight(context, extraItem);
              expect(extraH, 650.0);

              return const SizedBox();
            },
          ),
        ),
      ),
    );
  });

  testWidgets('【Flutter功能测试 4】无任何高度描述时的安全兜底保障 (杜绝 320px)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 900)),
          child: Builder(
            builder: (context) {
              final blankItem = RuleItem(
                title: '空白描述',
                url: 'https://example.com',
                colType: ArticleColType.x5WebviewSingle,
                desc: '',
              );
              final fallbackH = ColTypeResolver.resolveWebviewItemHeight(context, blankItem);
              expect(fallbackH >= 580.0, true, reason: '桌面端兜底高度必须 >= 580px');
              expect(fallbackH != 320.0, true, reason: '绝不可退化为 320px');

              return const SizedBox();
            },
          ),
        ),
      ),
    );
  });
}
