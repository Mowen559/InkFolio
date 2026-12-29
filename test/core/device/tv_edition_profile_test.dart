import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/device/tv_edition_profile.dart';
import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:deepcloud_mobile/core/player/warm_player_slot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TvEditionProfile.resetForTest();
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.setNativeCapabilitiesForTest(null);
    RuleClipboardDetector.instance.stopForegroundWatch();
    WarmPlayerSlot.instance.debugFactoryOverride = null;
    WarmPlayerSlot.instance.clear();
  });

  group('TvEditionProfile feature matrix', () {
    test('non-TV runtime enables standard mobile/desktop capabilities', () {
      TvEditionProfile.debugIsTvOverride = false;
      expect(TvEditionProfile.isTvRuntime, isFalse);
      expect(TvEditionProfile.enablePythonPrewarm, isTrue);
      expect(TvEditionProfile.enableAgentMcpServer, isTrue);
      expect(TvEditionProfile.enableDynamicShortcuts, isTrue);
      expect(TvEditionProfile.enableAutoLanSyncServer, isTrue);
      expect(TvEditionProfile.enableClipboardWatch, isTrue);
      expect(TvEditionProfile.enableFloatingPip, isTrue);
      expect(TvEditionProfile.enableStartupCloudMetaSync, isTrue);
      expect(TvEditionProfile.enableStartupAutoPullSync, isTrue);
      expect(TvEditionProfile.enableStartupChangelogGate, isTrue);
      expect(TvEditionProfile.enableWarmPlayerSlot, isTrue);
      expect(TvEditionProfile.enableCameraScanner, isTrue);
      expect(TvEditionProfile.enableMediaStoreImageActions, isTrue);
    });

    test('TV runtime disables blocking startup services, polling, PiP and removed-perm actions', () {
      TvEditionProfile.debugIsTvOverride = true;
      expect(TvEditionProfile.isTvRuntime, isTrue);
      expect(TvEditionProfile.enablePythonPrewarm, isFalse);
      expect(TvEditionProfile.enableAgentMcpServer, isFalse);
      expect(TvEditionProfile.enableDynamicShortcuts, isFalse);
      expect(TvEditionProfile.enableAutoLanSyncServer, isFalse);
      expect(TvEditionProfile.enableClipboardWatch, isFalse);
      expect(TvEditionProfile.enableFloatingPip, isFalse);
      expect(TvEditionProfile.enableStartupCloudMetaSync, isFalse);
      expect(TvEditionProfile.enableStartupAutoPullSync, isFalse);
      expect(TvEditionProfile.enableStartupChangelogGate, isFalse);
      expect(TvEditionProfile.enableWarmPlayerSlot, isFalse);
      expect(TvEditionProfile.enableCameraScanner, isFalse);
      expect(TvEditionProfile.enableMediaStoreImageActions, isFalse);
    });

    test('auto-detects native TV hardware via DeviceProfile capabilities', () {
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      DeviceProfile.setNativeCapabilitiesForTest(
        const NativeDeviceCapabilities(
          isTelevisionUiMode: true,
          hasTouchscreen: false,
        ),
      );
      expect(TvEditionProfile.isTvRuntime, isTrue);
      expect(TvEditionProfile.enableClipboardWatch, isFalse);
    });
  });

  group('TV runtime side-effect guards', () {
    test('WarmPlayerSlot refuses to warm up an idle player in TV mode', () async {
      TvEditionProfile.debugIsTvOverride = true;
      var created = 0;
      WarmPlayerSlot.instance.debugFactoryOverride = () {
        created++;
        throw StateError('should never be invoked on TV');
      };
      await WarmPlayerSlot.instance.warmUp();
      expect(created, 0);
      expect(WarmPlayerSlot.instance.hasWarmSlot, isFalse);
    });

    test('VideoPipManager short-circuits system PiP support & entry on TV mode', () async {
      TvEditionProfile.debugIsTvOverride = true;
      expect(await VideoPipManager.instance.isSystemPipSupported(), isFalse);
      expect(await VideoPipManager.instance.enterSystemPip(), isFalse);
    });

    testWidgets('RuleClipboardDetector skips polling when TV mode is active', (tester) async {
      TvEditionProfile.debugIsTvOverride = true;
      var reads = 0;
      RuleClipboardDetector.instance.debugIsAndroidOverride = true;
      RuleClipboardDetector.instance.debugReadClipboardOverride = () async {
        reads++;
        return '海阔视界';
      };

      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        }),
      ));

      RuleClipboardDetector.instance.startForegroundWatch(() => ctx);
      await tester.pump(const Duration(seconds: 6));
      expect(reads, 0);
      RuleClipboardDetector.instance.debugReadClipboardOverride = null;
      RuleClipboardDetector.instance.debugIsAndroidOverride = null;
    });
  });
}
