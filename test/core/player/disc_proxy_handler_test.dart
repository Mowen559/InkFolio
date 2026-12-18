import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/disc/disc_proxy_handler.dart';
import 'disc_iso_parser_test.dart';

void main() {
  tearDown(DiscProxyHandler.clearSessions);

  test('DiscProxyHandler 支持 HTTP Range 远程 ISO 选片及跨 m2ts 188B TS 无缝 Range 拖动', () async {
    final iso = buildSyntheticBdmvIso();
    var fullGetCount = 0;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));

    upstream.listen((req) async {
      if (req.method == 'HEAD') {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.contentLength = iso.length;
        await req.response.close();
        return;
      }
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range == null) {
        fullGetCount++;
        req.response.statusCode = HttpStatus.ok;
        req.response.add(iso);
        await req.response.close();
        return;
      }
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      final s = int.parse(m.group(1)!);
      final e = int.parse(m.group(2)!);
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $s-$e/${iso.length}');
      req.response.contentLength = e - s + 1;
      req.response.add(iso.sublist(s, e + 1));
      await req.response.close();
    });

    final client = HttpClient();
    addTearDown(client.close);
    final session = await DiscProxyHandler.openTarget(
      'http://127.0.0.1:${upstream.port}/bluray.iso',
      httpClient: client,
    );

    expect(fullGetCount, 0);
    expect(session.titles.length, 2);
    expect(session.titles.first.id, '00001');
    expect(session.titles.first.logicalByteLength, 4 * 188); // 2 clips × 2 pkts × 188B

    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => proxy.close(force: true));
    proxy.listen((req) => DiscProxyHandler.tryHandle(req, proxy.port));

    // 1. 查询标题清单
    final listReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/disc/${session.sessionId}/titles'));
    final listResp = await listReq.close();
    final listJson = jsonDecode(await utf8.decodeStream(listResp)) as Map<String, dynamic>;
    expect((listJson['titles'] as List).length, 2);

    // 2. 跨 Clip 1 与 Clip 2 的 Range 拖动读取（从第 1 包偏移 100 到第 3 包偏移 50）
    const start = 100;
    const end = 2 * 188 + 50;
    final tsReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/disc/${session.sessionId}/title/0.ts'));
    tsReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
    final tsResp = await tsReq.close();
    final bytes = (await tsResp.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c))).takeBytes();

    expect(tsResp.statusCode, 206);
    expect(bytes.length, end - start + 1);
    // 第 2 包（全局 188 处 -> 相对偏移 88）和第 3 包（全局 376 处 -> 相对偏移 276）首字节均应为 0x47
    expect(bytes[188 - start], 0x47);
    expect(bytes[376 - start], 0x47);
  });
}
