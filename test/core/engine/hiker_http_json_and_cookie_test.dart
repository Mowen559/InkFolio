import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_dsl_builder.dart';
import 'package:deepcloud_mobile/core/engine/shims/network_helpers_shim.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';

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

  test('HikerHttpExecutor 对未指定 Content-Type 的 JSON 字符串自动补全 application/json', () async {
    String? receivedContentType;
    String? receivedBody;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      receivedContentType = req.headers.value(HttpHeaders.contentTypeHeader);
      receivedBody = await utf8.decodeStream(req);
      req.response
        ..statusCode = 200
        ..write('{"status":200,"data":{"stoken":"ok"}}');
      await req.response.close();
    });

    final respJson = await HikerHttpExecutor.instance.executeFetch(
      rawUrl: 'http://127.0.0.1:${server.port}/1/clouddrive/share/sharepage/token',
      method: 'POST',
      body: '{"pwd_id":"65e2938059c4","passcode":""}',
      timeoutMs: 5000,
      withHeaders: true,
    );

    final decoded = jsonDecode(respJson) as Map<String, dynamic>;
    expect(decoded['statusCode'], 200);
    expect(receivedContentType, contains('application/json'));
    expect(receivedBody, '{"pwd_id":"65e2938059c4","passcode":""}');
  });

  test('HikerHttpExecutor 显式传入 Cookie 时不混入宿主旧 Cookie', () async {
    String? receivedCookie;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      receivedCookie = req.headers.value(HttpHeaders.cookieHeader);
      req.response
        ..statusCode = 200
        ..write('ok');
      await req.response.close();
    });

    HybridCookieBridge.instance.saveCookie('127.0.0.1', 'stale_token=old_value');
    final resp = await HikerHttpExecutor.instance.executeFetch(
      rawUrl: 'http://127.0.0.1:${server.port}/api/check',
      method: 'GET',
      headers: {'Cookie': 'fresh_token=new_value'},
      timeoutMs: 5000,
    );

    expect(resp, 'ok');
    expect(receivedCookie, 'fresh_token=new_value');
  });

  test('buildUrl 对已预编码参数不再进行双重编码', () {
    final rt = getJavascriptRuntime(xhr: false);
    addTearDown(() => rt.dispose());
    rt.evaluate('var global = globalThis; var window = globalThis;');
    rt.evaluate(HikerNetworkHelpersShim.build());
    final res = rt.evaluate(
      "buildUrl('https://drive.quark.cn/1/clouddrive/share/sharepage/detail?pr=ucpro', { stoken: encodeURIComponent('abc/123='), pdir_fid: '' })",
    );
    expect(
      res.stringResult,
      'https://drive.quark.cn/1/clouddrive/share/sharepage/detail?pr=ucpro&stoken=abc%2F123%3D&pdir_fid=',
    );
  });

  test('\$().image() 兼容无参图片缩略图与带回调图片解析', () {
    final rt = getJavascriptRuntime(xhr: false);
    addTearDown(() => rt.dispose());
    rt.evaluate('var global = globalThis; var window = globalThis;');
    rt.evaluate(HikerDslBuilder.getJsDslShim());
    final plain = rt.evaluate(
      "String(\$(\"https://img.example.com/a.jpg\", { cookie: \"c=1\" }).image())",
    );
    expect(plain.stringResult, 'https://img.example.com/a.jpg');

    final withCb = rt.evaluate(
      "String(\$().image(function(pic) { return pic; }, \"https://img.example.com/b.jpg\"))",
    );
    expect(withCb.stringResult, 'https://img.example.com/b.jpg');
  });
}
