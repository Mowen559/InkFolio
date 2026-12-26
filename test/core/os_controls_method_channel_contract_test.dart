import 'package:deepcloud_mobile/core/platform/os_device_controls_bridge.dart';
import 'package:deepcloud_mobile/core/platform/os_theme_bridge.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const osControlsChannel = MethodChannel('com.deepcloud/os_controls');
  const volumeChannel = MethodChannel('com.kurenai7968.volume_controller.method');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(osControlsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(volumeChannel, null);
    OsDeviceControlsBridge.instance.resetForTesting();
    OsThemeBridge.instance.debugOsAccentReader = null;
  });

  test('OsThemeBridge and OsDeviceControlsBridge decode native MethodChannel responses and handle UNSUPPORTED safely', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      osControlsChannel,
      (call) async {
        if (call.method == 'getAccentColor') return 0xFF0078D4;
        if (call.method == 'getBrightness' || call.method == 'setBrightness') {
          throw PlatformException(code: 'UNSUPPORTED', message: 'desktop dimmer fallback');
        }
        return null;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      volumeChannel,
      (call) async => call.method == 'getVolume' ? 0.64 : null,
    );

    final accent = await OsThemeBridge.instance.readOsAccentColor();
    expect(accent, isNotNull);

    await OsDeviceControlsBridge.instance.refreshState();
    expect(OsDeviceControlsBridge.instance.isSystemVolumeSupported, isTrue);
    expect(OsDeviceControlsBridge.instance.volume, closeTo(0.64, 0.001));
    expect(OsDeviceControlsBridge.instance.isHardwareBrightnessSupported, isFalse);

    await OsDeviceControlsBridge.instance.setBrightness(0.35);
    expect(OsDeviceControlsBridge.instance.isHardwareBrightnessSupported, isFalse);
    expect(OsDeviceControlsBridge.instance.softwareDimmerOpacity, greaterThan(0.4));
    expect(OsDeviceControlsBridge.instance.softwareDimmerOpacity, lessThanOrEqualTo(0.80));
  });

  test('AudioService.setMasterVolume handles uninitialized player gracefully', () async {
    await AudioService.instance.setMasterVolume(1.4);
    await AudioService.instance.setMasterVolume(-0.2);
  });
}
