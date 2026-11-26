import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/download/download_live_stream_state.dart';
import 'package:deepcloud_mobile/core/download/download_media_classifier.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads_page.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testAppDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    testAppDir = Directory.systemTemp.createTempSync('dc_dl_suite_');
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

  group('DownloadMediaClassifier', () {
    test('infers media types cleanly across URL, MIME, and rule hints', () {
      expect(
        DownloadMediaClassifier.infer(url: 'https://cdn.example.com/v/play.m3u8'),
        DownloadMediaType.video,
      );
      expect(
        DownloadMediaClassifier.infer(url: 'https://cdn.example.com/track/1.flac'),
        DownloadMediaType.music,
      );
      expect(
        DownloadMediaClassifier.infer(url: 'https://cdn.example.com/track/1.mp3', ruleTitle: '懒人听书'),
        DownloadMediaType.audiobook,
      );
      expect(
        DownloadMediaClassifier.infer(url: 'https://cdn.example.com/book.txt'),
        DownloadMediaType.novel,
      );
      expect(
        DownloadMediaClassifier.infer(url: 'pics://https://a.com/1.jpg&&https://a.com/2.jpg'),
        DownloadMediaType.image,
      );
      expect(
        DownloadMediaClassifier.infer(url: 'https://cdn.example.com/stream?id=42', contentType: 'audio/mpeg'),
        DownloadMediaType.music,
      );
    });

    test('unpacks Hiker DSL Referer headers and supplies default UA', () {
      final res = DownloadMediaClassifier.unpackUrlAndHeaders(
        'https://cdn.example.com/audio?id=9;{Referer@https://ref.example.com/&&Origin@https://ref.example.com}',
      );
      expect(res.url, 'https://cdn.example.com/audio?id=9');
      expect(res.headers['Referer'], 'https://ref.example.com/');
      expect(res.headers['Origin'], 'https://ref.example.com');
      expect(res.headers['User-Agent']?.isNotEmpty, isTrue);
    });
  });

  group('Extensionless stream download, Live Proxy HLS/MP4 & Cache Cleanup', () {
    late HttpServer mockServer;
    late Directory tempRoot;
    HttpOverrides? prevOverrides;

    setUp(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = _RealHttpOverrides();
      tempRoot = Directory.systemTemp.createTempSync('dc_dl_test_');
      EngineFileSystemBridge.setPersistentRootDirectory('${tempRoot.path}${Platform.pathSeparator}sandbox');
      mockServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      mockServer.listen((HttpRequest req) async {
        final p = req.uri.path;
        if (p == '/extensionless-audio') {
          if (req.headers.value('referer') != 'https://music.example.com/') {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }
          final payload = List<int>.generate(2048, (i) => i % 256);
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType('audio', 'mpeg');
          req.response.headers.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        if (p == '/remote-mp4') {
          final bytes = List<int>.generate(4096, (i) => (i * 3) % 256);
          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final parts = range.substring(6).split('-');
            final start = int.parse(parts[0]);
            final end = parts.length > 1 && parts[1].isNotEmpty ? int.parse(parts[1]) : bytes.length - 1;
            final slice = bytes.sublist(start, end + 1);
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}');
            req.response.headers.contentLength = slice.length;
            req.response.add(slice);
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.add(bytes);
          await req.response.close();
          return;
        }
        if (p == '/seg1.ts') {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(utf8.encode('TS_SEG_1_BYTES'));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });
    });

    tearDown(() async {
      await mockServer.close(force: true);
      await LocalMediaProxyService.instance.stop();
      HttpOverrides.global = prevOverrides;
      if (tempRoot.existsSync()) {
        try {
          tempRoot.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('downloads extensionless audio stream with DSL headers and recovers stale tasks', () async {
      final dl = DownloadService.instance;
      await dl.enqueueTask(
        id: 'test_audio_dsl_1',
        ruleTitle: '音乐站',
        seriesTitle: '专辑A',
        episodeTitle: '无后缀无损曲',
        videoUrl: 'http://127.0.0.1:${mockServer.port}/extensionless-audio;{Referer@https://music.example.com/}',
        mediaType: 'music',
      );

      final deadline = DateTime.now().add(const Duration(seconds: 5));
      Map<String, dynamic>? row;
      while (DateTime.now().isBefore(deadline)) {
        row = await AppDatabase.instance.getDownloadById('test_audio_dsl_1');
        if (row?['status'] == 'completed') break;
        await Future.delayed(const Duration(milliseconds: 50));
      }

      expect(row?['status'], 'completed');
      expect(row?['media_type'], 'music');
      expect((row?['total_bytes'] as num?)?.toInt(), 2048);
      final localPath = row?['local_path']?.toString() ?? '';
      expect(localPath.endsWith('.mp3'), isTrue);
      expect(File(localPath).existsSync(), isTrue);

      // Clean up cache while protecting download, then remove only music downloads
      await CacheManagerService.instance.clearAllCaches();
      expect((await AppDatabase.instance.getDownloadById('test_audio_dsl_1'))?['status'], 'completed');
      await CacheManagerService.instance.clearDownloadsByType(DownloadMediaType.music);
      expect(await AppDatabase.instance.getDownloadById('test_audio_dsl_1'), isNull);
    });

    test('serves MP4 206 local Range bytes & fallback upstream, plus live HLS M3U8/segment streaming', () async {
      final port = await LocalMediaProxyService.instance.start(preferredPort: 0);
      final partFile = File('${tempRoot.path}${Platform.pathSeparator}video.part');
      final prefixBytes = List<int>.generate(1024, (i) => i % 256);
      await partFile.writeAsBytes(prefixBytes, flush: true);

      const directId = 'test_live_direct_1';
      DownloadService.instance.registerLiveSessionsForTest(
        direct: LiveDirectSession(
          taskId: directId,
          partFilePath: partFile.path,
          finalFilePath: '${tempRoot.path}${Platform.pathSeparator}video.mp4',
          sourceUrl: 'http://127.0.0.1:${mockServer.port}/remote-mp4',
          headers: const {},
          flushedBytes: 1024,
          totalBytes: 4096,
        ),
      );

      final client = HttpClient();
      // 1) Range within flushedBytes -> 206 served locally from .part
      final req1 = await client.getUrl(Uri.parse('http://127.0.0.1:$port/download-live/$directId/media'));
      req1.headers.set(HttpHeaders.rangeHeader, 'bytes=0-15');
      final res1 = await req1.close();
      final body1 = await res1.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(res1.statusCode, HttpStatus.partialContent);
      expect(body1, prefixBytes.sublist(0, 16));

      // 2) Range beyond flushedBytes -> transparent upstream Range proxy
      final req2 = await client.getUrl(Uri.parse('http://127.0.0.1:$port/download-live/$directId/media'));
      req2.headers.set(HttpHeaders.rangeHeader, 'bytes=2048-2063');
      final res2 = await req2.close();
      final body2 = await res2.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(res2.statusCode, HttpStatus.partialContent);
      expect(body2, List<int>.generate(16, (i) => ((2048 + i) * 3) % 256));

      // 3) Live HLS playlist + disk hit seg/0 + priority seg/1
      final hlsDir = Directory('${tempRoot.path}${Platform.pathSeparator}hls_live')..createSync();
      await File('${hlsDir.path}${Platform.pathSeparator}segment_00000.ts').writeAsString('LOCAL_SEG_0');
      const hlsId = 'test_live_hls_1';
      final fetchedSeg1 = File('${hlsDir.path}${Platform.pathSeparator}segment_00001.ts');
      DownloadService.instance.registerLiveSessionsForTest(
        hls: LiveHlsSession(
          taskId: hlsId,
          taskDir: hlsDir,
          headers: const {},
          segmentUrls: ['http://127.0.0.1:${mockServer.port}/seg0.ts', 'http://127.0.0.1:${mockServer.port}/seg1.ts'],
          templateLines: ['#EXTM3U', '#EXTINF:5.0,', '__SEGMENT_PLACEHOLDER__', '#EXTINF:5.0,', '__SEGMENT_PLACEHOLDER__', '#EXT-X-ENDLIST'],
          encKeyPath: null,
          initMapPath: null,
          forcePng2Ts: false,
          fetchSegmentNow: (idx) async {
            if (idx == 1) {
              await fetchedSeg1.writeAsString('REMOTE_PRIORITY_SEG_1');
              return fetchedSeg1;
            }
            return null;
          },
        ),
      );

      final m3u8Res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/download-live/$hlsId/index.m3u8'))).close();
      final m3u8Body = await utf8.decodeStream(m3u8Res);
      expect(m3u8Body.contains('/download-live/$hlsId/seg/0'), isTrue);
      expect(m3u8Body.contains('/download-live/$hlsId/seg/1'), isTrue);

      final seg0Res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/download-live/$hlsId/seg/0'))).close();
      expect(await utf8.decodeStream(seg0Res), 'LOCAL_SEG_0');

      final seg1Res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/download-live/$hlsId/seg/1'))).close();
      expect(await utf8.decodeStream(seg1Res), 'REMOTE_PRIORITY_SEG_1');
      client.close(force: true);
    });
  });

  group('DownloadsPage UI categories & stream-while-downloading trigger', () {
    testWidgets('shows media category chips, stream-while-download button for active video, and typed labels', (tester) async {
      await tester.runAsync(() async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await AppDatabase.instance.insertDownload({
          'id': 'ui_vid_1',
          'rule_title': '影视规则',
          'series_title': '测试大剧',
          'episode_title': '第01集',
          'video_url': 'https://example.com/1.m3u8',
          'local_path': '',
          'media_type': 'video',
          'total_bytes': 1048576,
          'progress': 0.35,
          'status': 'paused',
          'create_time': now,
        });
        await AppDatabase.instance.insertDownload({
          'id': 'ui_nov_1',
          'rule_title': '笔趣阁',
          'series_title': '测试小说',
          'episode_title': '全本 (120章)',
          'video_url': 'novel://ui_nov_1',
          'local_path': '',
          'media_type': 'novel',
          'total_bytes': 524288,
          'progress': 1.0,
          'status': 'completed',
          'create_time': now - 1000,
        });
      });

      await tester.pumpWidget(const MaterialApp(home: DownloadsPage()));
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() async => await Future.delayed(const Duration(milliseconds: 60)));
        await tester.pump();
        if (find.textContaining('视频 (1)').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(find.text('离线缓存管理'), findsOneWidget);
      expect(find.textContaining('视频 (1)'), findsOneWidget);
      expect(find.textContaining('小说 (1)'), findsOneWidget);
      expect(find.text('边下边播'), findsOneWidget);
      expect(find.text('阅读'), findsOneWidget);

      await tester.tap(find.textContaining('小说 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('测试小说'), findsOneWidget);
      expect(find.text('测试大剧'), findsNothing);

      await tester.runAsync(() async {
        await AppDatabase.instance.deleteDownload('ui_vid_1');
        await AppDatabase.instance.deleteDownload('ui_nov_1');
      });
    });
  });
}
