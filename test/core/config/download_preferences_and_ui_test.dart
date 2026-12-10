import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/download_preferences.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/download/download_hls_merger.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/presentation/pages/settings/download_settings_sheet.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testAppDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    testAppDir = Directory.systemTemp.createTempSync('dc_dl_prefs_suite_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async {
        final dir = Directory('${testAppDir.path}${Platform.pathSeparator}${call.method}')
          ..createSync(recursive: true);
        return dir.path;
      },
    );
  });

  tearDownAll(() async {
    DownloadPreferences.debugReaderOverride = null;
    DownloadPreferences.debugWriterOverride = null;
    DownloadHlsMerger.debugConfigDirOverride = null;
    await AppDatabase.invalidateAndResetDatabase();
    if (testAppDir.existsSync()) {
      try {
        testAppDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('DownloadPreferences clamps limits (1..5 tasks, 1..8 threads) and persists', () async {
    final store = <String, String>{};
    DownloadPreferences.debugReaderOverride = (k) async => store[k];
    DownloadPreferences.debugWriterOverride = (k, v) async => store[k] = v;
    DownloadPreferences.instance.resetForTest();

    await DownloadPreferences.instance.setMaxConcurrentTasks(99);
    expect(DownloadPreferences.instance.maxConcurrentTasks, 5);
    await DownloadPreferences.instance.setMaxConcurrentTasks(0);
    expect(DownloadPreferences.instance.maxConcurrentTasks, 1);

    await DownloadPreferences.instance.setHlsSegmentThreads(99);
    expect(DownloadPreferences.instance.hlsSegmentThreads, 8);
    await DownloadPreferences.instance.setHlsSegmentThreads(-2);
    expect(DownloadPreferences.instance.hlsSegmentThreads, 1);

    await DownloadPreferences.instance.setMaxConcurrentTasks(4);
    await DownloadPreferences.instance.setHlsSegmentThreads(6);
    DownloadPreferences.instance.resetForTest();
    await DownloadPreferences.instance.load(force: true);
    expect(DownloadPreferences.instance.maxConcurrentTasks, 4);
    expect(DownloadPreferences.instance.hlsSegmentThreads, 6);

    await DownloadPreferences.instance.resetToDefaults();
    expect(DownloadPreferences.instance.maxConcurrentTasks, 2);
    expect(DownloadPreferences.instance.hlsSegmentThreads, 3);
  });

  test('Raising DownloadPreferences.maxConcurrentTasks immediately pumps queued tasks', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = _RealHttpOverrides();
    final gates = <String, Completer<void>>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final gate = gates.putIfAbsent(req.uri.path, () => Completer<void>());
      await gate.future;
      final payload = List<int>.filled(256, 3);
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('video', 'mp4');
      req.response.headers.contentLength = payload.length;
      req.response.add(payload);
      await req.response.close();
    });

    final store = <String, String>{};
    DownloadPreferences.debugReaderOverride = (k) async => store[k];
    DownloadPreferences.debugWriterOverride = (k, v) async => store[k] = v;
    DownloadPreferences.instance.resetForTest();
    await DownloadPreferences.instance.setMaxConcurrentTasks(1);
    final dl = DownloadService.instance;
    dl.clearMaxConcurrentTasksOverride();

    try {
      await dl.enqueueTask(
        id: 'dyn_1',
        ruleTitle: 'r',
        seriesTitle: 's',
        episodeTitle: '1',
        videoUrl: 'http://127.0.0.1:${server.port}/d1.mp4',
      );
      await dl.enqueueTask(
        id: 'dyn_2',
        ruleTitle: 'r',
        seriesTitle: 's',
        episodeTitle: '2',
        videoUrl: 'http://127.0.0.1:${server.port}/d2.mp4',
      );

      final w1 = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(w1) && !gates.containsKey('/d1.mp4')) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(gates.containsKey('/d2.mp4'), isFalse);

      // Raising concurrency limit from 1 -> 2 should immediately start d2
      await DownloadPreferences.instance.setMaxConcurrentTasks(2);
      final w2 = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(w2) && !gates.containsKey('/d2.mp4')) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(gates.containsKey('/d2.mp4'), isTrue);

      gates['/d1.mp4']?.complete();
      gates['/d2.mp4']?.complete();
      final doneDeadline = DateTime.now().add(const Duration(seconds: 4));
      while (DateTime.now().isBefore(doneDeadline)) {
        final r1 = await AppDatabase.instance.getDownloadById('dyn_1');
        final r2 = await AppDatabase.instance.getDownloadById('dyn_2');
        if (r1?['status'] == 'completed' && r2?['status'] == 'completed') break;
        await Future.delayed(const Duration(milliseconds: 30));
      }
      await dl.deleteTask('dyn_1');
      await dl.deleteTask('dyn_2');
    } finally {
      for (final g in gates.values) {
        if (!g.isCompleted) g.complete();
      }
      await DownloadPreferences.instance.resetToDefaults();
      await server.close(force: true);
      HttpOverrides.global = prevOverrides;
    }
  });

  testWidgets('DownloadSettingsSheet updates task limit, thread count, and resets defaults', (tester) async {
    final store = <String, String>{};
    DownloadPreferences.debugReaderOverride = (k) async => store[k];
    DownloadPreferences.debugWriterOverride = (k, v) async => store[k] = v;
    final tmpCfg = Directory.systemTemp.createTempSync('dl_sheet_cfg_');
    DownloadHlsMerger.debugConfigDirOverride = tmpCfg.path;
    DownloadPreferences.instance.resetForTest();
    await DownloadPreferences.instance.load(force: true);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: DownloadSettingsSheet()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('下载管理与并发控制'), findsOneWidget);
    expect(find.text('2 个任务'), findsOneWidget);
    expect(find.text('3 线程'), findsOneWidget);

    await tester.tap(find.text('4个'));
    await tester.pumpAndSettle();
    expect(DownloadPreferences.instance.maxConcurrentTasks, 4);
    expect(find.text('4 个任务'), findsOneWidget);

    await tester.tap(find.text('6线程'));
    await tester.pumpAndSettle();
    expect(DownloadPreferences.instance.hlsSegmentThreads, 6);
    expect(find.text('6 线程'), findsOneWidget);

    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(DownloadPreferences.instance.maxConcurrentTasks, 2);
    expect(DownloadPreferences.instance.hlsSegmentThreads, 3);

    if (tmpCfg.existsSync()) tmpCfg.deleteSync(recursive: true);
  });
}
