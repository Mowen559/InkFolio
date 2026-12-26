import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/player/desktop_lyric_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopLyricController (P3-A)', () {
    final storage = <String, String>{};
    final calls = <({String method, Map<String, dynamic> args})>[];

    setUp(() {
      storage.clear();
      calls.clear();
      DesktopLyricController.instance.resetForTesting();
      DesktopLyricController.instance.bindForTesting(
        read: (k) async => storage[k],
        write: (k, v) async => storage[k] = v,
        invoke: (m, a) async => calls.add((method: m, args: a)),
      );
    });

    tearDown(() {
      DesktopLyricController.instance.resetForTesting();
    });

    test('3.1 开启/锁定/样式持久化、无曲隐藏以及歌词变更去重下发', () async {
      final ctrl = DesktopLyricController.instance;
      final audio = AudioService.instance;
      await ctrl.initAndAttach(audio, forcePlatformSupport: true);

      await ctrl.setEnabled(true);
      expect(calls.last.method, 'hideLyricWindow');
      expect(calls.last.args['visible'], isFalse);

      // 无曲目变化时重复同步应去重
      final beforeCount = calls.length;
      await ctrl.syncNow();
      expect(calls.length, beforeCount);

      // 写入外观设置并验证持久化恢复
      await ctrl.updateAppearance(opacity: 0.65, fontSize: 28.0);
      await ctrl.setLocked(true);
      expect(storage[DesktopLyricController.storageKey], isNotNull);

      ctrl.resetForTesting();
      ctrl.bindForTesting(
        read: (k) async => storage[k],
        write: (k, v) async => storage[k] = v,
        invoke: (m, a) async => calls.add((method: m, args: a)),
      );
      await ctrl.ensureLoaded();
      expect(ctrl.isEnabled, isTrue);
      expect(ctrl.isLocked, isTrue);
      expect(ctrl.prefs.opacity, closeTo(0.65, 0.001));
      expect(ctrl.prefs.fontSize, closeTo(28.0, 0.001));
    });

    test('3.1b 原生通道回传坐标记忆与关闭/解锁指令', () async {
      final ctrl = DesktopLyricController.instance;
      await ctrl.initAndAttach(AudioService.instance, forcePlatformSupport: true);
      await ctrl.setEnabled(true);
      await ctrl.setLocked(true);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        DesktopLyricController.defaultChannel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onBoundsChanged', {'x': 320, 'y': 48})),
        (_) {},
      );
      expect(ctrl.prefs.x, 320);
      expect(ctrl.prefs.y, 48);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        DesktopLyricController.defaultChannel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onAction', {'action': 'unlock'})),
        (_) {},
      );
      expect(ctrl.isLocked, isFalse);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        DesktopLyricController.defaultChannel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onAction', {'action': 'close'})),
        (_) {},
      );
      expect(ctrl.isEnabled, isFalse);
    });

    test('3.2 Windows 任务栏歌词模式标识与 resetPosition / transport actions', () async {
      final ctrl = DesktopLyricController.instance;
      await ctrl.initAndAttach(AudioService.instance, forcePlatformSupport: true);
      await ctrl.setEnabled(true);

      final winPayload = ctrl.buildPayload(AudioService.instance, forceTaskbarMode: true);
      expect(winPayload['taskbarMode'], isTrue);
      expect(winPayload.containsKey('lineProgress'), isTrue);
      expect(winPayload.containsKey('isFavorite'), isTrue);
      expect(winPayload['accentColor'], 0xFF1677FF);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        DesktopLyricController.defaultChannel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onBoundsChanged', {'x': 520, 'y': 1034})),
        (_) {},
      );
      expect(ctrl.prefs.x, 520);

      await ctrl.resetPosition();
      expect(ctrl.prefs.x, isNull);
      expect(ctrl.prefs.y, isNull);

      for (final act in const ['prev', 'togglePlay', 'next']) {
        final ok = await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          DesktopLyricController.defaultChannel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall('onAction', {'action': act})),
          (_) {},
        );
        expect(ok, isNotNull);
      }
    });
  });
}
