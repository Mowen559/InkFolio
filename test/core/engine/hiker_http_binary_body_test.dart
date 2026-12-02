import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_network_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousOverrides;
  setUp(() {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() {
    HttpOverrides.global = previousOverrides;
  });

  test('HikerHttpExecutor 透传 List<int> 二进制请求体并保留请求头大小写', () async {
    final receivedRawHeaders = <String>[];
    List<int>? receivedBody;

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close());

    server.listen((socket) async {
      final chunks = <int>[];
      await for (final chunk in socket) {
        chunks.addAll(chunk);
        final raw = utf8.decode(chunks, allowMalformed: true);
        final headerEnd = raw.indexOf('\r\n\r\n');
        if (headerEnd != -1) {
          final headerText = raw.substring(0, headerEnd);
          receivedRawHeaders.addAll(headerText.split('\r\n'));
          final contentLengthMatch = RegExp(r'content-length:\s*(\d+)', caseSensitive: false)
              .firstMatch(headerText);
          final expectedLen = int.tryParse(contentLengthMatch?.group(1) ?? '0') ?? 0;
          final bodyStart = utf8.encode(raw.substring(0, headerEnd + 4)).length;
          if (chunks.length >= bodyStart + expectedLen) {
            receivedBody = chunks.sublist(bodyStart, bodyStart + expectedLen);
            const payload = [0x08, 0xc8, 0x01, 0x1a, 0x02, 0x4f, 0x4b];
            socket.add(utf8.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: application/x-protobuf\r\n'
              'Content-Length: ${payload.length}\r\n'
              'Connection: close\r\n\r\n',
            ));
            socket.add(payload);
            await socket.flush();
            await socket.close();
            break;
          }
        }
      }
    });

    final reqBytes = Uint8List.fromList([0x08, 0xff, 0x00, 0x12, 0x03, 0x61, 0x62, 0x63]);
    final respJson = await HikerHttpExecutor.instance.executeFetch(
      rawUrl: 'http://127.0.0.1:${server.port}/api/v5/find/app/zone',
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-protobuf',
        'publicParams': '{"paramsData":"abc"}',
      },
      body: reqBytes,
      timeoutMs: 5000,
      withHeaders: true,
      toHex: true,
    );

    final decoded = jsonDecode(respJson) as Map<String, dynamic>;
    expect(decoded['statusCode'], 200);
    expect(decoded['body'], '08c8011a024f4b');
    expect(receivedBody, equals(reqBytes));
    expect(
      receivedRawHeaders.any((line) => line.startsWith('publicParams:')),
      isTrue,
      reason: '期望保留 publicParams 原始大小写，实际收到: $receivedRawHeaders',
    );
  });

  test('EngineNetworkBridge 在 httpFetchSync 为空时将 bodyBase64 解码透传给 curl 回退', () async {
    final readyPort = ReceivePort();
    final bodyPort = ReceivePort();
    final isolate = await Isolate.spawn((List<SendPort> ports) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      ports[0].send(server.port);
      await for (final req in server) {
        final data = await req.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
        req.response
          ..statusCode = 200
          ..add([0x08, 0x7a, 0x01]);
        await req.response.close();
        ports[1].send(data);
        await server.close(force: true);
        break;
      }
    }, [readyPort.sendPort, bodyPort.sendPort]);
    addTearDown(() {
      readyPort.close();
      bodyPort.close();
      isolate.kill(priority: Isolate.immediate);
    });
    final port = await readyPort.first as int;

    final rt = getJavascriptRuntime(xhr: false);
    addTearDown(() => rt.dispose());
    rt.onMessage('__native_log', (_) => '');
    final rule = HikerRule(id: '1', title: 'test', url: 'hiker://empty');

    EngineNetworkBridge.registerChannels(
      rt,
      currentRule: rule,
      parsedPageList: const [],
      ruleFilesDirectory: null,
      preloadedVars: const {},
      isCancelled: () => false,
      isDisposed: () => false,
      webViewFetch: null,
      httpFetchSync: null,
      batchFetchHandler: null,
      onCaptchaDetected: (_, __) {},
    );

    final rawBytes = Uint8List.fromList([0x08, 0x00, 0xff, 0x10, 0x2a]);
    final b64 = base64Encode(rawBytes);
    final res = rt.evaluate('''
      (function() {
        return sendMessage('__native_fetch_sync', JSON.stringify({
          url: 'http://127.0.0.1:$port/proto',
          method: 'POST',
          headers: { 'Content-Type': 'application/x-protobuf' },
          bodyBase64: '$b64',
          toHex: true,
          withHeaders: true
        }));
      })();
    ''');

    final receivedBody = await bodyPort.first as List<int>;
    expect(res.isError, isFalse, reason: res.stringResult);
    final parsed = jsonDecode(res.stringResult) as Map<String, dynamic>;
    expect(parsed['statusCode'], 200);
    expect(parsed['body'], '087a01');
    expect(receivedBody, equals(rawBytes));
  });
}
