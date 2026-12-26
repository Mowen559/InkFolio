import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/util/image_gallery_saver.dart';
import 'package:deepcloud_mobile/presentation/pages/image_viewer_page.dart';

const _pngB64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  final images = <String>[
    'data:image/png;base64,$_pngB64',
    'data:image/png;base64,$_pngB64',
    'data:image/png;base64,$_pngB64',
  ];

  tearDown(() {
    ImageViewerPage.debugOriginalLoaderOverride = null;
    ImageViewerPage.debugSaverOverride = null;
  });

  testWidgets('图片查看页：序号/总数、左右滑动、原图→保存', (tester) async {
    final png = base64Decode(_pngB64);
    var loadCalls = 0;
    ImageViewerPage.debugOriginalLoaderOverride = (url) async {
      loadCalls++;
      return png;
    };
    Uint8List? savedBytes;
    ImageViewerPage.debugSaverOverride = (bytes, baseName) async {
      savedBytes = bytes;
      return const ImageSaveResult(ok: true, path: 'Pictures/InkFolio/test.png');
    };

    await tester.pumpWidget(MaterialApp(
      home: ImageViewerPage(images: images, initialIndex: 1, title: '测试图集'),
    ));
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('原图'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
    expect(find.byType(PageView), findsOneWidget);

    // 左滑到下一张
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('3/3'), findsOneWidget);

    // 滑回 index 1，点「原图」
    await tester.drag(find.byType(PageView), const Offset(600, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('2/3'), findsOneWidget);
    await tester.tap(find.text('原图'));
    await tester.pump();
    await tester.pump();
    expect(loadCalls, 1);
    expect(find.text('原图'), findsNothing);
    expect(find.text('保存'), findsOneWidget);

    // 点「保存」
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump();
    expect(savedBytes, isNotNull);
    expect(savedBytes!.length, png.length);
    expect(find.text('已保存'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
  });
}
