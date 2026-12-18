import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory appDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    appDir = Directory.systemTemp.createTempSync('dc_embedded_downloads_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        final dir =
            Directory('${appDir.path}${Platform.pathSeparator}${call.method}')
              ..createSync(recursive: true);
        return dir.path;
      },
    );
    final testDb =
        await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    await testDb.execute('''
        CREATE TABLE hk_downloads (
          id TEXT PRIMARY KEY,
          rule_title TEXT,
          series_title TEXT,
          episode_title TEXT,
          video_url TEXT,
          local_path TEXT,
          media_type TEXT DEFAULT 'video',
          total_bytes INTEGER DEFAULT 0,
          headers_json TEXT DEFAULT '',
          error_message TEXT DEFAULT '',
          meta_json TEXT DEFAULT '',
          progress REAL DEFAULT 0,
          status TEXT DEFAULT 'pending',
          create_time INTEGER
        )
      ''');
    AppDatabase.instance.setDatabaseForTesting(testDb);
  });

  tearDownAll(() async {
    await AppDatabase.invalidateAndResetDatabase();
    if (appDir.existsSync()) appDir.deleteSync(recursive: true);
  });

  testWidgets('210dp 嵌入缓存页工具栏与任务卡片无挤压且操作可访问', (tester) async {
    addTearDown(() async {
      await AppDatabase.instance.deleteDownload('narrow_embedded_video');
    });
    tester.view.physicalSize = const Size(210, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      await AppDatabase.instance.insertDownload({
        'id': 'narrow_embedded_video',
        'rule_title': '测试规则',
        'series_title': '窄屏测试剧',
        'episode_title': '第01集',
        'video_url': 'https://example.com/narrow.m3u8',
        'local_path': '',
        'media_type': 'video',
        'total_bytes': 1024 * 1024,
        'progress': 0.4,
        'status': 'paused',
        'create_time': DateTime.now().millisecondsSinceEpoch,
      });
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 210, child: DownloadsPage(embedded: true)),
        ),
      ),
    );
    for (int i = 0; i < 10; i++) {
      await tester.runAsync(
          () async => await Future.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
      if (find.text('窄屏测试剧').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('下载管理与并发设置'), findsOneWidget);
    expect(find.byTooltip('当前：M3U8 合并为原视频（点击切为保留 M3U8）'), findsOneWidget);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('倒序排序'), findsOneWidget);
    expect(find.text('切换为平铺列表'), findsOneWidget);
    expect(find.text('清理已完成'), findsOneWidget);

    await tester.tap(find.text('切换为平铺列表'));
    await tester.pumpAndSettle();
    expect(find.text('窄屏测试剧'), findsOneWidget);
    expect(find.text('第01集'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
