import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_role_dispatcher.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/pages/market_page.dart';

void main() {
  group('空白客户端缺角色引导与商店直达', () {
    setUp(() {
      ContributionRegistry.instance.resetAllForTest();
      DslRoleDispatcher.resetMissingRolePromptsForTest();
    });

    tearDown(() {
      ContributionRegistry.instance.resetAllForTest();
      DslRoleDispatcher.resetMissingRolePromptsForTest();
    });

    testWidgets('交互触发 callRole 缺提供方时保持 fallback 并弹出前往市场安装引导（会话去重）', (tester) async {
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'shell-demo', 'name': '影客测试', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'loadTracking': {
            'steps': [
              {'op': 'callRole', 'role': 'tracker-provider', 'pipeline': 'loadTracking', 'fallback': []},
            ],
          },
          'toggleTrack': {
            'steps': [
              {
                'op': 'callRole',
                'role': 'tracker-provider',
                'pipeline': 'toggleTrack',
                'fallback': {'tracked': false},
              },
            ],
          },
        },
        'pages': {
          'home': {'title': '首页', 'root': {'id': 'p', 'type': 'Page', 'children': []}},
        },
      });

      final exec = DslActionExecutor(pipelineExecutor: DslIsolateExecutor());
      late BuildContext capturedCtx;
      Map<String, dynamic> state = {};

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      // 1) 静默 load* 管道不弹出打扰提示
      await exec.executeActions(
        actions: const [
          {'type': 'fetchPipeline', 'pipeline': 'loadTracking', 'assignTo': 'state.tracking'},
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        uiContext: capturedCtx,
        onStateUpdated: (s) => state = s,
        onNavigate: (_, __) {},
      );
      await tester.pump();
      expect(find.text('前往市场安装'), findsNothing);

      // 2) 用户交互触发 toggleTrack 缺角色时返回 fallback 且弹出 SnackBar 引导
      await exec.executeActions(
        actions: const [
          {'type': 'fetchPipeline', 'pipeline': 'toggleTrack', 'assignTo': 'state.trackState'},
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        uiContext: capturedCtx,
        onStateUpdated: (s) => state = s,
        onNavigate: (_, __) {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect((state['trackState'] as Map)['tracked'], isFalse);
      expect(find.text('尚未安装「剧集追更服务」，部分功能已降级'), findsOneWidget);
      expect(find.text('前往市场安装'), findsOneWidget);

      await tester.tap(find.text('前往市场安装'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(MarketPage), findsOneWidget);
    });
  });
}
