import 'dart:convert';
import 'package:deepcloud_mobile/presentation/dsl/dsl_studio_preview_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DslStudioPreviewPage renders error card cleanly for invalid JSON without saving', (tester) async {
    var saved = false;
    await tester.pumpWidget(
      MaterialApp(
        home: DslStudioPreviewPage(
          title: 'Broken',
          initialJson: '{ bad json',
          onSavePackage: (_) async => saved = true,
        ),
      ),
    );
    await tester.pump();
    // Switch to preview tab on default 800x600 test viewport.
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('暂无法渲染预览'), findsOneWidget);

    await tester.tap(find.text('保存安装'));
    await tester.pump();
    expect(saved, isFalse);
  });

  testWidgets('DslStudioPreviewPage invokes onSavePackage only on explicit Save tap', (tester) async {
    Map<String, dynamic>? savedPayload;
    final initial = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'dslContract': 'v3',
      'app': {'id': 'save-demo', 'name': 'Save Demo', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'root': {
            'type': 'Page',
            'children': [
              {'type': 'Text', 'props': {'text': 'Hello'}},
            ],
          },
        },
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        home: DslStudioPreviewPage(
          title: 'Save Demo',
          initialJson: initial,
          onSavePackage: (json) async => savedPayload = json,
        ),
      ),
    );
    await tester.pump();
    expect(savedPayload, isNull);

    await tester.tap(find.text('保存安装'));
    await tester.pump();
    expect(savedPayload, isNotNull);
    expect(savedPayload!['app']['id'], 'save-demo');
  });
}
