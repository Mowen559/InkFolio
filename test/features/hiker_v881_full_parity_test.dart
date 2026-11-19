import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_actions.dart';
import 'package:deepcloud_mobile/core/player/hiker_web_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Uint8List _buildDisguisedPngTs() {
  final fakePng = Uint8List.fromList([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
    0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  ]);
  final ts = Uint8List(HikerWebProxyService.tsPacketSize * 3);
  ts.fillRange(0, ts.length, 0x22);
  ts[0] = HikerWebProxyService.tsSyncByte;
  ts[HikerWebProxyService.tsPacketSize] = HikerWebProxyService.tsSyncByte;
  ts[HikerWebProxyService.tsPacketSize * 2] = HikerWebProxyService.tsSyncByte;
  final out = BytesBuilder()
    ..add(fakePng)
    ..add(ts);
  return out.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpServer server;
  late String baseUrl;
  late Uint8List disguisedPngTs;

  setUpAll(() async {
    HttpOverrides.global = null;
    disguisedPngTs = _buildDisguisedPngTs();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://${server.address.address}:${server.port}';

    server.listen((HttpRequest req) async {
      final path = req.uri.path;
      if (path == '/ua-echo') {
        final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
        req.response.write('${req.method}|$ua');
      } else if (path == '/seg/001.png') {
        final ref = req.headers.value(HttpHeaders.refererHeader) ?? '';
        if (ref != 'https://proxy-ref.test/') {
          req.response.statusCode = HttpStatus.forbidden;
          req.response.write('bad referer');
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType('image', 'png');
          req.response.add(disguisedPngTs);
        }
      } else if (path == '/plugin.js') {
        req.response.write('var REMOTE_MOD = 42;');
      } else {
        req.response.write('OK');
      }
      await req.response.close();
    });
  });

  tearDownAll(() async {
    HikerWebProxyService.instance.clearAll();
    await LocalMediaProxyService.instance.stop();
    await server.close(force: true);
  });

  setUp(() {
    HikerWebProxyService.instance.clearAll();
  });

  group('Flutter 海阔 V8.81 高频 API 与流媒体反爬全量测试', () {
    test('1. HikerWebProxyService: png2Ts 剥离伪造 PNG 头、toCorrectJsonString、Hex 与沙箱拷贝', () {
      final stripped = HikerWebProxyService.stripFakeImageHeaderToTs(disguisedPngTs);
      expect(stripped.length, HikerWebProxyService.tsPacketSize * 3);
      expect(stripped[0], HikerWebProxyService.tsSyncByte);
      expect(stripped[HikerWebProxyService.tsPacketSize], HikerWebProxyService.tsSyncByte);

      expect(HikerWebProxyService.hexToBase64('48696b6572'), base64Encode(utf8.encode('Hiker')));
      expect(HikerWebProxyService.hexToBytes('deadbeef'), [0xde, 0xad, 0xbe, 0xef]);

      final repaired = HikerWebProxyService.toCorrectJsonString(
        "{ title: '枫叶4K', list: ['HD', '4K',], }",
      );
      expect(jsonDecode(repaired), {'title': '枫叶4K', 'list': ['HD', '4K']});

      final tmpDir = Directory.systemTemp.createTempSync('hiker_copy_test_');
      try {
        final src = File(p.join(tmpDir.path, 'src.txt'))..writeAsStringSync('demo-data');
        final dstPath = p.join(tmpDir.path, 'nested', 'dst.txt');
        expect(
          HikerWebProxyService.copyFilesSafe(src.path, dstPath, sandboxRoot: tmpDir.path),
          isTrue,
        );
        expect(File(dstPath).readAsStringSync(), 'demo-data');
        expect(
          HikerWebProxyService.copyFilesSafe(
            src.path,
            p.join(Directory.systemTemp.path, 'escape_out.txt'),
            sandboxRoot: tmpDir.path,
          ),
          isFalse,
        );
      } finally {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('2. LocalMediaProxyService 联动 WebProxyRule 自动注入防盗链头并实时执行 png2Ts 剥头', () async {
      HikerWebProxyService.instance.addRule('png_ts_rule', {
        'pattern': '/seg/',
        'png2Ts': true,
        'headers': {'Referer': 'https://proxy-ref.test/'},
      });
      await LocalMediaProxyService.instance.start();
      final proxyUrl = await LocalMediaProxyService.instance.buildProxyUrl('$baseUrl/seg/001.png');

      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(proxyUrl));
        final resp = await req.close();
        final chunks = <int>[];
        await for (final c in resp) {
          chunks.addAll(c);
        }
        expect(resp.statusCode, HttpStatus.ok);
        expect(resp.headers.contentType?.mimeType, 'video/mp2t');
        expect(chunks.length, HikerWebProxyService.tsPacketSize * 3);
        expect(chunks[0], HikerWebProxyService.tsSyncByte);
      } finally {
        client.close();
      }
    });

    test('3. HikerIsolateRunner 端到端: fetchPC/PublicItem跨规则共享/Hex/QR/JSON修复/WebProxyRule/UI指令', () async {
      final tempFilesDir = Directory.systemTemp.createTempSync('hiker_v881_files_');
      final actions = <HikerUiAction>[];
      final disguisedHex = HikerWebProxyService.bytesToHex(disguisedPngTs);

      final ruleA = HikerRule(
        id: 'v881_rule_a',
        title: '规则A',
        url: baseUrl,
        findRule: '''js:
        var pcGet = fetchPC('$baseUrl/ua-echo');
        var pcPost = postPC('$baseUrl/ua-echo', 'k=1');
        setPublicItem('shared_pool', 'POOL_OK_999');
        var b64 = hexToBase64('48696b6572');
        var bytesLen = hexToBytes('deadbeef').length;
        var wrote = writeHexFile('hiker://files/bin/test.bin', '48696b6572');
        var copied = copyFiles('hiker://files/bin/test.bin', 'hiker://files/bin/test_copy.bin');
        var qr = createQRCode('https://deepcloud.test/login');
        var jsonFixed = JSON.parse(toCorrectJSONString("{ ok: 'yes', arr: [1,2,], }")).ok;
        var tsHex = png2Ts('$disguisedHex');
        var ruleId = addWebProxyRule('proxy_a', { pattern: 'cdn.demo/ts', png2Ts: true });
        var dlPath = requireDownload('$baseUrl/plugin.js', 'hiker://files/cache/plugin.js');
        var dlRead = readFile('hiker://files/cache/plugin.js');
        deleteCache('$baseUrl/plugin.js');
        showSelectOptions('选线', ['线路1', '线路2']);
        setPageReverse(true);
        backToHome();
        setResult([{
          title: [pcGet, pcPost, b64, bytesLen, wrote, copied, qr.indexOf('data:image/svg+xml') === 0, jsonFixed, tsHex.indexOf('47') === 0, ruleId, dlPath, dlRead].join(' | '),
          url: 'hiker://empty'
        }]);
        ''',
      );

      final ruleB = HikerRule(
        id: 'v881_rule_b',
        title: '规则B',
        url: baseUrl,
        findRule: '''js:
        var shared = getPublicItem('shared_pool', 'MISS');
        clearPublicItem('shared_pool');
        var afterClear = getPublicItem('shared_pool', 'CLEARED');
        setResult([{ title: shared + ' -> ' + afterClear, url: 'hiker://empty' }]);
        ''',
      );

      final runnerA = HikerIsolateRunner(
        rule: ruleA,
        ruleFilesDirectory: tempFilesDir.path,
      )..onUiAction = actions.add;
      final runnerB = HikerIsolateRunner(
        rule: ruleB,
        ruleFilesDirectory: tempFilesDir.path,
      );

      try {
        await runnerA.initSandbox(currentUrl: baseUrl);
        final itemsA = await runnerA.executeHome();
        expect(itemsA, isNotEmpty);
        final summary = itemsA.first.title;
        expect(summary, contains('GET|Mozilla/5.0 (Windows NT 10.0; Win64; x64)'));
        expect(summary, contains('POST|Mozilla/5.0 (Windows NT 10.0; Win64; x64)'));
        expect(summary, contains(base64Encode(utf8.encode('Hiker'))));
        expect(summary, contains('| 4 | true | true | true | yes | true | proxy_a |'));

        expect(File(p.join(tempFilesDir.path, 'bin', 'test_copy.bin')).readAsStringSync(), 'Hiker');
        expect(summary, contains('var REMOTE_MOD = 42;'));
        expect(File(p.join(tempFilesDir.path, 'cache', 'plugin.js')).readAsStringSync(), 'var REMOTE_MOD = 42;');
        expect(HikerWebProxyService.instance.matchUrl('https://cdn.demo/ts/1.png')?.png2Ts, isTrue);

        expect(actions.any((a) => a.action == 'showSelectOptions'), isTrue);
        expect(actions.any((a) => a.action == 'setPageReverse' && a.payload == true), isTrue);
        expect(actions.any((a) => a.action == 'backToHome'), isTrue);

        await runnerB.initSandbox(currentUrl: baseUrl);
        final itemsB = await runnerB.executeHome();
        expect(itemsB.first.title, 'POOL_OK_999 -> CLEARED');
      } finally {
        runnerA.dispose();
        runnerB.dispose();
        tempFilesDir.deleteSync(recursive: true);
      }
    });
  });
}
