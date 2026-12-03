import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_host_rpc_handler.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_sync_rpc_bridge.dart';
import 'package:deepcloud_mobile/core/network/http_body_coercer.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('HttpBodyCoercer & 跨 Isolate HTTP 二进制请求体无损透传', () {
    test('将 JSON RPC 反序列化退化的 List<dynamic> 字节列表及 bodyBase64 还原为 Uint8List', () {
      const jsonStr = '{"anonymous_id":"web_1234"}';
      final rawBytes = utf8.encode(jsonStr);
      final degraded = jsonDecode(jsonEncode(rawBytes)) as List<dynamic>;
      expect(degraded is List<int>, isFalse);

      final restored = HttpBodyCoercer.coerce(degraded);
      expect(restored, isA<Uint8List>());
      expect(utf8.decode(restored!), jsonStr);

      final fromB64 = HttpBodyCoercer.coerce(null, bodyBase64: base64Encode(rawBytes));
      expect(utf8.decode(fromB64!), jsonStr);

      expect(HttpBodyCoercer.coerce([1, 256]), isNull);
      expect(HttpBodyCoercer.coerce(['a', 'b']), isNull);
    });

    test('HikerHttpExecutor 与 IsolateSyncRpcBridge/IsolateHostRpcHandler 经 JSON RPC 往返不变成 [123, 34, ...]', () async {
      late String capturedBody;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        capturedBody = await utf8.decoder.bind(req).join();
        req.response.statusCode = 200;
        req.response.write('{"ok":true}');
        await req.response.close();
      });

      final token = 'test_rpc_token_${DateTime.now().microsecondsSinceEpoch}';
      final cancelled = Completer<void>();
      final rpcPort = await IsolateHostRpcHandler.registerSyncSession(
        token: token,
        rule: HikerRule(id: 'r1', title: 'test', url: 'hiker://empty', findRule: 'js:\nsetResult([]);'),
        webViewFetcher: null,
        cancelled: cancelled.future,
        isDisposed: () => false,
        onWebViewRequest: () {},
        onWebViewFailure: () {},
        trackWrite: (_) {},
      );

      try {
        const expected = '{"anonymous_id":"web_abc123"}';
        final rawBytes = utf8.encode(expected);
        final degraded = jsonDecode(jsonEncode(rawBytes)) as List<dynamic>;

        final res = await HikerHttpExecutor.instance.executeFetch(
          rawUrl: 'http://127.0.0.1:${server.port}/v1/users/anonymous',
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: degraded,
        );
        expect(res, '{"ok":true}');
        expect(capturedBody, expected);

        capturedBody = '';
        final b64 = base64Encode(rawBytes);
        final targetUrl = 'http://127.0.0.1:${server.port}/v1/users/anonymous';
        final rpcRes = await Isolate.run(() => IsolateSyncRpcBridge.callSync(
              port: rpcPort,
              token: token,
              op: 'http_fetch',
              payload: {
                'url': targetUrl,
                'method': 'POST',
                'headers': {'Content-Type': 'application/json'},
                'body': rawBytes,
                'bodyBase64': b64,
              },
            ));
        expect(rpcRes.handled, isTrue);
        expect(rpcRes.data, '{"ok":true}');
        expect(capturedBody, expected);
      } finally {
        IsolateHostRpcHandler.unregisterSyncSession(token);
        await server.close(force: true);
      }
    });
  });
}
