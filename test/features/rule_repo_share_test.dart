import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/rule_repo_contribution_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_repo_share_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CloudAuthService.instance.setSessionForTesting(
      token: '',
      userId: '',
      username: '',
      loggedIn: false,
    );
  });

  group('分享到规则仓库服务与弹窗测试', () {
    test('未登录回退匿名用户，已登录自动填充当前用户名', () {
      CloudAuthService.instance.setSessionForTesting(
        token: '',
        userId: '',
        username: '',
        loggedIn: false,
      );
      expect(RuleRepoContributionService.resolveDefaultContributor(), '匿名用户');

      CloudAuthService.instance.setSessionForTesting(
        token: 'tok',
        userId: 'u_1',
        username: 'mowen_dev',
        loggedIn: true,
      );
      expect(RuleRepoContributionService.resolveDefaultContributor(), 'mowen_dev');
    });

    test('submitRule 校验必填简短说明并正确投递至网关 / 降级 IssueOps', () async {
      final rule = HikerRule(
        id: 'r1',
        title: '测试规则',
        url: 'https://example.com',
        author: 'tester',
        version: '2',
        group: '影视',
      );

      await expectLater(
        RuleRepoContributionService.instance.submitRule(
          rule: rule,
          category: 'video',
          version: '2',
          description: '   ',
          contributorName: '匿名用户',
        ),
        throwsArgumentError,
      );

      Map<String, dynamic>? captured;
      final okDio = Dio()
        ..httpClientAdapter = _FakeJsonAdapter((req) {
          captured = jsonDecode(utf8.decode(req.body)) as Map<String, dynamic>;
          return {
            'success': true,
            'prNumber': 88,
            'prUrl': 'https://github.com/cloudcat223/deepcloud-rules/pull/88',
            'message': 'PR 创建成功',
          };
        });

      final res = await RuleRepoContributionService.instance.submitRule(
        rule: rule,
        category: 'video',
        version: '2',
        description: '修复首页解析逻辑',
        contributorName: '',
        customDio: okDio,
      );
      expect(res.success, isTrue);
      expect(res.isFallback, isFalse);
      expect(res.prNumber, 88);
      expect(captured?['contributorName'], '匿名用户');
      expect(captured?['description'], '修复首页解析逻辑');
      expect(captured?['targetRepo'], 'cloudcat223/deepcloud-rules');

      // 网关异常时降级为 GitHub IssueOps 链接
      final failDio = Dio()..httpClientAdapter = _FailingAdapter();
      final fallback = await RuleRepoContributionService.instance.submitRule(
        rule: rule,
        category: 'video',
        version: '2',
        description: '离线降级投递测试',
        contributorName: 'alice',
        customDio: failDio,
      );
      expect(fallback.success, isTrue);
      expect(fallback.isFallback, isTrue);
      expect(fallback.prUrl, startsWith('https://github.com/cloudcat223/deepcloud-rules/issues/new'));
    });

    testWidgets('RuleRepoShareDialog 自动预填用户名且校验简短说明必填', (tester) async {
      final rule = HikerRule(id: 'd1', title: '纯净工具', url: 'deepapp://d1', type: 'deep_app', version: '1');

      // 1. 未登录时预填“匿名用户”
      CloudAuthService.instance.setSessionForTesting(loggedIn: false, username: '');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: RuleRepoShareDialog(rule: rule))));
      expect(find.text('分享到规则仓库'), findsOneWidget);
      expect(find.widgetWithText(TextField, '匿名用户'), findsOneWidget);

      // 不填简短说明直接点击提交，触发校验错误
      await tester.tap(find.text('提交分享'));
      await tester.pumpAndSettle();
      expect(find.text('请填写简短说明'), findsOneWidget);

      // 2. 已登录时预填登录用户名
      CloudAuthService.instance.setSessionForTesting(loggedIn: true, username: 'sea_user');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RuleRepoShareDialog(key: const ValueKey('logged_in'), rule: rule)),
        ),
      );
      expect(find.widgetWithText(TextField, 'sea_user'), findsOneWidget);
    });

    testWidgets('RuleSingleShareSheet 展示「分享到规则仓库」入口', (tester) async {
      final rule = HikerRule(id: 'r2', title: '示例规则', url: 'https://example.com');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => RuleSingleShareSheet.show(
                  context: ctx,
                  rule: rule,
                  onCopyCloudShortCommand: () {},
                ),
                child: const Text('打开分享'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开分享'));
      await tester.pumpAndSettle();
      expect(find.text('分享到规则仓库'), findsOneWidget);
    });
  });
}

class _FakeJsonAdapter implements HttpClientAdapter {
  final Map<String, dynamic> Function(_MockReq req) handler;
  _FakeJsonAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final c in requestStream) {
        chunks.addAll(c);
      }
    }
    final payload = handler(_MockReq(Uint8List.fromList(chunks)));
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FailingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException(requestOptions: options, message: 'network unreachable');
  }

  @override
  void close({bool force = false}) {}
}

class _MockReq {
  final Uint8List body;
  _MockReq(this.body);
}
