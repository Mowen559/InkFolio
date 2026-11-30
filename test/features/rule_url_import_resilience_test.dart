import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/market/import/rule_text_resolver.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/network/resilient_dns_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('规则直链口令 (rule:// / home_rule_url) 高可用拉取与诊断透传测试', () {
    tearDown(() {
      RuleTextResolver.testTextFetcher = null;
      ResilientDnsResolver.clearCache();
      ResilientDnsResolver.customDohLookup = null;
    });

    test('1. rule://<Base64(￥home_rule_url￥...)> 通过本地 HTTP 服务完整解包出规则对象', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      try {
        server.listen((req) async {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
          req.response.write(jsonEncode({
            'title': '万万音乐',
            'author': 'wwyy.top + auto',
            'version': 202611245,
            'type': 'music',
            'url': 'hiker://empty',
            'col_type': 'movie_3',
            'group': '⑥音乐',
            'find_rule': 'js:setResult([])',
          }));
          await req.response.close();
        });

        final rawShare =
            '海阔视界首页频道规则【万万音乐】￥home_rule_url￥http://127.0.0.1:${server.port}/rulelist.json?id=g4i4ib';
        final cmd = 'rule://${base64Encode(utf8.encode(rawShare))}';

        final rules = await RuleTextResolver.resolveRulesFromText(cmd);
        expect(rules.length, 1);
        expect(rules.first.title, '万万音乐');
        expect(rules.first.group, '⑥音乐');
        expect(rules.first.type, 'music');
      } finally {
        await server.close(force: true);
      }
    });

    test('2. 真实复现口令 Base64 解码与 home_rule_url 提取完整链路', () async {
      const realCmd =
          'rule://5rW36ZiU6KeG55WM6aaW6aG16aKR6YGT6KeE5YiZ44CQ5LiH5LiH6Z+z5LmQ44CR77+laG9tZV9ydWxlX3VybO+/pWh0dHBzOi8vaGthcGkuNGttLnF6ei5pby9ydWxlbGlzdC5qc29uP2lkPWc0aTRpYg==';
      String? capturedUrl;
      RuleTextResolver.testTextFetcher = (url) async {
        capturedUrl = url;
        return (
          body: jsonEncode({
            'title': '万万音乐',
            'url': 'hiker://empty',
            'find_rule': 'js:setResult([])',
            'group': '⑥音乐',
          }),
          statusCode: 200,
          error: null,
        );
      };

      final rules = await RuleTextResolver.resolveRulesFromText(realCmd);
      expect(capturedUrl, 'https://hkapi.4km.qzz.io/rulelist.json?id=g4i4ib');
      expect(rules.single.title, '万万音乐');
    });

    test('3. 直链下载失败或返回 HTTP 403/502 时，必须透传具体诊断原因而非空洞提示', () async {
      const realCmd =
          'rule://5rW36ZiU6KeG55WM6aaW6aG16aKR6YGT6KeE5YiZ44CQ5LiH5LiH6Z+z5LmQ44CR77+laG9tZV9ydWxlX3VybO+/pWh0dHBzOi8vaGthcGkuNGttLnF6ei5pby9ydWxlbGlzdC5qc29uP2lkPWc0aTRpYg==';

      RuleTextResolver.testTextFetcher = (url) async => (
            body: '',
            statusCode: null,
            error: 'TLS 握手失败',
          );

      await expectLater(
        RuleTextResolver.resolveRulesFromText(realCmd),
        throwsA(
          predicate<Object>(
            (e) =>
                e.toString().contains('未能从规则直链下载到有效规则内容') &&
                e.toString().contains('TLS 握手失败') &&
                e.toString().contains('https://hkapi.4km.qzz.io/rulelist.json?id=g4i4ib'),
          ),
        ),
      );

      RuleTextResolver.testTextFetcher = (url) async => (
            body: '<html><body>403 Forbidden</body></html>',
            statusCode: 403,
            error: null,
          );

      await expectLater(
        RuleTextResolver.resolveRulesFromText(realCmd),
        throwsA(
          predicate<Object>(
            (e) =>
                e.toString().contains('未能从规则直链下载到有效规则内容') &&
                e.toString().contains('HTTP 403'),
          ),
        ),
      );
    });

    test('4. AppHttpClient.fetchTextDetailed 在不可达端口快速返回结构化网络错误诊断', () async {
      final res = await AppHttpClient.instance.fetchTextDetailed(
        'http://127.0.0.1:1/rulelist.json',
        timeoutMs: 2500,
        silent: true,
      );
      expect(res.body, isEmpty);
      expect(res.error, isNotNull);
      expect(res.error!.isNotEmpty, isTrue);
    });
  });
}
