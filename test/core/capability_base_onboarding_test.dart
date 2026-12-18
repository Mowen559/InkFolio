import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_onboarding_service.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';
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

      svc.resetForTesting();
      svc.bindPersistenceForTesting(read: (k) async => mem[k], write: (k, v) async => mem[k] = v);
      expect(await svc.shouldPromptAfterInstall('zhenyin-music'), isFalse);

      await svc.clearKey('zhenyin-music');
      expect(await svc.shouldPromptAfterInstall('zhenyin-music'), isTrue);
    });

    testWidgets('2.2 三步引导切换、本地导入回显与立即进入回调正常工作', (tester) async {
      var openedWorkbench = false;
      final fakeReport = RuntimeEnvReport(
        platform: 'windows',
        checkedAtMs: 1,
        items: const [
          RuntimeEnvItem(id: 'quickjs', name: 'QuickJS', category: 'js', available: true, requiredFor: '规则'),
          RuntimeEnvItem(id: 'python', name: 'Python', category: 'py', available: false, requiredFor: '脚本'),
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
                      probeEnvOverride: () async => fakeReport,
                      pickFilesOverride: () async => const LocalResourceImportSummary(importedResources: 2),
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

      expect(find.text('1. 环境确认'), findsOneWidget);
      expect(find.text('QuickJS (已就绪)'), findsOneWidget);
      expect(find.text('Python (未配置)'), findsOneWidget);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.textContaining('不内置任何第三方源地址'), findsOneWidget);

      await tester.tap(find.text('导入本地源文件'));
      await tester.pumpAndSettle();
      expect(find.textContaining('资源/直播 2 项'), findsOneWidget);

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即进入工作台'));
      await tester.pumpAndSettle();

      expect(openedWorkbench, isTrue);
      expect(await CapabilityBaseOnboardingService.instance.shouldPromptAfterInstall('zhenyin-music'), isFalse);
    });
  });
}
