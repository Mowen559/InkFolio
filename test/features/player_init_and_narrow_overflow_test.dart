import 'dart:io';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/player/warm_player_slot.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_v3_style_tokens.dart';
import 'package:deepcloud_mobile/presentation/pages/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

bool _tryInitMediaKit() {
  final candidates = [
    'build/windows/x64/runner/Debug/libmpv-2.dll',
    'build/windows/x64/runner/Release/libmpv-2.dll',
    'libmpv-2.dll',
  ];
  for (final p in candidates) {
    if (File(p).existsSync()) {
      MediaKit.ensureInitialized(libmpv: p);
      return true;
    }
  }
  if (!Platform.isWindows) {
    MediaKit.ensureInitialized();
    return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final mpvReady = _tryInitMediaKit();

  group('PlayerPage 初始化时序与窄视口零溢出回归', () {
    testWidgets('非内嵌 PlayerPage 在 Windows 挂载、触发 resumed 与销毁不抛 LateInitializationError', (tester) async {
      if (!mpvReady) return;
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: PlayerPage(
            videoUrl: 'https://example.com/test.mp4',
            title: '初始化时序回归测试',
            embeddedMode: false,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      WarmPlayerSlot.instance.clear();
      await tester.pump(const Duration(seconds: 12));
      expect(tester.takeException(), isNull);
    });

    testWidgets('DeepCloudTitleBar 在 w=158 超窄桌面视口下零 RenderFlex 溢出', (tester) async {
      final prevOverride = DeviceProfile.overrideModeNotifier.value;
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      DeviceProfile.overrideModeNotifier.value = FormFactorOverride.auto;
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() async {
        DeviceProfile.overrideMode = prevOverride;
        DeviceProfile.overrideModeNotifier.value = prevOverride;
        await tester.binding.setSurfaceSize(null);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 158,
                height: 64,
                child: DeepCloudTitleBar(
                  title: '极窄窗口标题',
                  onBackTap: () {},
                  showActions: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('DslV3StyleTokens.buildFlexRowIfNeeded 在 w=350 与 w=960 自动换行零溢出且 w=1200 保持单行 Row', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final children = <DeepNodeDefinition>[
        for (var i = 0; i < 4; i++) DeepNodeDefinition(id: 'b$i', type: 'ActionButton', props: {'label': '按钮$i'}),
        const DeepNodeDefinition(id: 'addr', type: 'Input', style: {'flex': 1}),
        for (var i = 4; i < 9; i++) DeepNodeDefinition(id: 'b$i', type: 'ActionButton', props: {'label': '操作$i'}),
      ];

      Widget buildForWidth(double w) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: w,
              child: DslV3StyleTokens.buildFlexRowIfNeeded(
                children: children,
                props: const {'gap': '4', 'align': 'center'},
                gap: 4,
                renderChild: (c) => c.id == 'addr'
                    ? const SizedBox(height: 36, child: TextField())
                    : OutlinedButton(onPressed: () {}, child: Text('${c.props['label'] ?? c.id}')),
              )!,
            ),
          ),
        );
      }

      await tester.pumpWidget(buildForWidth(350));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Wrap), findsOneWidget);

      await tester.pumpWidget(buildForWidth(960));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Wrap), findsOneWidget);

      await tester.pumpWidget(buildForWidth(1200));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Row), findsOneWidget);
      expect(find.byType(Expanded), findsOneWidget);
    });
  });
}
