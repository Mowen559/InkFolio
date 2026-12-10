import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/download/download_progress_dispatcher.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testAppDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    testAppDir = Directory.systemTemp.createTempSync('dc_sched_suite_');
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
    await AppDatabase.invalidateAndResetDatabase();
    if (testAppDir.existsSync()) {
      try {
        testAppDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('DownloadProgressDispatcher throttles notify and DB writes while tracking taskListVersion', () async {
    int notifyCount = 0;
    final persisted = <(String, double, int)>[];
    final dispatcher = DownloadProgressDispatcher(
      onNotify: () => notifyCount++,
      onPersistDb: (id, progress, bytes) async {
        persisted.add((id, progress, bytes));
      },
    );

    expect(dispatcher.taskListVersion, 0);
    dispatcher.bumpStructureAndNotify();
    expect(dispatcher.taskListVersion, 1);
    expect(notifyCount, 1);

    // Rapid 1% increments right after bumpStructureAndNotify() coalesce inside 250ms window
    for (int i = 1; i <= 10; i++) {
      dispatcher.recordProgress('t1', i * 0.01, i * 1024);
    }
    expect(notifyCount, 1, reason: 'Updates inside 250ms window are coalesced into trailing notify');
    expect(persisted.length, 2, reason: 'Only initial + >=5% delta should persist to DB');

    await Future.delayed(const Duration(milliseconds: 280));
    expect(notifyCount, 2, reason: 'Trailing coalesced notify fires after 250ms');
  });

  test('DownloadService enforces maxConcurrentTasks=2 queue and advances automatically', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = _RealHttpOverrides();
    final gates = <String, Completer<void>>{};
    int maxObservedInFlight = 0;
    int currentInFlight = 0;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final key = req.uri.path;
      currentInFlight++;
      if (currentInFlight > maxObservedInFlight) maxObservedInFlight = currentInFlight;
      final gate = gates.putIfAbsent(key, () => Completer<void>());
      await gate.future;
      currentInFlight--;
      final payload = List<int>.filled(1024, 7);
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('video', 'mp4');
      req.response.headers.contentLength = payload.length;
      req.response.add(payload);
      await req.response.close();
    });

    final dl = DownloadService.instance;
    dl.maxConcurrentTasks = 2;
    final ids = List.generate(4, (i) => 'sched_vid_$i');

    try {
      for (int i = 0; i < ids.length; i++) {
        await dl.enqueueTask(
          id: ids[i],
          ruleTitle: '测试规则',
          seriesTitle: '并发测试剧',
          episodeTitle: '第${i + 1}集',
          videoUrl: 'http://127.0.0.1:${server.port}/v$i.mp4',
        );
      }

      // Wait briefly for the first 2 slots to enter server handler
      final waitOpen = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(waitOpen) && gates.length < 2) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(dl.activeTaskCount, lessThanOrEqualTo(2));
      expect(maxObservedInFlight, lessThanOrEqualTo(2));
      expect(dl.pendingQueueCount, greaterThanOrEqualTo(2));

      // Release all gates sequentially and verify all 4 complete
      for (int i = 0; i < 4; i++) {
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (DateTime.now().isBefore(deadline) && !gates.containsKey('/v$i.mp4')) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
        gates['/v$i.mp4']?.complete();
      }

      final finishDeadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(finishDeadline)) {
        final rows = await Future.wait(ids.map(AppDatabase.instance.getDownloadById));
        if (rows.every((r) => r?['status'] == 'completed')) break;
        await Future.delayed(const Duration(milliseconds: 30));
      }

      for (final id in ids) {
        final row = await AppDatabase.instance.getDownloadById(id);
        expect(row?['status'], 'completed');
        await dl.deleteTask(id);
      }
      expect(maxObservedInFlight, lessThanOrEqualTo(2));
    } finally {
      for (final g in gates.values) {
        if (!g.isCompleted) g.complete();
      }
      dl.clearMaxConcurrentTasksOverride();
      await server.close(force: true);
      HttpOverrides.global = prevOverrides;
    }
  });

  test('DownloadService.startTask(prioritize: true) preempts full queue for live playback', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = _RealHttpOverrides();
    final gates = <String, Completer<void>>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final gate = gates.putIfAbsent(req.uri.path, () => Completer<void>());
      await gate.future;
      final payload = List<int>.filled(512, 9);
      req.response.statusCode = HttpStatus.ok;
      req.response.headers.contentType = ContentType('video', 'mp4');
      req.response.headers.contentLength = payload.length;
      req.response.add(payload);
      await req.response.close();
    });

    final dl = DownloadService.instance;
    dl.maxConcurrentTasks = 1;
    try {
      await dl.enqueueTask(
        id: 'prio_1',
        ruleTitle: 'r',
        seriesTitle: 's',
        episodeTitle: 'e1',
        videoUrl: 'http://127.0.0.1:${server.port}/p1.mp4',
      );
      await dl.enqueueTask(
        id: 'prio_2',
        ruleTitle: 'r',
        seriesTitle: 's',
        episodeTitle: 'e2',
        videoUrl: 'http://127.0.0.1:${server.port}/p2.mp4',
      );
      final waitP1 = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(waitP1) && !gates.containsKey('/p1.mp4')) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(gates.containsKey('/p2.mp4'), isFalse);

      await dl.startTask('prio_2', prioritize: true);
      final waitP2 = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(waitP2) && !gates.containsKey('/p2.mp4')) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(gates.containsKey('/p2.mp4'), isTrue, reason: 'Prioritized live playback task must start immediately');

      gates['/p1.mp4']?.complete();
      gates['/p2.mp4']?.complete();
      final doneDeadline = DateTime.now().add(const Duration(seconds: 4));
      while (DateTime.now().isBefore(doneDeadline)) {
        final r1 = await AppDatabase.instance.getDownloadById('prio_1');
        final r2 = await AppDatabase.instance.getDownloadById('prio_2');
        if (r1?['status'] == 'completed' && r2?['status'] == 'completed') break;
        await Future.delayed(const Duration(milliseconds: 30));
      }
      await dl.deleteTask('prio_1');
      await dl.deleteTask('prio_2');
    } finally {
      for (final g in gates.values) {
        if (!g.isCompleted) g.complete();
      }
      dl.clearMaxConcurrentTasksOverride();
      await server.close(force: true);
      HttpOverrides.global = prevOverrides;
    }
  });

  test('buildDeepCloudStreamingProperties skips remote reconnect and large readahead for local files', () {
    final localProps = buildDeepCloudStreamingProperties(isMobile: true, isLocalFile: true);
    expect(localProps['cache'], 'auto');
    expect(localProps.containsKey('demuxer-lavf-o'), isFalse);
    expect(localProps.containsKey('stream-lavf-o'), isFalse);
    expect(localProps.containsKey('demuxer-max-bytes'), isFalse);
    expect(localProps.containsKey('hwdec'), isTrue);
  });
}
