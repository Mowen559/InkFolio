import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/action/action_page_nav_executor.dart';
import 'package:deepcloud_mobile/core/router/parser/hiker_action_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/image_viewer_page.dart';

void main() {
  testWidgets('图片 URL(@image=.js: 解密后缀) 点击打开图片查看页而不是被当 JS 拦截',
      (tester) async {
    const imageUrl =
        'https://img.example/a.jpg@image=.js:(() => {\n return 1; })';
    final rule = HikerRule(id: 'r1', title: '测试', url: 'hiker://empty');
    final item = RuleItem(
      title: '图',
      img: imageUrl,
      url: imageUrl,
      colType: ArticleColType.pic1Full,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () {
              ActionPageNavExecutor.execute(
                context: ctx,
                nav: HikerNavigation(kind: HikerNavKind.unknown, url: imageUrl),
                item: item,
                rule: rule,
                onVarChanged: (_, __) {},
                onRefresh: () {},
                onPlayVideo: (_, __) {},
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ImageViewerPage), findsOneWidget);
    // HikerImage 的 @image= 加载有 45s timeout 定时器，推进假时钟让它结束，避免 pending timer 断言失败
    await tester.pump(const Duration(seconds: 46));
  });
}
