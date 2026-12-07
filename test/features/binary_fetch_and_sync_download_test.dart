import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/network/http_file_downloader.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Future<({int port, Map<String, List<int>> received, Future<void> Function() close})>
    _startBackgroundHttpServer() async {
  final readyPort = ReceivePort();
  final reqPort = ReceivePort();
  final stopPort = ReceivePort();
  final received = <String, List<int>>{};
  final sub = reqPort.listen((msg) {
    if (msg is List && msg.length == 2) {
      received[msg[0] as String] = (msg[1] as List).cast<int>();
    }
  });

  final isolate = await Isolate.spawn((List<Object> args) async {
    final ready = args[0] as SendPort;
    final reqSink = args[1] as SendPort;
    final cmdPort = ReceivePort();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final chunks = <int>[];
      await for (final chunk in req) {
        chunks.addAll(chunk);
      }
      reqSink.send([req.uri.path, chunks]);
      if (req.uri.path == '/ok.mp4') {
        req.response.statusCode = 200;
        req.response.add([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0xff, 0xfe]);
      } else if (req.uri.path == '/missing.mp4') {
        req.response.statusCode = 404;
        req.response.write('not found');
      } else if (req.uri.path == '/rawbin') {
        req.response.statusCode = 200;
        req.response.write('curl-ok');
      } else {
        req.response.statusCode = 200;
        req.response.write('ok');
      }
      await req.response.close();
    });
    ready.send([server.port, cmdPort.sendPort]);
    await cmdPort.first;
    await server.close(force: true);
    Isolate.exit();
  }, [readyPort.sendPort, reqPort.sendPort]);

  final info = await readyPort.first as List;
  final port = info[0] as int;
  final cmdSend = info[1] as SendPort;
  readyPort.close();
  stopPort.close();

  return (
    port: port,
    received: received,
    close: () async {
      cmdSend.send('stop');
      await Future.delayed(const Duration(milliseconds: 50));
      await sub.cancel();
      reqPort.close();
      isolate.kill(priority: Isolate.immediate);
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = null;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('JS fetch preserves NUL and high Latin-1 bytes via bodyBase64 without corrupting UTF-8 JSON', () async {
    final srv = await _startBackgroundHttpServer();
    try {
      final rule = HikerRule(id: 'bin_test', title: 'bin_test', url: 'hiker://empty', findRule: '');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', prefetchUrl: false);
      final base = 'http://127.0.0.1:${srv.port}';
      final items = await engine.executeCode('''
        js:
        var binStr = String.fromCharCode(0x74, 0x63, 0x05, 0x00, 0x80, 0xff, 0x01);
        var r1 = fetch('$base/bin', {
          method: 'POST',
          body: binStr,
          headers: { 'content-type': 'application/octet-stream;tt-data=a' }
        });
        var r2 = fetch('$base/utf8', {
          method: 'POST',
          body: '{"name":"测试"}',
          headers: { 'content-type': 'application/json; charset=utf-8' }
        });
        setResult([{ title: r1 + '|' + r2, col_type: 'text_1' }]);
      ''');
      engine.dispose();
      await Future.delayed(const Duration(milliseconds: 50));

      expect(items.first.title, equals('ok|ok'));
      expect(srv.received['/bin'], equals([0x74, 0x63, 0x05, 0x00, 0x80, 0xff, 0x01]));
      expect(utf8.decode(srv.received['/utf8']!), equals('{"name":"测试"}'));
    } finally {
      await srv.close();
    }
  });

  test('HikerNetworkBridge isolates string bodies containing NUL bytes via --data-binary temp file', () async {
    final srv = await _startBackgroundHttpServer();
    try {
      final res = HikerNetworkBridge.executeFetchSync(
        rawUrl: 'http://127.0.0.1:${srv.port}/rawbin',
        method: 'POST',
        body: 'head\x00tail',
      );
      await Future.delayed(const Duration(milliseconds: 50));
      expect(res, equals('curl-ok'));
      expect(utf8.decode(srv.received['/rawbin']!), equals('head\x00tail'));
    } finally {
      await srv.close();
    }
  });

  test('downloadFile blocks until HTTP payload is written on disk and cleans up on 404 failure', () async {
    final payloadBytes = Uint8List.fromList([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0xff, 0xfe]);
    final srv = await _startBackgroundHttpServer();
    final tmpDir = Directory.systemTemp.createTempSync('dc_dl_sync_');
    try {
      final base = 'http://127.0.0.1:${srv.port}';
      final rule = HikerRule(id: 'dl_test', title: 'dl_test', url: 'hiker://empty', findRule: '');
      final engine = HikerJsEngine(
        rule: rule,
        ruleFilesDirectory: tmpDir.path,
        downloadFileHandler: (url, targetPath, headers) =>
            HttpFileDownloader.downloadSyncViaCurl(
              url: url,
              target: File(targetPath),
              headers: headers,
            ),
      );
      await engine.initSandbox(currentUrl: 'hiker://empty', prefetchUrl: false);
      final items = await engine.executeCode('''
        js:
        var pOk = downloadFile('$base/ok.mp4', 'hiker://files/_cache/ok.mp4', {});
        var okExists = fileExist('hiker://files/_cache/ok.mp4');
        var pFail = downloadFile('$base/missing.mp4', 'hiker://files/_cache/fail.mp4', {});
        var failExists = fileExist('hiker://files/_cache/fail.mp4');
        setResult([{
          title: JSON.stringify({ pOk: pOk, okExists: okExists, pFail: pFail, failExists: failExists }),
          col_type: 'text_1'
        }]);
      ''');
      engine.dispose();

      final parsed = jsonDecode(items.first.title) as Map<String, dynamic>;
      expect(parsed['pOk'], equals('hiker://files/_cache/ok.mp4'));
      expect(parsed['okExists'], isTrue);
      expect(parsed['pFail'], equals(''));
      expect(parsed['failExists'], isFalse);

      final savedFile = File('${tmpDir.path}/_cache/ok.mp4');
      expect(savedFile.existsSync(), isTrue);
      expect(savedFile.readAsBytesSync(), equals(payloadBytes));

      final rpcOk = await HttpFileDownloader.downloadToFile(
        url: '$base/ok.mp4',
        targetPath: '${tmpDir.path}/_cache/rpc_ok.mp4',
      );
      expect(rpcOk, isTrue);
      expect(File('${tmpDir.path}/_cache/rpc_ok.mp4').readAsBytesSync(), equals(payloadBytes));

      final rpcFail = await HttpFileDownloader.downloadToFile(
        url: '$base/missing.mp4',
        targetPath: '${tmpDir.path}/_cache/rpc_fail.mp4',
      );
      expect(rpcFail, isFalse);
      expect(File('${tmpDir.path}/_cache/rpc_fail.mp4').existsSync(), isFalse);
    } finally {
      await srv.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });
}
