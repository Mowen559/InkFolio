import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';
import 'package:deepcloud_mobile/core/workbench/code_language.dart';
import 'package:deepcloud_mobile/core/workbench/code_sandbox_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_featured_hero_card.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_top_hit_hydrator.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/developer_workbench_tile.dart';
import 'package:deepcloud_mobile/presentation/pages/workbench/code_editor_actions.dart';
import 'package:deepcloud_mobile/presentation/pages/workbench/code_syntax_controller.dart';
import 'package:deepcloud_mobile/presentation/pages/workbench/code_workbench_page.dart';

void main() {
  group('通用中立搜索预览协议升级测试', () {
    test('未标记可播放媒体或自定义文案时，SearchTopHitDetail 默认输出中立低代码文案', () {
      final toolRule = HikerRule(id: 'docs', title: '文档助手', url: 'deepapp://docs', type: 'deep_app');
      final item = RuleItem(
        title: 'Flutter 开发手册',
        url: 'deepdsl://detail',
        extra: {
          'deepAppItem': {
            'title': 'Flutter 开发手册',
            'playlists': [
              {
                'sourceName': '章节',
                'episodes': [
                  {'name': '快速入门', 'url': 'doc://intro'},
                  {'name': '状态管理', 'url': 'doc://state'},
                ],
              },
            ],
          },
        },
      );

      final detail = SearchTopHitHydrator.initialFromItem(item: item, rule: toolRule);
      expect(detail.isPlayable, isFalse);
      expect(detail.effectivePrimaryActionLabel, '立即打开');
      expect(detail.effectiveSubSectionTitle, '快捷入口 · 共 2 项');
      expect(detail.effectiveAllItemsLabel, '全部 2 项');
    });

    testWidgets('SearchFeaturedHeroCard 支持中立卡片标签与 searchPreview 自定义文案覆写', (tester) async {
      final toolRule = HikerRule(id: 'docs', title: '工具仓库', url: 'deepapp://tools', type: 'deep_app');
      final detail = SearchTopHitDetail(
        item: RuleItem(title: 'CLI 工具集'),
        rule: toolRule,
        title: 'CLI 工具集',
        cover: '',
        subtitle: '通用开发辅助',
        description: '支持一键执行脚本与查看手册',
        year: '2026',
        region: '开源',
        badge: 'v2.0',
        rating: 0,
        episodes: const [
          SearchFeaturedEpisode(title: '构建脚本', url: 'cmd://build', index: 0),
          SearchFeaturedEpisode(title: '环境体检', url: 'cmd://doctor', index: 1),
        ],
        isLoadingEpisodes: false,
        needsAsyncHydration: false,
        isPlayable: false,
        customActionLabel: '立即运行',
        customSubSectionTitle: '命令入口 · 共 2 项',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchFeaturedHeroCard(
              detail: detail,
              onOpenDetail: () {},
              onPlayEpisode: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('立即运行'), findsOneWidget);
      expect(find.text('命令入口 · 共 2 项'), findsOneWidget);
      expect(find.text('构建脚本'), findsOneWidget);
      expect(find.text('选集直达'), findsNothing);
    });
  });

  group('代码编译沙箱真实引擎与环境探测测试（零假模拟）', () {
    test('JavaScript 在内置 QuickJS 沙箱真实运行并捕获 console 输出、返回值与真实异常', () async {
      final okRes = await CodeSandboxRunner.execute(
        language: CodeLanguage.javascript,
        code: 'console.log("hello", 6 * 7); 100 + 23;',
        config: const CodeEnvironmentConfig(),
      );
      expect(okRes.success, isTrue);
      expect(okRes.exitCode, 0);
      expect(okRes.stdout, contains('hello 42'));
      expect(okRes.returnValue, '123');

      final errRes = await CodeSandboxRunner.execute(
        language: CodeLanguage.javascript,
        code: 'throw new Error("boom_real_error");',
        config: const CodeEnvironmentConfig(),
      );
      expect(errRes.success, isFalse);
      expect(errRes.exitCode, 1);
      expect(errRes.stderr, contains('boom_real_error'));
    });

    test('配置不存在的编译器路径时绝不伪造成功输出，诚实返回 missingEnvironment', () async {
      final res = await CodeSandboxRunner.execute(
        language: CodeLanguage.java,
        code: 'public class Main { public static void main(String[] a) { System.out.println("ok"); } }',
        config: const CodeEnvironmentConfig(javacPath: '__definitely_missing_javac_bin__'),
      );
      expect(res.success, isFalse);
      expect(res.missingEnvironment, isTrue);
      expect(res.exitCode, 127);
    });

    test('配置远端 Runner URL 时走真实 HTTP 请求回传 stdout/stderr/exitCode', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockRunnerAdapter((req) {
        final payload = jsonDecode(utf8.decode(req.body)) as Map<String, dynamic>;
        expect(payload['language'], 'go');
        return {
          'stdout': 'Go remote OK\n',
          'stderr': '',
          'exitCode': 0,
          'durationMs': 42,
        };
      });

      final res = await CodeSandboxRunner.execute(
        language: CodeLanguage.go,
        code: 'package main\nfunc main(){}',
        config: const CodeEnvironmentConfig(
          remoteRunnerUrl: 'https://runner.example.com/exec',
          remoteRunnerToken: 'secret-tok',
          preferRemoteForCli: true,
        ),
        customDio: dio,
      );
      expect(res.success, isTrue);
      expect(res.stdout, contains('Go remote OK'));
      expect(res.exitCode, 0);
    });

    testWidgets('CodeWorkbenchPage 展示 5 种语言标签、真运行 JS 并将真实输出打印到调试面板', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.light,
            inputDecorationTheme: const InputDecorationTheme(filled: true, fillColor: Colors.white),
          ),
          home: Scaffold(
            body: CodeWorkbenchPage(
              initialConfig: const CodeEnvironmentConfig(),
              initialProbes: const {
                CodeLanguage.javascript: ToolchainProbeResult(
                  language: CodeLanguage.javascript,
                  availableLocally: true,
                  resolvedBinary: 'QuickJS / JSC (内置)',
                  versionText: 'ES2020+',
                  diagnosticNote: '可用',
                ),
              },
              onOpenImport: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('代码编译工作台'), findsOneWidget);
      expect(find.text('Project'), findsOneWidget);
      expect(find.text('main.js'), findsWidgets);
      expect(find.text('index.html'), findsWidgets);
      expect(find.text('main.py'), findsWidgets);
      expect(find.text('main.go'), findsWidgets);
      expect(find.text('Main.java'), findsWidgets);
      expect(find.text('导入规则/小程序'), findsOneWidget);
      expect(find.text('UTF-8'), findsOneWidget);
      expect(find.textContaining('Ln 1, Col 1'), findsOneWidget);

      await tester.tap(find.text('编译运行'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Fib(10) = 55'), findsOneWidget);
      expect(find.text('环境配置'), findsOneWidget);

      final editorField = tester.widget<TextField>(find.byType(TextField));
      expect(editorField.decoration?.fillColor, const Color(0xFF1E1F22));
      expect(editorField.style?.color, const Color(0xFFDFE1E5));
    });

    testWidgets('CodeWorkbenchPage 手机窄屏默认隐藏侧栏抽屉、支持文件树抽屉切换与软键盘紧凑高度零溢出',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true).copyWith(
            inputDecorationTheme: const InputDecorationTheme(
              filled: true,
              fillColor: Color(0xFFFFFFFF),
            ),
          ),
          home: CodeWorkbenchPage(
            onOpenImport: () {},
            initialProbes: const {
              CodeLanguage.javascript: ToolchainProbeResult(
                language: CodeLanguage.javascript,
                availableLocally: true,
                resolvedBinary: 'embedded://quickjs',
                versionText: 'QuickJS',
                diagnosticNote: '内置引擎',
              ),
              CodeLanguage.java: ToolchainProbeResult(
                language: CodeLanguage.java,
                availableLocally: false,
                resolvedBinary: '',
                versionText: '',
                diagnosticNote: '移动端需远程沙箱',
              ),
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 手机端默认收起项目侧栏，保证编辑器满宽且无溢出
      expect(tester.takeException(), isNull);
      expect(find.text('Project'), findsNothing);

      // 点击顶部项目文件夹图标打开抽屉，选择 Main.java 切换并自动收起抽屉
      await tester.tap(find.byIcon(Icons.folder_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Project'), findsOneWidget);

      await tester.tap(find.text('Main.java').last);
      await tester.pumpAndSettle();
      expect(find.text('Project'), findsNothing);
      expect(find.text('Java'), findsWidgets);

      // 切回 main.js 真运行 QuickJS
      await tester.tap(find.text('main.js').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编译运行'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fib(10) = 55'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 模拟手机软键盘弹出后的极窄高度 (390x340)：自动折叠底部控制台、零溢出
      tester.view.physicalSize = const Size(390, 340);
      await tester.pumpAndSettle();
      expect(find.text('Run: main.js'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DeveloperWorkbenchTile 可从设置页打开 CodeWorkbenchPage', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: DeveloperWorkbenchTile(isDark: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('代码编译工作台 (IDE)'), findsOneWidget);
      await tester.tap(find.text('代码编译工作台 (IDE)'));
      await tester.pumpAndSettle();

      expect(find.byType(CodeWorkbenchPage), findsOneWidget);
      expect(find.text('编译运行'), findsOneWidget);
    });

    test('CodeEditorActions 支持缩进格式化与精准查找替换', () {
      final formatted = CodeEditorActions.formatCode(
        'function f() {\nconst a = 1;\nif (a > 0) {\nreturn a;\n}\n}',
        CodeLanguage.javascript,
      );
      expect(
        formatted,
        'function f() {\n  const a = 1;\n  if (a > 0) {\n    return a;\n  }\n}',
      );

      final ctrl = CodeSyntaxController(
        language: CodeLanguage.javascript,
        text: 'let foo = 1; let bar = foo + foo;',
      );
      final left = CodeEditorActions.replaceCurrent(ctrl, 'foo', 'baz', 0);
      expect(left, 2);
      expect(ctrl.text, 'let baz = 1; let bar = foo + foo;');

      final total = CodeEditorActions.replaceAll(ctrl, 'foo', 'qux');
      expect(total, 2);
      expect(ctrl.text, 'let baz = 1; let bar = qux + qux;');
      ctrl.dispose();
    });

    testWidgets('CodeWorkbenchPage 渲染查找替换栏、快捷符号条并可执行全部替换', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: CodeWorkbenchPage(
            initialConfig: CodeEnvironmentConfig(),
            initialProbes: {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 快捷符号栏存在
      expect(find.text('Tab'), findsOneWidget);
      expect(find.text('{}'), findsOneWidget);

      // 打开查找与替换栏
      await tester.tap(find.byTooltip('查找与替换'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('workbench_find_input')), 'console');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('workbench_replace_input')), 'logger');
      await tester.pumpAndSettle();

      await tester.tap(find.text('全部替换'));
      await tester.pumpAndSettle();

      expect(find.textContaining('已替换'), findsOneWidget);
    });
  });
}

class _MockRunnerAdapter implements HttpClientAdapter {
  final Map<String, dynamic> Function(({Uri uri, List<int> body})) handler;
  _MockRunnerAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = utf8.encode(jsonEncode(options.data));
    final body = handler((uri: options.uri, body: bytes));
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
