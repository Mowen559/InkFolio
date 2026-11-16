import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  test('HikerActionParser 正确将 input:// 交互协议识别为单一动作', () {
    const raw = 'input://请输入验证码?@lazyRule=.js:putVar("last_captcha", input); "toast://验证码已提交";';
    final pipeline = HikerActionParser.splitActionPipeline(raw);
    expect(pipeline.length, equals(1));
    final act = HikerActionParser.parseScriptAction(raw);
    expect(act?.marker, equals('input'));
    expect(act?.baseUrl, equals('input://请输入验证码?'));
  });

  testWidgets('input:// 交互协议支持附带验证码图片 (extra.img / item.img) 并在弹窗中直观展示', (tester) async {
    final rule = HikerRule(
      id: 'test-captcha-rule',
      title: '验证码测试源',
      url: 'hiker://empty',
    );

    const image = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAACXBIWXMAAAABAAAAAQBPJcTWAAAAF0lEQVR4nGP4y8BAEiJN9aiGUQ1DSgMAfsz9ATa/hGgAAAAASUVORK5CYII=';
    late Future<void> dispatched;
    final item = RuleItem(
      title: '需要输入验证码',
      url: 'input://请输入验证码?@lazyRule=.js:return "toast://验证码已提交 " + input;',
      img: image,
      extra: {
        'img': image,
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return Center(
                child: ElevatedButton(
                  onPressed: () {
                    dispatched = HikerActionDispatcher.dispatchClick(
                      context: context,
                      item: item,
                      rule: rule,
                      onVarChanged: (_, __) {},
                      onRefresh: () {},
                      onPlayVideo: (_, __) {},
                    );
                  },
                  child: const Text('触发验证'),
                ),
              );
            },
          ),
        ),
      ),
    );

    // 1. 点击触发交互协议
    AppDatabase.ensureFfiInitialized();
    await tester.runAsync(() => tester.tap(find.text('触发验证')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 2. 验证弹窗是否正确弹出，标题和输入框是否存在
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('请输入验证码'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    // 3. 用户输入验证码并点击确定
    await tester.enterText(find.byType(TextField), '4829');
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, '确定'));
      await tester.pump();
      await dispatched.timeout(const Duration(seconds: 15));
    });
    await tester.pumpAndSettle();

    // 4. 输入弹窗应已关闭
    expect(find.text('请输入验证码'), findsNothing);
    expect(find.text('验证码已提交 4829'), findsOneWidget);
  });
}
