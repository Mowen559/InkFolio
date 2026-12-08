import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http2/http2.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http2_transport.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('HikerHttp2Transport.shouldUseHttp2 按标志、协议清单与 application/grpc 精确判定', () {
    expect(HikerHttp2Transport.shouldUseHttp2(url: 'https://example.invalid'), isFalse);
    expect(
      HikerHttp2Transport.shouldUseHttp2(url: 'https://example.invalid', protocols: ['http/1.1']),
      isFalse,
    );
    expect(HikerHttp2Transport.shouldUseHttp2(url: 'https://example.invalid', http2: true), isTrue);
    expect(
      HikerHttp2Transport.shouldUseHttp2(url: 'https://example.invalid', protocols: ['h2', 'http/1.1']),
      isTrue,
    );
    expect(
      HikerHttp2Transport.shouldUseHttp2(url: 'http://example.invalid', protocols: ['h2_prior_knowledge']),
      isTrue,
    );
    expect(
      HikerHttp2Transport.shouldUseHttp2(
        url: 'https://example.invalid/grpc',
        headers: {'Content-Type': 'application/grpc'},
      ),
      isTrue,
    );
  });

  test('HikerHttpExecutor 与 Packages.okhttp3 真实通过 HTTP/2 传输二进制包体并读取 trailers', () async {
    final serverSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final reqBodyBytes = <int>[];
    String? seenTe;
    String? seenPath;

    final sub = serverSocket.listen((socket) {
      final conn = ServerTransportConnection.viaSocket(socket);
      conn.incomingStreams.listen((stream) async {
        final headersMap = <String, String>{};
        final chunks = <int>[];
        await for (final msg in stream.incomingMessages) {
          if (msg is HeadersStreamMessage) {
            for (final h in msg.headers) {
              headersMap[ascii.decode(h.name)] = utf8.decode(h.value);
            }
          } else if (msg is DataStreamMessage) {
            chunks.addAll(msg.bytes);
          }
        }
        seenTe = headersMap['te'];
        seenPath = headersMap[':path'];
        reqBodyBytes
          ..clear()
          ..addAll(chunks);

        stream.sendHeaders([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc'),
        ]);
        stream.sendData([0x00, 0x00, 0x00, 0x00, 0x02, 0x08, 0x2a]);
        stream.sendHeaders([
          Header.ascii('grpc-status', '0'),
          Header.ascii('grpc-message', 'ok'),
        ], endStream: true);
      });
    });

    try {
      final url = 'http://127.0.0.1:${serverSocket.port}/api.v1.Test/Ping';
      final rawOut = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: url,
        method: 'POST',
        headers: const {'content-type': 'application/grpc', 'te': 'trailers'},
        body: Uint8List.fromList([0x00, 0x00, 0x00, 0x00, 0x01, 0x08]),
        protocols: const ['h2_prior_knowledge'],
        http2: true,
        toHex: true,
        withHeaders: true,
        withStatusCode: true,
      );
      final parsed = jsonDecode(rawOut) as Map<String, dynamic>;
      expect(parsed['statusCode'], 200);
      expect(parsed['protocol'], 'h2c');
      expect(parsed['body'], '0000000002082a');
      expect(parsed['trailers']['grpc-status'], '0');
      expect(parsed['trailers']['grpc-message'], 'ok');
      expect(seenTe, 'trailers');
      expect(seenPath, '/api.v1.Test/Ping');
      expect(reqBodyBytes, [0x00, 0x00, 0x00, 0x00, 0x01, 0x08]);

      final rule = HikerRule(
        id: 'h2_shim_test',
        title: 'h2_shim_test',
        url: 'hiker://empty',
        findRule: '''js:
var client = new Packages.okhttp3.OkHttpClient.Builder()
  .protocols([Packages.okhttp3.Protocol.H2_PRIOR_KNOWLEDGE])
  .build();
var mt = Packages.okhttp3.MediaType.parse("application/grpc");
var bos = new Packages.java.io.ByteArrayOutputStream();
bos.write(0); bos.write(0); bos.write(0); bos.write(0); bos.write(1); bos.write(9);
var req = new Packages.okhttp3.Request.Builder()
  .url("$url")
  .header("te", "trailers")
  .post(Packages.okhttp3.RequestBody.create(mt, bos.toByteArray()))
  .build();
var resp = client.newCall(req).execute();
setResult([{
  title: String(resp.code()) + "|" + String(resp.protocol()) + "|" + String(resp.trailers().get("grpc-status")),
  desc: String(resp.body().bytes().length),
  url: "hiker://empty",
  col_type: "text_1"
}]);
''',
      );
      final items = await HikerIsolateRunner.execute(rule: rule, currentUrl: 'hiker://empty');
      expect(items, hasLength(1));
      expect(items.first.title, '200|h2c|0');
      expect(items.first.desc, '7');
      expect(reqBodyBytes, [0x00, 0x00, 0x00, 0x00, 0x01, 0x09]);
    } finally {
      await sub.cancel();
      await serverSocket.close();
    }
  });
}
