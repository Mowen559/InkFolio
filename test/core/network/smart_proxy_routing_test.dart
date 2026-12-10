import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/hiker_curl_proxy_helper.dart';
import 'package:deepcloud_mobile/core/network/smart_http_executor.dart';
import 'package:deepcloud_mobile/core/network/smart_proxy_policy.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_router.dart';

class _ScriptedAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _ScriptedAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

ResponseBody _jsonBody(int status, Map<String, dynamic> data) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  setUp(() {
    LocalMediaProxyRouter.instance.setCapturedProxyForTesting(null);
    LocalMediaProxyRouter.instance.clearCache();
  });

  tearDown(() {
    LocalMediaProxyRouter.instance.setCapturedProxyForTesting(null);
    LocalMediaProxyRouter.instance.clearCache();
  });

  group('SmartProxyPolicy 分级与防重放守卫', () {
    test('准确识别 directOnly / proxyPrefer / adaptive 三层域名', () {
      expect(SmartProxyPolicy.classifyUri(Uri.parse('http://127.0.0.1:8080/a')), SmartProxyTier.directOnly);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://192.168.1.5/api')), SmartProxyTier.directOnly);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://cmd.im/')), SmartProxyTier.directOnly);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://pasteme.tyrantg.com/api/create')), SmartProxyTier.directOnly);

      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://github.com/Mowen559/deepcloud')), SmartProxyTier.proxyPrefer);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://mowen.mcccd.cc.cd/api/v1/community/submit-rule')), SmartProxyTier.proxyPrefer);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://deepcloud-rules-bot.mowen2478.workers.dev/api/v1/community/submit-rule')), SmartProxyTier.proxyPrefer);
      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://api.themoviedb.org/3/movie/1')), SmartProxyTier.proxyPrefer);

      expect(SmartProxyPolicy.classifyUri(Uri.parse('https://unknown-miniapp.example/list')), SmartProxyTier.adaptive);
    });

    test('写请求仅在建连前异常可重放，receiveTimeout / 已有响应严禁重放', () {
      final req = RequestOptions(path: 'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule');
      expect(
        SmartProxyPolicy.canRetryWriteAfterFailure(
          DioException(requestOptions: req, type: DioExceptionType.connectionTimeout),
        ),
        isTrue,
      );
      expect(
        SmartProxyPolicy.canRetryWriteAfterFailure(
          DioException(requestOptions: req, type: DioExceptionType.connectionError, error: const SocketException('refused')),
        ),
        isTrue,
      );
      expect(
        SmartProxyPolicy.canRetryWriteAfterFailure(
          DioException(requestOptions: req, type: DioExceptionType.receiveTimeout),
        ),
        isFalse,
      );
      expect(
        SmartProxyPolicy.canRetryWriteAfterFailure(
          DioException(requestOptions: req, type: DioExceptionType.sendTimeout),
        ),
        isFalse,
      );
      expect(
        SmartProxyPolicy.canRetryWriteAfterFailure(
          DioException(
            requestOptions: req,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: req, statusCode: 500),
          ),
        ),
        isFalse,
      );
    });
  });

  group('LocalMediaProxyRouter 自适应探测、指纹失效与并发合并', () {
    test('refreshSystemProxy 可从 Android 探测读取并因指纹变化自动清缓存', () async {
      await LocalMediaProxyRouter.instance.refreshSystemProxy(
        androidProbeOverride: () async => '127.0.0.1:17899',
      );
      expect(
        LocalMediaProxyRouter.instance.resolveProxyDirective(Uri.parse('https://github.com/a')),
        'PROXY 127.0.0.1:17899',
      );

      LocalMediaProxyRouter.instance.rememberHostRoute('example.org', useProxy: true);
      expect(LocalMediaProxyRouter.instance.getCachedUseProxy('example.org'), isTrue);

      await LocalMediaProxyRouter.instance.refreshSystemProxy(
        androidProbeOverride: () async => null,
      );
      expect(LocalMediaProxyRouter.instance.getCachedUseProxy('example.org'), isNull);
    });

    test('未知域名并发 GET 探测执行 Single-flight 合并且避免重复竞速', () async {
      final router = LocalMediaProxyRouter(directHeadStart: const Duration(milliseconds: 20));
      router.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');

      int raceCalls = 0;
      int directCalls = 0;
      int proxyCalls = 0;

      Future<int> fakeOpen({required bool direct}) async {
        if (direct) {
          directCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return 503;
        }
        proxyCalls++;
        if (proxyCalls == 1) raceCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return 200;
      }

      final uri = Uri.parse('https://concurrent-app.example/feed');
      final results = await Future.wait([
        router.openAdaptive<int>(uri: uri, open: fakeOpen, statusCodeOf: (c) => c, discardResponse: (_) {}),
        router.openAdaptive<int>(uri: uri, open: fakeOpen, statusCodeOf: (c) => c, discardResponse: (_) {}),
        router.openAdaptive<int>(uri: uri, open: fakeOpen, statusCodeOf: (c) => c, discardResponse: (_) {}),
      ]);

      expect(results.every((r) => r.response == 200 && r.usedProxy), isTrue);
      // 仅首个请求发起双路竞速，其余两个等待同域探测完成后直走胜出通道（不重复发起直连撞墙）
      expect(raceCalls, 1);
      expect(directCalls, 1);
      expect(proxyCalls, 3);
    });

    test('缓存直连遭遇 403 拦截时自动反切代理并刷新缓存', () async {
      final router = LocalMediaProxyRouter.instance;
      router.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');
      router.rememberHostRoute('blocked.example', useProxy: false);

      final res = await router.openAdaptive<int>(
        uri: Uri.parse('https://blocked.example/api'),
        open: ({required bool direct}) async => direct ? 403 : 200,
        statusCodeOf: (c) => c,
        discardResponse: (_) {},
      );
      expect(res.response, 200);
      expect(res.usedProxy, isTrue);
      expect(router.getCachedUseProxy('blocked.example'), isTrue);
    });
  });

  group('SmartHttpExecutor 与 Curl 代理辅助器', () {
    test('POST 海外网关首选代理且 receiveTimeout 绝不跨路重放', () async {
      LocalMediaProxyRouter.instance.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');
      int proxyHits = 0;
      int directHits = 0;

      final proxyDio = Dio()
        ..httpClientAdapter = _ScriptedAdapter((opts) async {
          proxyHits++;
          throw DioException(requestOptions: opts, type: DioExceptionType.receiveTimeout);
        });
      final directDio = Dio()
        ..httpClientAdapter = _ScriptedAdapter((opts) async {
          directHits++;
          return _jsonBody(200, {'ok': true});
        });

      await expectLater(
        SmartHttpExecutor.sendRequest(
          url: 'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule',
          method: 'POST',
          data: {'title': 'demo'},
          directDio: directDio,
          proxyDio: proxyDio,
        ),
        throwsA(isA<DioException>().having((e) => e.type, 'type', DioExceptionType.receiveTimeout)),
      );
      expect(proxyHits, 1);
      expect(directHits, 0);
    });

    test('POST 代理端口建连拒绝时允许降级直连一次', () async {
      LocalMediaProxyRouter.instance.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');
      int proxyHits = 0;
      int directHits = 0;

      final proxyDio = Dio()
        ..httpClientAdapter = _ScriptedAdapter((opts) async {
          proxyHits++;
          throw DioException(
            requestOptions: opts,
            type: DioExceptionType.connectionError,
            error: const SocketException('Connection refused'),
          );
        });
      final directDio = Dio()
        ..httpClientAdapter = _ScriptedAdapter((opts) async {
          directHits++;
          return _jsonBody(200, {'success': true});
        });

      final resp = await SmartHttpExecutor.sendRequest(
        url: 'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule',
        method: 'POST',
        data: {'title': 'demo'},
        directDio: directDio,
        proxyDio: proxyDio,
      );
      expect(resp.statusCode, 200);
      expect(proxyHits, 1);
      expect(directHits, 1);
    });

    test('HikerCurlProxyHelper 为海外域名显式注入 --proxy 并清空 NO_PROXY', () {
      LocalMediaProxyRouter.instance.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');

      final ghPlan = HikerCurlProxyHelper.buildAttemptPlan(
        url: 'https://github.com/a/b',
        rawArgs: ['-s', 'https://github.com/a/b'],
      );
      expect(ghPlan.preferProxyFirst, isTrue);
      expect(ghPlan.firstArgs, containsAllInOrder(['--proxy', 'http://127.0.0.1:7897', '--noproxy', '']));
      expect(ghPlan.cleanEnv?.containsKey('NO_PROXY'), isFalse);

      final directPlan = HikerCurlProxyHelper.buildAttemptPlan(
        url: 'https://cmd.im/123',
        rawArgs: ['-s', 'https://cmd.im/123'],
      );
      expect(directPlan.preferProxyFirst, isFalse);
      expect(directPlan.firstArgs, containsAllInOrder(['--noproxy', '*']));
    });
  });
}
