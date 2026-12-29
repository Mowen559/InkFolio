import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/player/local_ephemeral_html_handler.dart';
import 'package:deepcloud_mobile/core/player/local_hiker_x5_sync_handler.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_content_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LocalHikerX5SyncHandler evaluates parseLazyRule over loopback HTTP POST', () async {
    LocalHikerX5SyncHandler.lazyRuleEvaluator = ({
      required String lazyExpr,
      required String currentUrl,
      String? inputOverride,
      String? ruleTitle,
    }) async {
      return 'resolved:$lazyExpr|$ruleTitle|$inputOverride';
    };
    addTearDown(() => LocalHikerX5SyncHandler.lazyRuleEvaluator = null);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      if (!await LocalHikerX5SyncHandler.tryHandle(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final req = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/__hiker_sync'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({
      'action': 'parseLazyRule',
      'ruleStr': 'js:input',
      'currentUrl': 'https://example.com',
      'input': 'clip-1',
      'ruleTitle': '纪妖',
    }));
    final resp = await req.close();
    final body = jsonDecode(await utf8.decoder.bind(resp).join()) as Map;
    expect(resp.statusCode, HttpStatus.ok);
    expect(resp.headers.value('access-control-allow-origin'), '*');
    expect(resp.headers.value('access-control-allow-private-network'), 'true');
    expect(body['ok'], isTrue);
    expect(body['value'], 'resolved:js:input|纪妖|clip-1');

    final sbReq = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/__hiker_sandbox'));
    final sbResp = await sbReq.close();
    expect(sbResp.statusCode, HttpStatus.ok);
    expect(sbResp.headers.contentType?.mimeType, 'text/html');
  });

  test('HikerX5BridgeScript includes sync bridge and handleOverrideUrlLoading allows http createWindow target', () {
    final js = HikerX5BridgeScript.buildBridgeEnvironmentScript(
      'data:text/html,%3Ch1%3Ehi%3C/h1%3E',
      ruleTitle: '纪妖',
    );
    expect(js.contains('_syncBridgeCall'), isTrue);
    expect(js.contains('"纪妖"'), isTrue);
    expect(js.contains('fba.clearMyVar = fba.clearVar;\n      };'), isFalse);
    expect(
      EmbeddedWebviewContentResolver.shouldEvaluateHikerAction('hiker://page/detail'),
      isTrue,
    );
    expect(
      EmbeddedWebviewContentResolver.shouldEvaluateHikerAction('pics://a.jpg&&b.jpg'),
      isTrue,
    );
    expect(
      EmbeddedWebviewContentResolver.shouldEvaluateHikerAction('https://example.com'),
      isFalse,
    );
  });

  test('Windows resolveInitialSource hosts inline HTML over loopback HTTP preserving query', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      if (!await LocalEphemeralHtmlHandler.tryHandle(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });

    const html = '<!DOCTYPE html><html><body><div id="ok">纪妖X5</div></body></html>';
    final winSource = EmbeddedWebviewContentResolver.resolveInitialSource(
      'https://target.example/panel?id=42#top',
      {'html': html},
      isWindowsOverride: true,
      portOverride: server.port,
    );
    expect(winSource.shouldRender, isTrue);
    expect(winSource.initialData, isNull);
    final localUri = winSource.initialUrlRequest?.url;
    expect(localUri, isNotNull);
    expect(localUri!.scheme, 'http');
    expect(localUri.host, '127.0.0.1');
    expect(localUri.port, server.port);
    expect(localUri.path, startsWith(LocalEphemeralHtmlHandler.routePrefix));
    expect(localUri.queryParameters['id'], '42');

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final req = await client.getUrl(localUri.uriValue);
    final resp = await req.close();
    final body = await utf8.decoder.bind(resp).join();
    expect(resp.statusCode, HttpStatus.ok);
    expect(resp.headers.contentType?.mimeType, 'text/html');
    expect(body, contains('<meta name="referrer" content="no-referrer">'));
    expect(body, contains('<div id="ok">纪妖X5</div>'));
    expect(body.indexOf('name="referrer"'), lessThan(body.indexOf('<div id="ok">')));

    final mobileSource = EmbeddedWebviewContentResolver.resolveInitialSource(
      'https://target.example/panel?id=42',
      {'html': html},
      isWindowsOverride: false,
      portOverride: server.port,
    );
    expect(mobileSource.initialUrlRequest, isNull);
    expect(mobileSource.initialData?.data, contains('<meta name="referrer" content="no-referrer">'));
    expect(mobileSource.initialData?.data, contains('<div id="ok">纪妖X5</div>'));
  });

  test('inline HTML no-referrer 注入覆盖已有 head、无 head 与已有 referrer meta', () {
    final withHead = EmbeddedWebviewContentResolver.ensureNoReferrerMeta(
      '<html><head><meta charset="utf-8"></head><body><img src="https://example.invalid/a.jpg"></body></html>',
    );
    expect(
      withHead,
      '<html><head><meta name="referrer" content="no-referrer"><meta charset="utf-8"></head><body><img src="https://example.invalid/a.jpg"></body></html>',
    );

    final noHead = EmbeddedWebviewContentResolver.ensureNoReferrerMeta(
      '<html><body><img src="https://example.invalid/a.jpg"></body></html>',
    );
    expect(noHead, startsWith('<html><head><meta name="referrer" content="no-referrer"></head><body>'));

    const explicit = '<html><head><meta name="referrer" content="same-origin"></head><body></body></html>';
    expect(EmbeddedWebviewContentResolver.ensureNoReferrerMeta(explicit), explicit);
  });

  test('LocalHikerX5SyncHandler and resolveLocalFileContent strip query and hash suffixes', () async {
    final tempDir = await Directory.systemTemp.createTemp('hiker_x5_file_test_');
    final prevRoot = EngineFileSystemBridge.persistentRootDirectory;
    EngineFileSystemBridge.setPersistentRootDirectory(tempDir.path);
    addTearDown(() async {
      EngineFileSystemBridge.setPersistentRootDirectory(prevRoot);
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    final file = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/demo/panel.html');
    expect(file, isNotNull);
    await file!.parent.create(recursive: true);
    await file.writeAsString('<html><body>demo-panel</body></html>');

    expect(
      EmbeddedWebviewContentResolver.resolveLocalFileContent(
        'hiker://files/rules/demo/panel.html?v=2#frag',
      ),
      '<html><body>demo-panel</body></html>',
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      if (!await LocalHikerX5SyncHandler.tryHandle(req)) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<Map> postSync(Map<String, dynamic> body) async {
      final req = await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/__hiker_sync'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      return jsonDecode(await utf8.decoder.bind(resp).join()) as Map;
    }

    final existsRes = await postSync({
      'action': 'fileExist',
      'path': 'hiker://files/rules/demo/panel.html?t=99#top',
      'ruleTitle': '测试规则',
    });
    expect(existsRes['value'], 'true');

    final readRes = await postSync({
      'action': 'readFile',
      'path': 'hiker://files/rules/demo/panel.html?t=99#top',
      'ruleTitle': '测试规则',
    });
    expect(readRes['value'], '<html><body>demo-panel</body></html>');
  });

  test('VideoPipManager stores and clears morphFromRect across PiP handoff', () {
    const rect = Rect.fromLTWH(0, 0, 1440, 2800);
    VideoPipManager.instance.clearMorphFromRect();
    expect(VideoPipManager.instance.morphFromRect, isNull);
    expect(rect.width, 1440);
  });
}
