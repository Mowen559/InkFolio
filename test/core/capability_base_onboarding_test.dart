import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_onboarding_service.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/toolkits/capability_base_onboarding_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Capability Base Onboarding Service & Wizard (P1-B)', () {
    final mem = <String, String>{};

    setUp(() {
      mem.clear();
      CapabilityBaseOnboardingService.instance.resetForTesting();
      CapabilityBaseOnboardingService.instance.bindPersistenceForTesting(
        read: (k) async => mem[k],
        write: (k, v) async => mem[k] = v,
      );
    });

    tearDown(() {
      CapabilityBaseOnboardingService.instance.resetForTesting();
    });

    test('2.1 首次提示、跳过持久化与手动清除重开状态正确', () async {
      final svc = CapabilityBaseOnboardingService.instance;
      expect(await svc.shouldPromptAfterInstall('tool:zhenyin-music'), isTrue);

      await svc.markOnboarded('tool:zhenyin-music', skipped: true);
      expect(await svc.shouldPromptAfterInstall('zhenyin-music'), isFalse);
      expect(svc.isSkippedSync('zhenyin-music'), isTrue);
      expect(
          await svc.shouldPromptAfterInstall('zhenyin-music', guideVersion: 2),
          isTrue);
      await svc.markOnboarded('zhenyin-music', guideVersion: 2);
      expect(
          await svc.shouldPromptAfterInstall('zhenyin-music', guideVersion: 2),
          isFalse);
      expect(
          await svc.shouldPromptAfterInstall('zhenyin-music', guideVersion: 3),
          isTrue);

      svc.resetForTesting();
      svc.bindPersistenceForTesting(
          read: (k) async => mem[k], write: (k, v) async => mem[k] = v);
      expect(
          await svc.shouldPromptAfterInstall('zhenyin-music', guideVersion: 2),
          isFalse);

      await svc.clearKey('zhenyin-music');
      expect(await svc.shouldPromptAfterInstall('zhenyin-music'), isTrue);
    });

    test('3.1 旧记录迁移为兼容状态，新版向导仍可提示', () async {
      mem[CapabilityBaseOnboardingService.legacyStorageKey] = jsonEncode({
        'completedKeys': ['legacy-done'],
        'skippedKeys': ['legacy-skip'],
      });
      final svc = CapabilityBaseOnboardingService.instance;

      expect(await svc.shouldPromptAfterInstall('legacy-done', guideVersion: 0),
          isFalse);
      expect(await svc.shouldPromptAfterInstall('legacy-done', guideVersion: 3),
          isTrue);
      expect(await svc.shouldPromptAfterInstall('legacy-skip', guideVersion: 0),
          isFalse);
      expect(await svc.shouldPromptAfterInstall('legacy-skip', guideVersion: 3),
          isTrue);
      expect(mem[CapabilityBaseOnboardingService.storageKey],
          contains('legacyCompletedKeys'));
    });

    testWidgets('2.2 只在清单声明步骤显示并触发环境探测与本地导入', (tester) async {
      var openedWorkbench = false;
      var probeCalls = 0;
      const fakeReport = RuntimeEnvReport(
        platform: 'windows',
        checkedAtMs: 1,
        items: [
          RuntimeEnvItem(
              id: 'quickjs',
              name: 'QuickJS',
              category: 'js',
              available: true,
              requiredFor: '规则'),
          RuntimeEnvItem(
              id: 'python',
              name: 'Python',
              category: 'py',
              available: false,
              requiredFor: '脚本'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  showDialog<bool>(
                    context: ctx,
                    builder: (_) => CapabilityBaseOnboardingDialog(
                      capabilityKey: 'zhenyin-music',
                      title: '枕音音乐底座',
                      roles: const ['audio-resolver'],
                      rule: HikerRule(
                        id: 'zhenyin-music',
                        title: '枕音音乐底座',
                        url: 'deepapp://zhenyin-music',
                        type: 'deep_app',
                        sourceJson: jsonEncode({
                          'kind': 'DeepApp',
                          'app': {
                            'onboardingGuide': {
                              'version': 2,
                              'title': '音乐服务快速开始',
                              'summary': '先确认环境，再导入自选资源。',
                              'steps': [
                                {
                                  'title': '检测环境',
                                  'description': '检查本机音乐解析所需的运行环境。',
                                  'checklist': ['确认当前设备'],
                                  'actionId': 'probe-runtime',
                                },
                                {
                                  'title': '导入资源',
                                  'description': '选择需要使用的本地资源。',
                                  'actionId': 'import-local-resources',
                                },
                                {
                                  'title': '开始使用',
                                  'description': '打开底座继续操作。',
                                  'actionId': 'open-capability',
                                },
                              ],
                            },
                          },
                        }),
                      ),
                      probeEnvOverride: () async {
                        probeCalls++;
                        return fakeReport;
                      },
                      pickFilesOverride: () async =>
                          const LocalResourceImportSummary(
                              importedResources: 2),
                      onOpenWorkbench: () => openedWorkbench = true,
                    ),
                  );
                },
                child: const Text('OpenWizard'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenWizard'));
      await tester.pumpAndSettle();

      expect(find.text('1. 检测环境'), findsOneWidget);
      expect(find.textContaining('音乐服务快速开始'), findsOneWidget);
      expect(probeCalls, 0);
      expect(find.text('检测运行环境'), findsOneWidget);

      await tester.tap(find.text('检测运行环境'));
      await tester.pumpAndSettle();
      expect(probeCalls, 1);
      expect(find.text('QuickJS (已就绪)'), findsOneWidget);
      expect(find.text('Python (未配置)'), findsOneWidget);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('2. 导入资源'), findsOneWidget);
      expect(find.text('检测运行环境'), findsNothing);

      await tester.tap(find.text('导入本地源文件'));
      await tester.pumpAndSettle();
      expect(find.textContaining('资源/直播 2 项'), findsOneWidget);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('进入能力'));
      await tester.pumpAndSettle();

      expect(openedWorkbench, isTrue);
      expect(
          await CapabilityBaseOnboardingService.instance
              .shouldPromptAfterInstall('zhenyin-music', guideVersion: 2),
          isFalse);
    });

    testWidgets('2.3 无效或缺失清单回退到不执行环境探测的轻量向导', (tester) async {
      var probeCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => CapabilityBaseOnboardingDialog(
                    capabilityKey: 'custom-base',
                    title: '自定义底座',
                    roles: const ['local-provider'],
                    rule: HikerRule(
                      id: 'custom-base',
                      title: '自定义底座',
                      url: 'deepapp://custom-base',
                      type: 'deep_app',
                      sourceJson: jsonEncode({
                        'app': {
                          'onboardingGuide': {'version': 1}
                        },
                      }),
                    ),
                    probeEnvOverride: () async {
                      probeCalls++;
                      return const RuntimeEnvReport(
                          platform: 'test', checkedAtMs: 1, items: []);
                    },
                  ),
                ),
                child: const Text('OpenWizard'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenWizard'));
      await tester.pumpAndSettle();

      expect(find.textContaining('local-provider'), findsOneWidget);
      expect(find.text('检测运行环境'), findsNothing);
      expect(find.text('导入本地源文件'), findsNothing);
      expect(probeCalls, 0);
      await tester.tap(find.text('进入能力'));
      await tester.pumpAndSettle();
      expect(probeCalls, 0);
    });
  });
}
