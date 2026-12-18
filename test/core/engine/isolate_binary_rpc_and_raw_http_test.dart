import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_binary_rpc_codec.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_host_rpc_handler.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_sync_rpc_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('IsolateBinaryRpcCodec encodes and decodes binary frame without corrupting bytes', () {
    final payload = Uint8List.fromList(List<int>.generate(1024, (i) => (i * 37) & 0xff));
    final parts = IsolateBinaryRpcCodec.encodeParts(
      {'statusCode': 200, 'url': 'https://example.com/a.mp4'},
      payload,
    );
    final joined = BytesBuilder(copy: false)
      ..add(parts.headerAndMeta)
      ..add(parts.body);
    final decoded = IsolateBinaryRpcCodec.tryDecode(joined.takeBytes());
    expect(decoded, isNotNull);
    expect(decoded!.meta['statusCode'], 200);
    expect(decoded.meta['url'], 'https://example.com/a.mp4');
    expect(decoded.bytes, orderedEquals(payload));
  });

  test('IsolateSyncRpcBridge callSyncBinary fetches raw bytes from loopback HttpServer', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sample = Uint8List.fromList(List<int>.generate(256 * 1024, (i) => (i * 13 + 7) & 0xff));
    server.listen((req) async {
      if (req.uri.path == '/raw.bin') {
        req.response
          ..statusCode = 200
          ..headers.set('x-raw-test', 'ok')
          ..add(sample);
      } else {
        req.response
          ..statusCode = 200
          ..write(jsonEncode({'hello': 'world'}));
      }
      await req.response.close();
    });

    final token = 'test-binary-rpc-${DateTime.now().microsecondsSinceEpoch}';
    final cancelled = Future<void>.value();
    final port = await IsolateHostRpcHandler.registerSyncSession(
      token: token,
      rule: HikerRule(id: 't', title: 't', url: 'https://example.com', findRule: 'js:'),
      webViewFetcher: null,
      cancelled: cancelled,
      isDisposed: () => false,
      onWebViewRequest: () {},
      onWebViewFailure: () {},
      trackWrite: (_) {},
    );

    try {
      final serverPort = server.port;
      final rawUrl = 'http://127.0.0.1:$serverPort/raw.bin';
      final jsonUrl = 'http://127.0.0.1:$serverPort/json';
      final directRes = await HikerHttpExecutor.instance.executeFetchRaw(rawUrl: rawUrl);
      expect(directRes.statusCode, 200);
      expect(directRes.headers['x-raw-test'], 'ok');
      expect(directRes.bytes, orderedEquals(sample));

      final workerRes = await Isolate.run(() {
        final rawCall = IsolateSyncRpcBridge.callSyncBinary(
          port: port,
          token: token,
          op: 'http_fetch_raw',
          payload: {'url': rawUrl, 'redirect': true},
        );
        final jsonCall = IsolateSyncRpcBridge.callSync(
          port: port,
          token: token,
          op: 'http_fetch',
          payload: {'url': jsonUrl},
        );
        return (
          rawHandled: rawCall.handled,
          rawMeta: rawCall.data?.meta,
          rawBytes: rawCall.data?.bytes,
          jsonHandled: jsonCall.handled,
          jsonData: jsonCall.data,
        );
      });

      expect(workerRes.rawHandled, isTrue);
      expect(workerRes.rawMeta?['statusCode'], 200);
      expect((workerRes.rawMeta?['headers'] as Map?)?['x-raw-test'], 'ok');
      expect(workerRes.rawBytes, orderedEquals(sample));
      expect(workerRes.jsonHandled, isTrue);
      expect(jsonDecode(workerRes.jsonData as String)['hello'], 'world');
    } finally {
      IsolateHostRpcHandler.unregisterSyncSession(token);
      await server.close(force: true);
    }
  });
}
