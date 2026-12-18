import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('方向键只移动选台焦点，Enter 才激活频道', (tester) async {
    final firstFocus = FocusNode(debugLabel: 'channel-1');
    final secondFocus = FocusNode(debugLabel: 'channel-2');
    var firstActivations = 0;
    var secondActivations = 0;
    addTearDown(firstFocus.dispose);
    addTearDown(secondFocus.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FocusTraversalGroup(
          child: Row(children: [
            TvFocusable(
              key: const ValueKey('channel-1'),
              focusNode: firstFocus,
              autoFocus: true,
              onTap: () => firstActivations++,
              child: const Text('频道一'),
            ),
            TvFocusable(
              key: const ValueKey('channel-2'),
              focusNode: secondFocus,
              onTap: () => secondActivations++,
              child: const Text('频道二'),
            ),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(firstFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(firstActivations, 0);
    expect(secondActivations, 0);
    expect(secondFocus.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(secondActivations, 1);
    expect(firstActivations, 0);
  });

  testWidgets('禁用的换台按钮不能获取焦点或触发操作', (tester) async {
    var activations = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DslActionIconButton(
          node: DeepNodeDefinition.fromJson({
            'id': 'disabled-switch',
            'type': 'IconButton',
            'onClick': [
              {
                'type': 'setState',
                'patch': {'shouldNotRun': true}
              }
            ],
          }),
          props: const {
            'disabled': true,
            'icon': 'skip_previous',
            'label': '上一台',
            'iconOnly': true,
          },
          variant: 'ghost',
          item: null,
          index: null,
          onTrigger: (actions, {item, index, event}) => activations++,
        ),
      ),
    ));

    await tester.tap(find.byType(DslActionIconButton));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activations, 0);
  });
}
