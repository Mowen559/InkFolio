import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/rule_repo_contribution_service.dart';
import 'package:deepcloud_mobile/core/market/rule_repo_github_direct_helper.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_repo_share_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    RuleRepoGithubDirectHelper.testMemoryToken = '';
  });

  tearDown(() {
    RuleRepoGithubDirectHelper.testMemoryToken = null;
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

      expect(
        RuleRepoContributionService.gatewayUrls,
        [
          'https://mowen.mcccd.cc.cd/api/v1/community/submit-rule',
          'https://deepcloud-rules-bot.mowen2478.workers.dev/api/v1/community/submit-rule',
        ],
      );

      // 网关异常时降级为 IssueOps 链接，且不向用户透传原始 DioException 或仓库名称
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
      expect(fallback.message, isNot(contains('DioException')));
      expect(fallback.message, isNot(contains('GitHub')));
      expect(fallback.message, isNot(contains('cloudcat223')));
    });

    testWidgets('RuleRepoShareDialog 自动预填用户名且校验简短说明必填', (tester) async {
      final rule = HikerRule(id: 'd1', title: '纯净工具', url: 'deepapp://d1', type: 'deep_app', version: '1');

      // 1. 未登录时预填“匿名用户”
      CloudAuthService.instance.setSessionForTesting(loggedIn: false, username: '');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: RuleRepoShareDialog(rule: rule))));
      expect(find.text('分享到规则仓库'), findsOneWidget);
      expect(find.text('当前规则：纯净工具'), findsOneWidget);
      expect(find.textContaining('cloudcat223'), findsNothing);
      expect(find.textContaining('deepcloud-rules'), findsNothing);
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

    testWidgets('RuleRepoShareDialog 结果态在窄屏下展示水平并排按钮与 PR 卡片且无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text']?.toString();
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final rule = HikerRule(id: 'd2', title: '纯净工具', url: 'deepapp://d2', type: 'deep_app', version: '1');
      const result = RuleRepoSubmissionResult(
        success: true,
        isFallback: false,
        prNumber: 21,
        prUrl: 'https://github.com/cloudcat223/deepcloud-rules/pull/21',
        message: '🎉 成功创建社区 Pull Request #21！已交由自动化流水线接管。',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RuleRepoShareDialog(rule: rule, initialResult: result),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已提交至规则仓库审核队列'), findsOneWidget);
      expect(find.text('成功创建社区 Pull Request #21！已交由自动化流水线接管。'), findsOneWidget);
      expect(find.text('社区审核单 #21'), findsOneWidget);
      expect(find.text('审核队列中'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);
      expect(find.text('查看 PR'), findsOneWidget);
      expect(find.text('完成'), findsOneWidget);
      expect(find.textContaining('cloudcat223'), findsNothing);
      expect(find.textContaining('github.com'), findsNothing);

      // 验证「查看 PR」与「完成」处于同一水平行（Y 坐标一致）
      final prCenter = tester.getCenter(find.text('查看 PR'));
      final doneCenter = tester.getCenter(find.text('完成'));
      expect((prCenter.dy - doneCenter.dy).abs(), lessThan(2.0));
      expect(prCenter.dx, lessThan(doneCenter.dx));

      // 点击「复制链接」后切换为「已复制」并弹出提示
      await tester.tap(find.text('复制链接'));
      await tester.pumpAndSettle();
      expect(copiedText, result.prUrl);
      expect(find.text('已复制'), findsOneWidget);
      expect(find.text('已复制投递链接'), findsOneWidget);
    });

    testWidgets('RuleSingleShareSheet 不再展示「分享到仓库 / 提交到规则仓库」入口', (tester) async {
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
      expect(find.text('提交到规则仓库'), findsNothing);
      expect(find.text('分享到仓库'), findsNothing);
      expect(find.text('提交到社区规则仓库供订阅使用'), findsNothing);
    });

    test('超长规则 (>3000 字符) 降级自动走云中继托管，不截断 JSON 且免手动粘贴', () async {
      final hugeCode = 'js:\n// ${'x' * 4200}\nsetResult([]);';
      final hugeRule = HikerRule(
        id: 'icon_big',
        title: '应用图标库',
        url: 'hiker://empty',
        author: '灵梦',
        version: '1',
        type: 'tool',
        findRule: hugeCode,
      );
      final failDio = Dio()..httpClientAdapter = _FailingAdapter();
      var uploadedContent = '';

      final res = await RuleRepoContributionService.instance.submitRule(
        rule: hugeRule,
        category: 'tool',
        version: '1',
        description: '大体积规则免粘贴投递',
        contributorName: '灵梦',
        customDio: failDio,
        customPasteUploader: (content) async {
          uploadedContent = content;
          return '云6oooole/xxxxxx/bflgd6rbjlaqco3m';
        },
      );

      expect(res.success, isTrue);
      expect(res.isFallback, isTrue);
      expect(res.requiresManualPaste, isFalse);
      expect(uploadedContent.length, greaterThan(3000));
      expect(jsonDecode(uploadedContent)['title'], '应用图标库');

      final issueUri = Uri.parse(res.prUrl!);
      final decodedBody = issueUri.queryParameters['body'] ?? '';
      expect(decodedBody, contains('https://pasteme.tyrantg.com/api/getContent/bflgd6rbjlaqco3m'));
      expect(decodedBody, isNot(contains('```json')));
    });

    test('个人仓库 Token 直提 PR 与中文防撞车 slug 生成', () async {
      final s1 = RuleRepoGithubDirectHelper.buildDeterministicSlug(category: 'tool', title: '应用图标库', author: '灵梦');
      final s2 = RuleRepoGithubDirectHelper.buildDeterministicSlug(category: 'tool', title: '应用商店', author: '灵梦');
      expect(s1, isNot(equals(s2)));
      expect(s1, startsWith('rule-'));

      final calls = <String>[];
      final directDio = Dio()
        ..httpClientAdapter = _PathRouterAdapter((method, path, body) {
          calls.add('$method $path');
          if (method == 'GET' && path.endsWith('/git/ref/heads/main')) {
            return (200, {'object': {'sha': 'base_sha_123'}});
          }
          if (method == 'POST' && path.endsWith('/git/refs')) {
            return (201, {'ref': 'refs/heads/submit/x'});
          }
          if (method == 'GET' && path.contains('/contents/')) {
            return (404, {'message': 'Not Found'});
          }
          if (method == 'PUT' && path.contains('/contents/')) {
            return (201, {'content': {'sha': 'new_sha'}});
          }
          if (method == 'POST' && path.endsWith('/pulls')) {
            return (201, {'number': 99, 'html_url': 'https://github.com/cloudcat223/deepcloud-rules/pull/99'});
          }
          return (404, {'message': 'unexpected'});
        });

      final rule = HikerRule(id: 'd3', title: '应用图标库', url: 'hiker://empty', author: '灵梦', version: '1', type: 'tool');
      final res = await RuleRepoContributionService.instance.submitRule(
        rule: rule,
        category: 'tool',
        version: '1',
        description: '直提 PR 验证',
        contributorName: '灵梦',
        personalToken: 'ghp_test_123456',
        customDio: directDio,
      );

      expect(res.success, isTrue);
      expect(res.isFallback, isFalse);
      expect(res.prNumber, 99);
      expect(res.prUrl, 'https://github.com/cloudcat223/deepcloud-rules/pull/99');
      expect(calls.any((c) => c.startsWith('POST /repos/cloudcat223/deepcloud-rules/pulls')), isTrue);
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

class _PathRouterAdapter implements HttpClientAdapter {
  final (int, Map<String, dynamic>) Function(String method, String path, dynamic body) handler;
  _PathRouterAdapter(this.handler);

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
    final raw = chunks.isEmpty ? null : jsonDecode(utf8.decode(chunks));
    final (status, body) = handler(options.method, options.uri.path, raw);
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );
  }

  @override
  void close({bool force = false}) {}
}
