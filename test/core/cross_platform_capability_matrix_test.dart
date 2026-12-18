import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/core/toolkits/platform_capability_matrix.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';
import 'package:deepcloud_mobile/presentation/toolkits/platform_capability_matrix_sheet.dart';
import 'package:deepcloud_mobile/presentation/toolkits/pre_import_compatibility_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cross-Platform Capability Matrix & iOS Pre-Import Guard (P2)', () {
    setUp(() {
      PreImportCompatibilityGuard.resetSessionForTesting();
    });

    test('1.1 iOS 未配对与已配对节点时的跨端能力矩阵评估正确', () {
      const iosEnvNoBundle = RuntimeEnvReport(
        platform: 'ios',
        checkedAtMs: 1,
        items: [
          RuntimeEnvItem(id: 'python', name: 'Python', category: 'mob', available: false, requiredFor: 'py'),
          RuntimeEnvItem(id: 'node', name: 'Node', category: 'mob', available: false, requiredFor: 'cat'),
          RuntimeEnvItem(id: 'java', name: 'Java', category: 'mob', available: false, requiredFor: 'jar'),
          RuntimeEnvItem(id: 'magnet', name: 'Magnet', category: 'mob', available: false, requiredFor: 'bt'),
        ],
      );

      final unpaired = PlatformCapabilityMatrix.buildFromReport(platform: 'ios', envReport: iosEnvNoBundle);
      expect(unpaired.byId('js_dsl_sandbox')?.level, CapabilitySupportLevel.native);
      expect(unpaired.byId('python_scripts')?.level, CapabilitySupportLevel.degradedFallback);
      expect(unpaired.byId('node_extension')?.level, CapabilitySupportLevel.lanRelayRequired);
      expect(unpaired.byId('java_jar_sandbox')?.level, CapabilitySupportLevel.lanRelayRequired);
      expect(unpaired.byId('magnet_engine')?.level, CapabilitySupportLevel.lanRelayRequired);
      expect(unpaired.byId('system_media_controls')?.level, CapabilitySupportLevel.native);
      expect(unpaired.byId('desktop_floating_lyrics')?.level, CapabilitySupportLevel.unsupported);
      expect(unpaired.hasAnyRelayPending, isTrue);

      final paired = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        envReport: iosEnvNoBundle,
        lanEndpoint: 'http://192.168.1.10:19898',
      );
      expect(paired.byId('node_extension')?.level, CapabilitySupportLevel.degradedFallback);
      expect(paired.byId('java_jar_sandbox')?.level, CapabilitySupportLevel.degradedFallback);
    });

    test('1.2 规则市场兼容检查识别受限依赖且对纯 DSL 规则静默放行', () {
      final iosReport = PlatformCapabilityMatrix.buildFromReport(platform: 'ios');

      const pureDsl = MarketRuleItem(
        id: 'zhenyin-music',
        title: '枕音',
        author: 'DeepCloud',
        version: '1.0',
        category: '音乐',
        description: '音频工作台',
        icon: '',
        ruleUrl: 'deepapp://zhenyin-music',
        roles: ['audio-search'],
      );
      expect(PlatformCapabilityMatrix.inspectMarketItem(pureDsl, iosReport).shouldWarn, isFalse);

      const jarRule = MarketRuleItem(
        id: 'tvbox-jar-demo',
        title: '示例 JAR 影视包',
        author: 'Community',
        version: '1.0',
        category: '影视',
        rawCategory: 'tvbox_jar',
        description: 'JAR 源',
        icon: '',
        ruleUrl: 'https://example.invalid/spider.jar',
        protocols: ['tvbox_jar'],
      );
      final notice = PlatformCapabilityMatrix.inspectMarketItem(jarRule, iosReport);
      expect(notice.shouldWarn, isTrue);
      expect(notice.blockedOrRelayItems.map((e) => e.id), contains('java_jar_sandbox'));

      final pairedReport = PlatformCapabilityMatrix.buildFromReport(
        platform: 'ios',
        lanEndpoint: 'http://192.168.1.20:19898',
      );
      expect(PlatformCapabilityMatrix.inspectMarketItem(jarRule, pairedReport).shouldWarn, isFalse);
    });

    testWidgets('1.3 PreImportCompatibilityGuard 在受限且未配对时弹窗并提供配对入口与放行控制', (tester) async {
      final iosReport = PlatformCapabilityMatrix.buildFromReport(platform: 'ios');
      var lanPairingOpened = false;
      bool? confirmResult;

      const catRule = MarketRuleItem(
        id: 'catvod-demo',
        title: 'CatVod 扩展源',
        author: 'Community',
        version: '1.0',
        category: '影视',
        rawCategory: 'tvbox_cat',
        description: 'catvod',
        icon: '',
        ruleUrl: 'https://example.invalid/catvod.js',
        roles: ['catvod'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () async {
                      confirmResult = await PreImportCompatibilityGuard.confirmMarketInstall(
                        ctx,
                        catRule,
                        reportOverride: iosReport,
                        onOpenLanPairingOverride: () => lanPairingOpened = true,
                      );
                    },
                    child: const Text('Install'),
                  ),
                  ElevatedButton(
                    onPressed: () => PlatformCapabilityMatrixSheet.show(
                      ctx,
                      initialReport: iosReport,
                      onOpenLanPairingOverride: () => lanPairingOpened = true,
                    ),
                    child: const Text('ShowMatrix'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Install'));
      await tester.pumpAndSettle();
      expect(find.text('跨端兼容性提示'), findsOneWidget);
      expect(find.textContaining('Node.js / CatVod'), findsOneWidget);

      await tester.tap(find.text('去配对局域网节点'));
      await tester.pumpAndSettle();
      expect(confirmResult, isFalse);
      expect(lanPairingOpened, isTrue);

      await tester.tap(find.text('Install'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仍要安装'));
      await tester.pumpAndSettle();
      expect(confirmResult, isTrue);

      await tester.tap(find.text('ShowMatrix'));
      await tester.pumpAndSettle();
      expect(find.text('跨端平台能力矩阵 (IOS)'), findsOneWidget);
    });
  });
}
