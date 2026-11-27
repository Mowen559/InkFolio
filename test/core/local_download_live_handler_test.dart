import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_live_stream_state.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/core/player/local_download_live_handler.dart';

void main() {
  group('LocalDownloadLiveHandler 边下边播代理测试', () {
    late HttpServer server;
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_live_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final handled = await LocalDownloadLiveHandler.tryHandle(req, server.port);
        if (!handled) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('开放式 Range 请求能持续增量读取并在重命名完成后无缝收尾', () async {
      const taskId = 'MINO_凡人修仙传_100%_第201集';
      final partFile = File('${tempDir.path}${Platform.pathSeparator}media.part');
      final finalFile = File('${tempDir.path}${Platform.pathSeparator}media.mp4');
      await partFile.writeAsBytes([1, 2, 3, 4], flush: true);

      final session = LiveDirectSession(
        taskId: taskId,
        partFilePath: partFile.path,
        finalFilePath: finalFile.path,
        sourceUrl: 'http://127.0.0.1:${server.port}/unused',
        headers: const {},
        flushedBytes: 4,
        totalBytes: 8,
      );
      DownloadService.instance.registerLiveSessionsForTest(direct: session);

      final client = HttpClient();
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/download-live/${Uri.encodeComponent(taskId)}/media'),
      );
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');

      final resFuture = req.close();

      // 延迟写入剩余字节并模拟下载完成重命名 media.part -> media.mp4
      unawaited(Future.delayed(const Duration(milliseconds: 120), () async {
        await partFile.writeAsBytes([1, 2, 3, 4, 5, 6, 7, 8], flush: true);
        await partFile.rename(finalFile.path);
        session.flushedBytes = 8;
        session.totalBytes = 8;
        session.isCompleted = true;
      }));

      final res = await resFuture;
      expect(res.statusCode, HttpStatus.partialContent);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 0-7/8');
      expect(res.contentLength, 8);

      final received = <int>[];
      await for (final chunk in res) {
        received.addAll(chunk);
      }
      client.close();

      expect(received, [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('HEAD 请求仅返回头信息且不含实体，任务 ID 含 % 不崩溃', () async {
      const taskId = 'test_100%_head';
      final partFile = File('${tempDir.path}${Platform.pathSeparator}head.part');
      await partFile.writeAsBytes([10, 20, 30, 40], flush: true);

      final session = LiveDirectSession(
        taskId: taskId,
        partFilePath: partFile.path,
        finalFilePath: '${tempDir.path}${Platform.pathSeparator}head.mp4',
        sourceUrl: 'http://127.0.0.1:${server.port}/unused',
        headers: const {},
        flushedBytes: 4,
        totalBytes: 100,
      );
      DownloadService.instance.registerLiveSessionsForTest(direct: session);

      final client = HttpClient();
      final req = await client.headUrl(
        Uri.parse('http://127.0.0.1:${server.port}/download-live/${Uri.encodeComponent(taskId)}/media'),
      );
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final res = await req.close();
      final body = await res.fold<List<int>>([], (acc, c) => acc..addAll(c));
      client.close();

      expect(res.statusCode, HttpStatus.partialContent);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 0-99/100');
      expect(body, isEmpty);
    });
  });
}
