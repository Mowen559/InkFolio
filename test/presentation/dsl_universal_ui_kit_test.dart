import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/dsl_kit_data_feedback.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/dsl_kit_form_controls.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/dsl_kit_gallery_page.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/dsl_kit_nav_layout.dart';
import 'package:deepcloud_mobile/presentation/dsl/kit/dsl_kit_shadcn_controls.dart';
import 'package:skeletonizer/skeletonizer.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.dark}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness, useMaterial3: true),
    home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child))),
  );
}

void main() {
  testWidgets('Radio 与 Checkbox 交互回调正常', (tester) async {
    String? radioVal;
    List<String>? checkVals;
    await tester.pumpWidget(_wrap(Column(children: [
      DslKitRadioGroup(
        options: const [(value: 'a', label: '选项A', desc: ''), (value: 'b', label: '选项B', desc: '')],
        value: 'a',
        variant: 'card',
        onChanged: (v, _) => radioVal = v,
      ),
      DslKitCheckboxGroup(
        options: const [(value: 'x', label: '多选X', desc: ''), (value: 'y', label: '多选Y', desc: '')],
        values: const ['x'],
        variant: 'chip',
        onChanged: (vals, _) => checkVals = vals,
      ),
    ])));

    await tester.tap(find.text('选项B'));
    await tester.pump();
    expect(radioVal, 'b');

    await tester.tap(find.text('多选Y'));
    await tester.pump();
    expect(checkVals, ['x', 'y']);
  });

  testWidgets('InputNumber 钳制边界与 Rate 评分回调正常', (tester) async {
    num? nextNum;
    double? nextRate;
    await tester.pumpWidget(_wrap(Column(children: [
      DslKitInputNumber(value: 2, min: 1, max: 3, onChanged: (v) => nextNum = v),
      DslKitRate(value: 3, onChanged: (v) => nextRate = v),
    ])));

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pump();
    expect(nextNum, 3);

    await tester.tap(find.byIcon(Icons.star_outline_rounded).last);
    await tester.pump();
    expect(nextRate, 5.0);
  });

  testWidgets('Collapse 展开收起与 Breadcrumb/Alert/Empty/Avatar/Steps 正常渲染', (tester) async {
    String? crumb;
    await tester.pumpWidget(_wrap(Column(children: [
      const DslKitAlert(title: '提示标题', description: '详情文案', tone: 'warning', closable: true),
      const DslKitAvatar(name: 'Deep', online: true),
      DslKitBreadcrumb(
        items: const [(label: '首页', value: 'home'), (label: '当前', value: 'cur')],
        onTap: (v, _) => crumb = v,
      ),
      const DslKitDivider(label: '分割'),
      const DslKitSteps(steps: [(title: '第一步', desc: ''), (title: '第二步', desc: '')], activeIndex: 1),
      const DslKitCollapse(title: '更多内容', child: Text('内部文案')),
      const DslKitEmpty(title: '无内容'),
    ])));

    await tester.tap(find.text('首页'));
    await tester.pump();
    expect(crumb, 'home');

    await tester.tap(find.text('更多内容'));
    await tester.pumpAndSettle();
    expect(find.text('内部文案'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(find.text('提示标题'), findsNothing);
  });

  testWidgets('DslKitGalleryPage 可完整渲染12分类、切换真实皮肤与独立开源对照页签', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: DslKitGalleryPage()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Flutter 通用 DSL 组件库'), findsOneWidget);
    expect(find.text('展示与媒体 · 海报'), findsOneWidget);
    expect(find.text('水墨丹青'), findsOneWidget);

    await tester.tap(find.text('水墨丹青'));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('开源对照'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('已装包开源组件库 · 原厂实时渲染'), findsOneWidget);

    await tester.tap(find.text('forui'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('forui · 原生组件实渲染'), findsOneWidget);

    await tester.tap(find.text('fluent_ui'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('fluent_ui · Windows 11 原生风'), findsOneWidget);

    await tester.tap(find.text('macos_ui'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('macOS / Cupertino 原生风'), findsOneWidget);
  });

  testWidgets('shadcn_ui 高阶控件 DatePicker/Tooltip/Popover/Dialog 与 Skeletonizer 自动骨架', (tester) async {
    await tester.pumpWidget(_wrap(Column(children: [
      DslKitDatePicker(placeholder: '请选择日期', onChanged: (_) {}),
      const DslKitTooltip(message: '提示说明', child: Text('悬停目标')),
      const DslKitPopover(triggerLabel: '弹出浮层', title: '浮层标题', content: Text('浮层内容')),
      const DslKitDialogTrigger(triggerLabel: '弹出框', title: '对话框标题', description: '内容描述'),
      const Skeletonizer(enabled: true, child: Text('加载中真实排版')),
    ])));

    expect(find.text('请选择日期'), findsOneWidget);
    expect(find.text('悬停目标'), findsOneWidget);

    await tester.tap(find.text('弹出浮层'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('浮层标题'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('弹出框'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('对话框标题'), findsOneWidget);
  });
}
