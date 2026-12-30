import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/interactive_input_widget.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_remote_input_host.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_app_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_scope.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

  Widget app(Widget child) => MaterialApp(
        builder: (context, child) => TvRemoteInputHost(child: child!),
        home: Scaffold(body: TvNavigationScope(child: child)),
      );

  testWidgets('OK reopens the dismissed TV keyboard without submitting', (tester) async {
    var submissions = 0;
    await tester.pumpWidget(app(InteractiveInputWidget(
      item: RuleItem(title: '搜索', url: 'hiker://empty'),
      onSubmit: (_) => submissions++,
    )));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isNotEmpty);
    expect(submissions, 0);
  });

  testWidgets('Back dismisses editing but preserves a directional focus target', (tester) async {
    await tester.pumpWidget(app(InteractiveInputWidget(
      item: RuleItem(title: '搜索', url: 'hiker://empty'),
      onSubmit: (_) {},
    )));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    final node = tester.widget<TextField>(find.byType(TextField)).focusNode!;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.log.any((call) => call.method == 'TextInput.hide'), isTrue);
  });

  testWidgets('hidden submit controls never receive right-arrow focus', (tester) async {
    final next = FocusNode(debugLabel: 'visible-next');
    addTearDown(next.dispose);
    await tester.pumpWidget(app(Row(children: [
      Expanded(
          child: InteractiveInputWidget(
        item: RuleItem(title: '验证码', url: 'hiker://empty', extra: {'titleVisible': false}),
        onSubmit: (_) {},
      )),
      TvFocusable(focusNode: next, onTap: () {}, child: const Text('下一项')),
    ])));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(next.hasPrimaryFocus, isTrue);
  });

  testWidgets('search capsule left arrow returns to the input', (tester) async {
    final controller = TextEditingController(text: '测试');
    final input = FocusNode();
    final action = FocusNode(
        onKeyEvent: (node, event) => SearchTopAppBar.handleActionKeyEvent(
              context: node.context!,
              node: node,
              event: event,
              searchFocusNode: input,
              onSubmit: () {},
            ));
    addTearDown(() {
      controller.dispose();
      input.dispose();
      action.dispose();
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            appBar: SearchTopAppBar(
      tapGroupId: 'test',
      controller: controller,
      focusNode: input,
      actionFocusNode: action,
      hintText: '搜索',
      currentScope: SearchScope.all(),
      onChanged: (_) {},
      onSubmitted: (_) {},
      onClear: () {},
      onSearchPressed: () {},
      onScopeTap: () {},
    ))));
    action.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(input.hasPrimaryFocus, isTrue);
  });

  testWidgets('gamepad confirm activates TvFocusable exactly once', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(TvFocusable(autoFocus: true, onTap: () => taps++, child: const Text('按钮'))));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('IME connection closure recovers focus without reopening the keyboard', (tester) async {
    final input = FocusNode();
    final next = FocusNode();
    addTearDown(() {
      input.dispose();
      next.dispose();
    });
    await tester.pumpWidget(app(Column(children: [
      TextFormField(focusNode: input),
      TvFocusable(focusNode: next, onTap: () {}, child: const Text('下一项')),
    ])));
    await tester.tap(find.byType(TextFormField));
    await tester.pumpAndSettle();
    tester.testTextInput.log.clear();
    tester.testTextInput.closeConnection();
    await tester.pumpAndSettle();
    expect(input.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(next.hasPrimaryFocus, isTrue);
  });

  testWidgets('single-line input preserves caret movement and composition', (tester) async {
    final controller = TextEditingController(text: 'abcd');
    final input = FocusNode();
    final next = FocusNode();
    addTearDown(() {
      controller.dispose();
      input.dispose();
      next.dispose();
    });
    await tester.pumpWidget(app(Column(children: [
      TextField(controller: controller, focusNode: input),
      TvFocusable(focusNode: next, onTap: () {}, child: const Text('下一项')),
    ])));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(input.hasPrimaryFocus, isTrue);
    controller.value = const TextEditingValue(
        text: 'abcd', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(input.hasPrimaryFocus, isTrue);
  });

  testWidgets('visible IME retains arrows, then hidden IME allows spatial navigation', (tester) async {
    final next = FocusNode();
    addTearDown(next.dispose);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(app(Column(children: [
      InteractiveInputWidget(item: RuleItem(title: '搜索', url: 'hiker://empty'), onSubmit: (_) {}),
      TvFocusable(focusNode: next, onTap: () {}, child: const Text('下一项')),
    ])));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    final input = tester.widget<TextField>(find.byType(TextField)).focusNode!;
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(input.hasPrimaryFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(next.hasPrimaryFocus, isTrue);
  });

  testWidgets('IME done submits once and leaves a usable focus', (tester) async {
    final submissions = <String?>[];
    await tester.pumpWidget(app(InteractiveInputWidget(
      item: RuleItem(title: '搜索', url: 'hiker://empty'),
      onSubmit: (item) => submissions.add(item.input),
    )));
    await tester.enterText(find.byType(TextField), '  关键词  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(submissions, ['关键词']);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasPrimaryFocus, isTrue);
  });

  testWidgets('search scope has one independent focus stop and does not submit', (tester) async {
    final controller = TextEditingController();
    final input = FocusNode();
    final action = FocusNode();
    var searches = 0;
    var scopes = 0;
    addTearDown(() {
      controller.dispose();
      input.dispose();
      action.dispose();
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            appBar: SearchTopAppBar(
      tapGroupId: 'scope',
      controller: controller,
      focusNode: input,
      actionFocusNode: action,
      hintText: '搜索',
      currentScope: SearchScope.all(),
      onChanged: (_) {},
      onSubmitted: (_) {},
      onClear: () {},
      onSearchPressed: () => searches++,
      onScopeTap: () => scopes++,
    ))));
    action.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(action.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(scopes, 1);
    expect(searches, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(action.hasPrimaryFocus, isTrue);
  });

  testWidgets('TV dialog closes on second Back without stealing focus into the underlying route', (tester) async {
    final input = FocusNode();
    final confirm = FocusNode();
    addTearDown(() {
      input.dispose();
      confirm.dispose();
    });
    late BuildContext pageContext;
    await tester.pumpWidget(app(Builder(builder: (context) {
      pageContext = context;
      return TextField(focusNode: input);
    })));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    showDialog<void>(
        context: pageContext,
        builder: (_) => AlertDialog(
              content: TextFormField(autofocus: true),
              actions: [TvFocusable(focusNode: confirm, onTap: () {}, child: const Text('确认'))],
            ));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(input.hasPrimaryFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirm repeat does not activate a control twice', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(TvFocusable(autoFocus: true, onTap: () => taps++, child: const Text('按钮'))));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('phone mode keeps native keyboard behavior', (tester) async {
    DeviceProfile.overrideMode = FormFactorOverride.phone;
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(app(TextField(focusNode: node)));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isEmpty);
    tester.testTextInput.closeConnection();
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isFalse);
  });

  testWidgets('all TV confirm variants reopen a TextFormField and repeats are ignored', (tester) async {
    await tester.pumpWidget(app(TextFormField()));
    await tester.tap(find.byType(TextFormField));
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.gameButtonA
    ]) {
      tester.testTextInput.hide();
      tester.testTextInput.log.clear();
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show').length, 1);
    }
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.space, character: ' ');
    await tester.pump();
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isEmpty);
  });

  testWidgets('native IME dismissal does not require an extra Back to close a dialog', (tester) async {
    addTearDown(tester.view.resetViewInsets);
    late BuildContext pageContext;
    await tester.pumpWidget(app(Builder(builder: (context) {
      pageContext = context;
      return const Text('页面');
    })));
    showDialog<void>(context: pageContext, builder: (_) => AlertDialog(content: TextFormField(autofocus: true)));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('unmounting the host removes its global key handler', (tester) async {
    await tester.pumpWidget(app(TextFormField()));
    await tester.tap(find.byType(TextFormField));
    await tester.pumpAndSettle();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TextFormField())));
    await tester.tap(find.byType(TextFormField));
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom ancestor handlers cannot hijack a focused child', (tester) async {
    final childNode = FocusNode();
    var intercepted = 0;
    addTearDown(childNode.dispose);
    await tester.pumpWidget(app(TvFocusable(
      onTap: () {},
      onCustomKeyEvent: (_, __) {
        intercepted++;
        return KeyEventResult.handled;
      },
      child: TvFocusable(focusNode: childNode, onTap: () {}, child: const Text('子按钮')),
    )));
    childNode.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(intercepted, 0);
  });

  testWidgets('rule input right arrow reaches its visible submit action', (tester) async {
    final submissions = <String?>[];
    await tester.pumpWidget(app(InteractiveInputWidget(
      item: RuleItem(title: '搜索', url: 'hiker://empty'),
      onSubmit: (item) => submissions.add(item.input),
    )));
    await tester.enterText(find.byType(TextField), '关键词');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(submissions, ['关键词']);
  });

  testWidgets('directional arrival at TextField does not pop IME or swallow first Back', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(app(Builder(builder: (context) {
      pageContext = context;
      return const Text('页面');
    })));
    final topButton = FocusNode(debugLabel: 'top-button');
    final inputNode = FocusNode(debugLabel: 'dialog-input');
    addTearDown(() {
      topButton.dispose();
      inputNode.dispose();
    });
    showDialog<void>(
      context: pageContext,
      builder: (_) => AlertDialog(
        content: TvNavigationScope(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvFocusable(focusNode: topButton, autoFocus: true, onTap: () {}, child: const Text('顶部按钮')),
              TextField(focusNode: inputNode),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.testTextInput.log.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(inputNode.hasPrimaryFocus, isTrue);
    expect(tester.testTextInput.log.where((call) => call.method == 'TextInput.show'), isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
