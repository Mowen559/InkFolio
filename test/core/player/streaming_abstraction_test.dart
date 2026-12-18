import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/streaming/chunk_lru_cache.dart';
import 'package:deepcloud_mobile/core/player/streaming/http_range_responder.dart';
import 'package:deepcloud_mobile/core/player/streaming/range_byte_source.dart';
import 'package:deepcloud_mobile/core/player/streaming/virtual_media_stream.dart';

class _CountingByteSource extends RangeByteSource {
  final Uint8List payload;
  final Duration delay;
  int readCalls = 0;

  _CountingByteSource(this.payload, {this.delay = Duration.zero});

  @override
  int get totalLength => payload.length;

  @override
  Future<Uint8List> readRange(int start, int endInclusive) async {
    readCalls++;
    if (delay > Duration.zero) await Future.delayed(delay);
    final clampedEnd = endInclusive >= payload.length ? payload.length - 1 : endInclusive;
    return Uint8List.sublistView(payload, start, clampedEnd + 1);
  }
}

void main() {
  group('ChunkLruCache', () {
    test('强制容量上限并按 LRU 淘汰最久未用块', () {
      final cache = ChunkLruCache(maxTotalBytes: 10);
      cache.put('k1', Uint8List(4));
      cache.put('k2', Uint8List(4));
      expect(cache.get('k1'), isNotNull); // k1 刷新为最新
      cache.put('k3', Uint8List(4)); // 应淘汰 k2
      expect(cache.get('k2'), isNull);
      expect(cache.get('k1'), isNotNull);
      expect(cache.get('k3'), isNotNull);
      expect(cache.totalBytes, 8);
    });
  });

  group('CachedChunkByteSource & FileRangeByteSource', () {
    test('并发同块请求合并去重且跨块读取准确拼接', () async {
      final raw = Uint8List.fromList(List.generate(30, (i) => i));
      final inner = _CountingByteSource(raw, delay: const Duration(milliseconds: 20));
      final cached = CachedChunkByteSource(
        inner: inner,
        cache: ChunkLruCache(maxTotalBytes: 128),
        cacheNamespace: 'ns1',
        chunkSize: 8,
      );

      // 并发读取同一块 [0..7]，底层只应触发 1 次 readRange
      final res = await Future.wait([
        cached.readRange(0, 3),
        cached.readRange(2, 7),
      ]);
      expect(inner.readCalls, 1);
      expect(res[0], [0, 1, 2, 3]);
      expect(res[1], [2, 3, 4, 5, 6, 7]);

      // 跨块读取 [5..18] 跨越 chunk 0/1/2
      final cross = await cached.readRange(5, 18);
      expect(cross, List.generate(14, (i) => i + 5));
      expect(inner.readCalls, 3);
    });

    test('FileRangeByteSource 并发随机读互不干扰游标', () async {
      final tmp = await Directory.systemTemp.createTemp('dc_file_range_');
      try {
        final file = File('${tmp.path}/sample.bin');
        final data = Uint8List.fromList(List.generate(1024, (i) => i % 251));
        await file.writeAsBytes(data);
        final src = await FileRangeByteSource.open(file.path);
        final results = await Future.wait([
          src.readRange(10, 29),
          src.readRange(500, 529),
          src.readRange(1000, 1023),
        ]);
        expect(results[0], data.sublist(10, 30));
        expect(results[1], data.sublist(500, 530));
        expect(results[2], data.sublist(1000, 1024));
        await src.close();
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('HttpRangeByteSource', () {
    test('支持 HEAD + 206 拉取与 405 回退探测，不支持 Range 时快速失败', () async {
      final payload = Uint8List.fromList(List.generate(64, (i) => i));
      var supportRange = true;
      var allowHead = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.method == 'HEAD') {
          if (!allowHead) {
            req.response.statusCode = HttpStatus.methodNotAllowed;
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(HttpHeaders.acceptRangesHeader, supportRange ? 'bytes' : 'none');
          req.response.contentLength = payload.length;
          await req.response.close();
          return;
        }
        if (!supportRange) {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(req.headers.value(HttpHeaders.rangeHeader) ?? '')!;
        final s = int.parse(m.group(1)!);
        final e = int.parse(m.group(2)!);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $s-$e/${payload.length}');
        req.response.contentLength = e - s + 1;
        req.response.add(payload.sublist(s, e + 1));
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(client.close);
      final uri = Uri.parse('http://127.0.0.1:${server.port}/movie.mp4');

      // 1. 正常 HEAD + Range
      final src1 = await HttpRangeByteSource.open(uri: uri, client: client);
      expect(src1.totalLength, 64);
      expect(await src1.readRange(12, 19), payload.sublist(12, 20));

      // 2. HEAD 405 回退 bytes=0-0
      allowHead = false;
      final src2 = await HttpRangeByteSource.open(uri: uri, client: client);
      expect(src2.totalLength, 64);

      // 3. 服务端不支持 Range 快速抛错
      supportRange = false;
      await expectLater(
        HttpRangeByteSource.open(uri: uri, client: client),
        throwsA(isA<RangeNotSupportedException>()),
      );
    });
  });

  group('HttpRangeResponder & ByteSourceMediaStream', () {
    test('统一处理 HEAD / 200 / 206 / 后缀 Range / 416 越界', () async {
      final payload = Uint8List.fromList(List.generate(50, (i) => i + 10));
      final stream = ByteSourceMediaStream(
        source: MemoryRangeByteSource(payload),
        contentType: 'video/mp4',
        streamChunkBytes: 16,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) => HttpRangeResponder.serve(req, stream));

      final client = HttpClient();
      addTearDown(client.close);
      final uri = Uri.parse('http://127.0.0.1:${server.port}/stream');

      // HEAD
      final headReq = await client.headUrl(uri);
      final headResp = await headReq.close();
      await headResp.drain<void>();
      expect(headResp.statusCode, 200);
      expect(headResp.contentLength, 50);
      expect(headResp.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');

      // 206 区间
      final partReq = await client.getUrl(uri);
      partReq.headers.set(HttpHeaders.rangeHeader, 'bytes=10-25');
      final partResp = await partReq.close();
      final partBytes = (await partResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();
      expect(partResp.statusCode, 206);
      expect(partResp.headers.value(HttpHeaders.contentRangeHeader), 'bytes 10-25/50');
      expect(partBytes, payload.sublist(10, 26));

      // 后缀 Range
      final sufReq = await client.getUrl(uri);
      sufReq.headers.set(HttpHeaders.rangeHeader, 'bytes=-5');
      final sufResp = await sufReq.close();
      final sufBytes = (await sufResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();
      expect(sufResp.statusCode, 206);
      expect(sufResp.headers.value(HttpHeaders.contentRangeHeader), 'bytes 45-49/50');
      expect(sufBytes, payload.sublist(45, 50));

      // 越界 416
      final badReq = await client.getUrl(uri);
      badReq.headers.set(HttpHeaders.rangeHeader, 'bytes=999-');
      final badResp = await badReq.close();
      await badResp.drain<void>();
      expect(badResp.statusCode, 416);
      expect(badResp.headers.value(HttpHeaders.contentRangeHeader), 'bytes */50');
    });
  });
}
