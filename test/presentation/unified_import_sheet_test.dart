import 'dart:io';
import 'package:deepcloud_mobile/core/import/unified_import_models.dart';
import 'package:deepcloud_mobile/core/import/unified_url_probe.dart';
import 'package:deepcloud_mobile/presentation/components/unified_import_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('UnifiedImportSheet auto-detects high-confidence TVBox JSON without override menu', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: UnifiedImportSheet()),
      ),
    );

    await tester.enterText(
      find.byType(TextField),
      '{"spider":"./a.jar","sites":[{"key":"k1","name":"测试"}]}',
    );
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('已识别 · TVBox 配置'), findsOneWidget);
    expect(find.textContaining('1 个站点'), findsOneWidget);
    expect(find.text('改名 / 分组'), findsOneWidget);
    expect(find.text('确认导入'), findsOneWidget);

    await tester.tap(find.text('改名 / 分组'));
    await tester.pump();
    expect(find.text('备注名称（选填）'), findsOneWidget);
    expect(find.text('所属分组（选填）'), findsOneWidget);
  });

  tearDown(() {
    UnifiedUrlProbe.debugProbeOverride = null;
  });

  testWidgets('UnifiedImportSheet shows override selector for generic URL and backup confirmation warning', (tester) async {
    UnifiedUrlProbe.debugProbeOverride = (_) async => null;
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: UnifiedImportSheet()),
      ),
    );

    await tester.enterText(find.byType(TextField), 'https://example.com/unknown');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();

    expect(find.text('猜测 · 外部链接'), findsOneWidget);
    expect(find.text('切换类型'), findsOneWidget);

    await tester.tap(find.text('切换类型'));
    await tester.pump();
    expect(find.text('弹幕接口 / 规则'), findsOneWidget);
    await tester.tap(find.text('弹幕接口 / 规则'));
    await tester.pump();
    expect(find.text('猜测 · 弹幕接口 / 规则'), findsOneWidget);
  });

  testWidgets('UnifiedImportSheet upgrades generic URL when async probe identifies TVBox', (tester) async {
    UnifiedUrlProbe.debugProbeOverride = (url) async => UnifiedImportPlan(
          kind: UnifiedImportKind.tvboxConfig,
          confidence: ImportConfidence.high,
          title: 'sub.example.com',
          summary: 'TVBox 配置（3 个站点）（已自动解密识别）',
          rawText: url,
        );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: UnifiedImportSheet()),
      ),
    );

    await tester.enterText(find.byType(TextField), 'https://sub.example.com/pic');
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();

    expect(find.text('已识别 · TVBox 配置'), findsOneWidget);
    expect(find.textContaining('已自动解密识别'), findsOneWidget);
  });

  testWidgets('UnifiedImportSheet inspects initialFilePaths passed from drag-and-drop', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('dc_import_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final pyFile = File('${tmp.path}/demo_spider.py')..writeAsStringSync('# demo');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UnifiedImportSheet(initialFilePaths: [pyFile.path])),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已识别 · Python 源'), findsOneWidget);
    expect(find.text('demo_spider.py'), findsOneWidget);
  });
}
