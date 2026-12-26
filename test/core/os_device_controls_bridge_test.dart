import 'package:deepcloud_mobile/core/platform/os_device_controls_bridge.dart';
import 'package:deepcloud_mobile/presentation/components/os_screen_dimmer_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final bridge = OsDeviceControlsBridge.instance;

  setUp(() => bridge.resetForTesting());
  tearDown(() => bridge.resetForTesting());

  test('volume fallback updates media volume and mute restores prior level', () async {
    double? mediaVol;
    bridge.systemVolumeSetter = (_) async => throw Exception('no system mixer');
    bridge.mediaVolumeSetter = (v) async => mediaVol = v;

    bridge.setVolume(0.45, immediate: true);
    await Future<void>.delayed(Duration.zero);

    expect(bridge.isSystemVolumeSupported, isFalse);
    expect(mediaVol, closeTo(0.45, 0.001));

    await bridge.toggleMute();
    expect(bridge.isMuted, isTrue);
    expect(bridge.volume, 0.0);

    await bridge.toggleMute();
    expect(bridge.isMuted, isFalse);
    expect(bridge.volume, closeTo(0.45, 0.001));
  });

  testWidgets('software dimmer falls back safely, clamps <= 0.80, and never blocks taps', (tester) async {
    bridge.systemBrightnessSetter = (_) async => throw UnsupportedError('external monitor');
    var tapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OsScreenDimmerOverlay(
            bridge: bridge,
            child: Center(
              child: ElevatedButton(onPressed: () => tapped++, child: const Text('透传点击')),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('os_screen_dimmer_layer')), findsNothing);

    await bridge.setBrightness(0.0); // 被钳制到 >= 0.05，软遮罩 <= 0.80
    await tester.pump();

    expect(bridge.isHardwareBrightnessSupported, isFalse);
    expect(bridge.softwareDimmerOpacity, lessThanOrEqualTo(OsDeviceControlsBridge.maxSoftDimmerOpacity));
    expect(bridge.softwareDimmerOpacity, greaterThan(0.5));
    expect(find.byKey(const ValueKey('os_screen_dimmer_layer')), findsOneWidget);

    await tester.tap(find.text('透传点击'));
    await tester.pump();
    expect(tapped, 1);
  });
}
