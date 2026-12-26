import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/player/streaming/rule_dynamic_proxy_handler.dart';
import 'package:deepcloud_mobile/core/player/streaming/rule_dynamic_proxy_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    RuleDynamicProxyRegistry.instance.clear();
    RuleDynamicProxyHandler.evaluatorOverride = null;
    RuleDynamicProxyHandler.allowedFileRootsOverride = null;
  });

  tearDown(() {
    RuleDynamicProxyRegistry.instance.clear();
    RuleDynamicProxyHandler.evaluatorOverride = null;
    RuleDynamicProxyHandler.allowedFileRootsOverride = null;
  });

  Future<({int status, String body, List<int> bytes, String? contentType, String? contentRange})>
      requestProxy(
    HttpServer server,
    String pathAndQuery, {
    String? range,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(
        Uri.parse('http://${server.address.address}:${server.port}$pathAndQuery'),
      );
      if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
      final resp = await req.close();
      final bytes = await resp.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
      return (
        status: resp.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
        bytes: bytes,
        contentType: resp.headers.value(HttpHeaders.contentTypeHeader),
        contentRange: resp.headers.value(HttpHeaders.contentRangeHeader),
      );
    } finally {
      client.close(force: true);
    }
  }

  test('RuleDynamicProxyRegistry 支持同规则同脚本去重、LRU 淘汰与空脚本兼容', () {
    final reg = RuleDynamicProxyRegistry.instance;
    expect(reg.register(''), isEmpty);
    expect(RuleDynamicProxyRegistry.buildUrl(port: 19896, token: ''), 'http://127.0.0.1:19896/proxy');

    final t1 = reg.register('return "a";', ruleTitle: 'R1');
    final t1Again = reg.register('return "a";', ruleTitle: 'R1');
    expect(t1Again, t1);
    expect(reg.length, 1);

    String? firstEvicted;
    for (var i = 0; i < RuleDynamicProxyRegistry.maxEntries + 2; i++) {
      final t = reg.register('return "$i";', ruleTitle: 'R1');
      if (i == 0) firstEvicted = t;
    }
    expect(reg.length, RuleDynamicProxyRegistry.maxEntries);
    expect(reg.lookup(t1), isNull);
    expect(reg.lookup(firstEvicted!), isNull);
  });

  test('RuleDynamicProxyHandler 处理未知 token、#EXTM3U、JSON 与 Base64 二进制响应', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) => RuleDynamicProxyHandler.handleRequest(req));

    // 1. 未知 token -> 404
    final missing = await requestProxy(server, '/proxy-js/does-not-exist');
    expect(missing.status, 404);

    // 2. #EXTM3U 纯文本自动识别 MIME 并准确传入 MY_PARAMS
    final tokenM3u8 = RuleDynamicProxyRegistry.instance.register('return "#EXTM3U";', ruleTitle: 'Demo');
    RuleDynamicProxyHandler.evaluatorOverride = ({required entry, required params, required requestUrl}) async {
      return '#EXTM3U\n#EXTINF:6,\nhttps://cdn.example.com/${params['id']}.ts';
    };
    final m3u8 = await requestProxy(server, '/proxy-js/$tokenM3u8?id=ep1');
    expect(m3u8.status, 200);
    expect(m3u8.contentType, contains('mpegurl'));
    expect(m3u8.body, contains('ep1.ts'));

    // 3. 结构化 JSON + Base64 二进制（如 16 字节 AES key）
    final keyBytes = List<int>.generate(16, (i) => i + 1);
    RuleDynamicProxyHandler.evaluatorOverride = ({required entry, required params, required requestUrl}) async {
      return jsonEncode({
        'statusCode': 200,
        'headers': {'Content-Type': 'application/octet-stream'},
        'bodyBase64': base64Encode(keyBytes),
      });
    };
    final keyResp = await requestProxy(server, '/proxy-js/$tokenM3u8?op=key');
    expect(keyResp.status, 200);
    expect(keyResp.contentType, contains('octet-stream'));
    expect(keyResp.bytes, keyBytes);

    // 4. 畸形 Base64 -> 400
    RuleDynamicProxyHandler.evaluatorOverride = ({required entry, required params, required requestUrl}) async {
      return jsonEncode({'bodyBase64': '%%%bad-base64%%%'});
    };
    final badResp = await requestProxy(server, '/proxy-js/$tokenM3u8?op=bad');
    expect(badResp.status, 400);
  });

  test('RuleDynamicProxyHandler 对 Location: file:// 实施沙箱目录白名单与 Range 支持', () async {
    final sandboxDir = await Directory.systemTemp.createTemp('dc_proxy_sandbox_');
    final outsideDir = await Directory.systemTemp.createTemp('dc_proxy_outside_');
    addTearDown(() async {
      if (await sandboxDir.exists()) await sandboxDir.delete(recursive: true);
      if (await outsideDir.exists()) await outsideDir.delete(recursive: true);
    });

    final okFile = File('${sandboxDir.path}${Platform.pathSeparator}dec.bin');
    await okFile.writeAsBytes(utf8.encode('0123456789ABCDEF'));
    final secretFile = File('${outsideDir.path}${Platform.pathSeparator}secret.txt');
    await secretFile.writeAsString('TOP_SECRET');

    RuleDynamicProxyHandler.allowedFileRootsOverride = [sandboxDir.path];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) => RuleDynamicProxyHandler.handleRequest(req));

    final token = RuleDynamicProxyRegistry.instance.register('return "";', ruleTitle: 'Demo');

    // 白名单内文件支持 Range 206
    RuleDynamicProxyHandler.evaluatorOverride = ({required entry, required params, required requestUrl}) async {
      return jsonEncode({
        'headers': {
          'Content-Type': 'video/mp4',
          'Location': okFile.uri.toString(),
        },
      });
    };
    final ranged = await requestProxy(server, '/proxy-js/$token?f=ok', range: 'bytes=4-9');
    expect(ranged.status, 206);
    expect(ranged.body, '456789');
    expect(ranged.contentRange, 'bytes 4-9/16');

    // 白名单外文件一律 403 拒绝
    RuleDynamicProxyHandler.evaluatorOverride = ({required entry, required params, required requestUrl}) async {
      return jsonEncode({
        'headers': {
          'Location': secretFile.uri.toString(),
        },
      });
    };
    final denied = await requestProxy(server, '/proxy-js/$token?f=secret');
    expect(denied.status, 403);
    expect(denied.body, isNot(contains('TOP_SECRET')));
  });
}
