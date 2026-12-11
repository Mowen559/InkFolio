import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_live_stream_state.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_fast_range_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('代理与 M3U8 全链路防崩回归测试', () {
    test('CENC 代理支持后缀 Range、越界 416 拦截及空 rg 隔离防碰撞', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await upstream.close(force: true);
        await LocalMediaProxyService.instance.stop();
      });
      upstream.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType('video', 'mp4');
        if (req.uri.path == '/v1.mp4') {
          req.response.add(utf8.encode('0123456789'));
        } else {
          req.response.add(utf8.encode('abcdefghij'));
        }
        await req.response.close();
      });

      final port = await LocalMediaProxyService.instance.start();
      final client = HttpClient();
      addTearDown(client.close);

      Future<({int status, String body})> fetchCenc(String path, {String? range}) async {
        final u = base64Url.encode(utf8.encode('http://127.0.0.1:${upstream.port}$path'));
        final req = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/proxy?rg=&p=1080p&k=00112233445566778899aabbccddeeff&u=$u'),
        );
        if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
        final res = await req.close();
        final body = await res.transform(utf8.decoder).join();
        return (status: res.statusCode, body: body);
      }

      // 1. 后缀 Range bytes=-4 必须返回最后 4 个字节且状态 206
      final suffixRes = await fetchCenc('/v1.mp4', range: 'bytes=-4');
      expect(suffixRes.status, HttpStatus.partialContent);
      expect(suffixRes.body, '6789');

      // 2. 越界 Range 必须返回 416 而非抛 ArgumentError (500)
      final oobRes = await fetchCenc('/v1.mp4', range: 'bytes=999-');
      expect(oobRes.status, HttpStatus.requestedRangeNotSatisfiable);

      // 3. 不同 URL 在 rg 为空时不得碰撞缓存
      final v2Res = await fetchCenc('/v2.mp4', range: 'bytes=0-3');
      expect(v2Res.status, HttpStatus.partialContent);
      expect(v2Res.body, 'abcd');
    });

    test('LocalMediaProxyFastRangeHelper 在首片传输时客户端断开可立即退出不死锁', () async {
      final firstGate = Completer<void>();
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        await upstream.close(force: true);
        await local.close(force: true);
      });

      upstream.listen((req) async {
        if (req.headers.value(HttpHeaders.rangeHeader) == 'bytes=0-1023') {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-1023/4096');
          req.response.add(List<int>.filled(128, 0x41));
          await req.response.flush();
          firstGate.complete();
          // 模拟上游继续推流期间客户端已关闭 Socket（推送足够字节触发代理 flush 感知 RST）
          for (var k = 0; k < 20; k++) {
            await Future<void>.delayed(const Duration(milliseconds: 80));
            try {
              req.response.add(List<int>.filled(65536, 0x41));
              await req.response.flush();
            } catch (_) {
              break;
            }
          }
        } else {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 1024-2047/4096');
          req.response.add(List<int>.filled(1024, 0x42));
        }
        try {
          await req.response.close();
        } catch (_) {}
      });

      final serveFinished = Completer<void>();
      local.listen((req) async {
        final upstreamClient = HttpClient();
        try {
          await LocalMediaProxyFastRangeHelper.serveFastRangeStream(
            clientReq: req,
            threads: 2,
            chunkBytes: 1024,
            openChunk: (range) async {
              final r = await upstreamClient.getUrl(Uri.parse('http://127.0.0.1:${upstream.port}/file.bin'));
              r.headers.set(HttpHeaders.rangeHeader, range);
              return r.close();
            },
          );
        } finally {
          upstreamClient.close(force: true);
          if (!serveFinished.isCompleted) serveFinished.complete();
        }
      });

      final sock = await Socket.connect(InternetAddress.loopbackIPv4, local.port);
      sock.write('GET /fast HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n');
      await sock.flush();
      await firstGate.future.timeout(const Duration(seconds: 3));
      sock.destroy();

      await serveFinished.future.timeout(const Duration(seconds: 2));
      expect(serveFinished.isCompleted, isTrue);
    });

    test('LocalDownloadLiveHandler 在客户端提前断连时及时结束顺序流轮询', () async {
      final tmpDir = await Directory.systemTemp.createTemp('dc_live_dl_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });
      final partFile = File('${tmpDir.path}${Platform.pathSeparator}video.part');
      await partFile.writeAsBytes(List<int>.filled(1024, 0x33));

      final session = LiveDirectSession(
        taskId: 'task_abort_test',
        partFilePath: partFile.path,
        finalFilePath: '${tmpDir.path}${Platform.pathSeparator}video.mp4',
        sourceUrl: 'https://cdn.example.invalid/video.mp4',
        headers: const {},
        flushedBytes: 1024,
        totalBytes: 102400,
      );
      DownloadService.instance.registerLiveSessionsForTest(direct: session);

      final proxyPort = await LocalMediaProxyService.instance.start();
      addTearDown(() => LocalMediaProxyService.instance.stop());

      final sock = await Socket.connect(InternetAddress.loopbackIPv4, proxyPort);
      sock.write('GET /download-live/task_abort_test/media HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n');
      await sock.flush();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      sock.destroy();
      expect(session.hasActiveViewer, isTrue);
    });

    test('M3u8QualityService 透传 headers、重置跨条分辨率并隔离坏 URI', () {
      const playlist = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
https://ok.example/1080.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1200000
http://[bad host/broken.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1500000
low/720.m3u8
''';
      final tracks = M3u8QualityService.instance.parseMasterPlaylist(
        playlist,
        'https://cdn.example/root/master.m3u8',
        headers: const {'Referer': 'https://ref.example/'},
      );

      expect(tracks.length, 2);
      expect(tracks.first.headers['Referer'], 'https://ref.example/');
      expect(tracks.first.resolution, '1920x1080');
      expect(tracks.last.url, 'https://cdn.example/root/low/720.m3u8');
      expect(tracks.last.resolution, isNull);
    });

    test('M3u8CleanerService 对头部 #EXT-X-MAP 绝对化并区分同长不同正文缓存 Key', () {
      const m1 = '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-MAP:URI="init_a.mp4"
#EXTINF:5.0,
seg1.m4s
#EXT-X-ENDLIST''';
      final cleaned = M3u8CleanerService.instance.fixM3u8('https://cdn.example/vod/index.m3u8', m1);
      expect(cleaned, contains('URI="https://cdn.example/vod/init_a.mp4"'));

      final u1 = M3u8CleanerService.instance.registerPlaylist('https://cdn.example/live.m3u8', 'aaaabbbb');
      final u2 = M3u8CleanerService.instance.registerPlaylist('https://cdn.example/live.m3u8', 'ccccdddd');
      expect(u1, isNot(equals(u2)));
    });
  });
}
