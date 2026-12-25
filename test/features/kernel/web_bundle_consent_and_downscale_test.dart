import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:deepcloud_mobile/core/kernel/capture_frame_processor.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_permission_store.dart';

void main() {
  test('WebBundlePermissionStore fails closed, persists grants/denies and re-prompts on upgrade', () async {
    String? saved;
    final store = WebBundlePermissionStore.instance;
    store.configureForTest(
      read: (_) async => saved,
      write: (_, v) async => saved = v,
    );
    await store.ensureLoaded();

    const declared = ['player.read', 'host.toast', 'player.capture', 'net.request'];
    expect(store.effectivePermissions('demo.ext', declared), ['player.read', 'host.toast']);
    expect(store.pendingSensitivePermissions('demo.ext', declared), ['player.capture', 'net.request']);

    await store.recordDecision(
      providerId: 'demo.ext',
      granted: const ['player.capture'],
      denied: const ['net.request'],
    );
    expect(store.effectivePermissions('demo.ext', declared), ['player.read', 'host.toast', 'player.capture']);
    expect(store.pendingSensitivePermissions('demo.ext', declared), isEmpty);

    // Reload from persisted JSON and simulate bundle upgrade adding role.invoke
    store.configureForTest(
      read: (_) async => saved,
      write: (_, v) async => saved = v,
    );
    await store.ensureLoaded();
    const upgraded = [...declared, 'role.invoke'];
    expect(store.effectivePermissions('demo.ext', upgraded), ['player.read', 'host.toast', 'player.capture']);
    expect(store.pendingSensitivePermissions('demo.ext', upgraded), ['role.invoke']);

    await store.revoke('demo.ext');
    expect(store.effectivePermissions('demo.ext', declared), ['player.read', 'host.toast']);
    expect(store.pendingSensitivePermissions('demo.ext', declared), ['player.capture', 'net.request']);
  });

  test('downscaleCapturedFrame and PlayerSlotBridge.captureFrame resize large images cleanly', () async {
    final big = img.Image(width: 2000, height: 1000);
    img.fill(big, color: img.ColorRgb8(40, 120, 220));
    final bigJpg = Uint8List.fromList(img.encodeJpg(big, quality: 90));

    final direct = downscaleCapturedFrame({
      'bytes': bigJpg,
      'format': 'image/jpeg',
      'maxWidth': 640,
      'quality': 80,
      'maxBytes': PlayerSlotBridge.maxCapturedFrameBytes,
    });
    expect(direct['resized'], isTrue);
    expect(direct['width'], 640);
    expect(direct['height'], 320);
    expect((direct['bytes'] as Uint8List).length, lessThanOrEqualTo(PlayerSlotBridge.maxCapturedFrameBytes));

    final bridge = PlayerSlotBridge.instance;
    bridge.resetForTest();
    final token = bridge.attachHandler(
      (cmd, payload) async => true,
      frameCapturer: ({String format = 'image/jpeg'}) async => bigJpg,
    );

    final res = await bridge.captureFrame(
      grantedPermissions: const ['player.capture'],
      format: 'image/jpeg',
      maxWidth: 480,
      quality: 75,
    );
    expect(res.ok, isTrue);
    expect(res.data!['width'], 480);
    expect(res.data!['height'], 240);
    expect(res.data!['resized'], isTrue);
    expect(res.data!['byteLength'], lessThanOrEqualTo(PlayerSlotBridge.maxCapturedFrameBytes));

    bridge.detachHandler(token);
    bridge.resetForTest();
  });
}
