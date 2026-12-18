import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/cloud_login_gate.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/interactive_input_widget.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_form_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('CloudLoginGate 在 MaterialApp.builder 外层提供 Overlay/Navigator，输入删除再输入零异常', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      token: '',
      loggedIn: false,
      hasLoggedInOnce: false,
      offlineGuestMode: false,
      sessionHydrated: true,
    );

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    addTearDown(() => FlutterError.onError = prevHandler);

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => CloudLoginGate(child: child ?? const SizedBox.shrink()),
        home: const Scaffold(body: Text('HOME')),
      ),
    );
    await tester.pumpAndSettle();

    final userField = find.widgetWithText(TextField, '用户名');
    expect(userField, findsOneWidget);

    await tester.tap(userField);
    await tester.pump();
    await tester.enterText(userField, 'abc');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    await tester.enterText(userField, 'abxyz');
    await tester.pump();

    expect(errors, isEmpty);
    final widget = tester.widget<TextField>(userField);
    expect(widget.controller?.text, 'abxyz');
  });

  testWidgets('InteractiveInputWidget 删除默认值并在重建时不会把已删除内容回填', (tester) async {
    final item = RuleItem(
      title: '确定',
      colType: ArticleColType.input,
      extra: {'defaultValue': 'https://old.example.com'},
    );
    var rebuildCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                InteractiveInputWidget(
                  item: item,
                  onSubmit: (_) {},
                ),
                ElevatedButton(
                  onPressed: () => setState(() => rebuildCount++),
                  child: Text('rebuild_$rebuildCount'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'https://new');
    await tester.pump();

    await tester.tap(find.text('rebuild_0'));
    await tester.pump();

    final tf = tester.widget<TextField>(field);
    expect(tf.controller?.text, 'https://new');
  });

  testWidgets('DslFormInput 删除并继续输入时不回填旧值，显式外部清空才同步', (tester) async {
    String formVal = 'hello';
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return DslFormInput(
                field: 'kw',
                label: '关键词',
                placeholder: '请输入',
                initialValue: formVal,
                onFormChanged: (_, v) {
                  setState(() => formVal = v.toString());
                },
              );
            },
          ),
        ),
      ),
    );

    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, 'he');
    await tester.pump();
    // 模拟外部滞后帧尝试传回旧值，聚焦输入期间不得覆盖用户当前文本
    hostSetState(() => formVal = 'hello');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, 'he');
  });
}
