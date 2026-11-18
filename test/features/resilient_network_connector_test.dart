import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/resilient_dns_resolver.dart';
import 'package:deepcloud_mobile/core/network/resilient_http_connector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('通用高可用网络调度解耦 (ResilientDnsResolver & ResilientHttpConnector) 测试', () {
    setUp(() {
      ResilientDnsResolver.clearCache();
      ResilientDnsResolver.customDohLookup = null;
    });

    tearDown(() {
      ResilientDnsResolver.clearCache();
      ResilientDnsResolver.customDohLookup = null;
    });

    test('1. parseDohJsonResponse 精准跳过 CNAME 并过滤污染/私网 IP，仅保留公网 IPv4', () {
      const sampleDohJson = '''
      {
        "Status": 0,
        "Answer": [
          {"name": "demo.example.com.", "type": 5, "data": "cdn.example.net."},
          {"name": "cdn.example.net.", "type": 1, "data": "127.0.0.1"},
          {"name": "cdn.example.net.", "type": 1, "data": "0.0.0.0"},
          {"name": "cdn.example.net.", "type": 1, "data": "192.168.1.5"},
          {"name": "cdn.example.net.", "type": 1, "data": "185.216.116.26"},
          {"name": "cdn.example.net.", "type": 1, "data": "185.216.116.26"},
          {"name": "cdn.example.net.", "type": 1, "data": "104.21.45.88"}
        ]
      }
      ''';

      final ips = ResilientDnsResolver.parseDohJsonResponse(sampleDohJson);
      expect(ips, ['185.216.116.26', '104.21.45.88']);
    });

    test('2. 死节点黑名单与优选健康 IP 缓存闭环', () async {
      const host = 'cdn-multi.example.org';
      ResilientDnsResolver.customDohLookup = (_, __) async => [
            '185.216.116.56',
            '185.216.116.26',
          ];

      // 标记 .56 为超时死节点，候选列表应自动剔除死节点只剩健康节点 .26
      ResilientDnsResolver.markDeadIp(host, '185.216.116.56');
      expect(ResilientDnsResolver.isDeadIp(host, '185.216.116.56'), isTrue);

      final candidates = await ResilientDnsResolver.resolveCandidateIpv4s(host);
      expect(candidates, ['185.216.116.26']);

      // 记住健康 IP 后可直接命中，再次标记死亡时应自动清除
      ResilientDnsResolver.rememberHealthyIp(host, '185.216.116.26');
      expect(ResilientDnsResolver.getPreferredHealthyIp(host), '185.216.116.26');

      ResilientDnsResolver.markDeadIp(host, '185.216.116.26');
      expect(ResilientDnsResolver.getPreferredHealthyIp(host), isNull);
    });

    test('3. ResilientHttpConnector 正常本地请求秒连，且严格遵守总超时预算不雪崩', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      try {
        server.listen((req) async {
          req.response.write('RESILIENT_OK');
          await req.response.close();
        });

        final okResp = await ResilientHttpConnector.send(
          uri: Uri.parse('http://127.0.0.1:${server.port}/ok'),
          method: 'GET',
          headers: const {'User-Agent': 'DeepCloudTest/1.0'},
          bodyBytes: null,
          totalTimeout: const Duration(seconds: 5),
          followRedirects: true,
        );
        expect(okResp, isNotNull);
        expect(okResp!.statusCode, 200);
        expect(String.fromCharCodes(okResp.bytes), 'RESILIENT_OK');

        // 模拟不可达端口：总预算 2.5s 内快速失败，绝不拖延至 27s
        final watch = Stopwatch()..start();
        final failResp = await ResilientHttpConnector.send(
          uri: Uri.parse('http://127.0.0.1:1/unreachable'),
          method: 'GET',
          headers: const {},
          bodyBytes: null,
          totalTimeout: const Duration(milliseconds: 2500),
          followRedirects: true,
        );
        watch.stop();
        expect(failResp, isNull);
        expect(watch.elapsed.inSeconds, lessThanOrEqualTo(4));
      } finally {
        await server.close(force: true);
      }
    });
  });
}
