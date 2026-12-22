import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/device/device_style_profile.dart';
import 'package:deepcloud_mobile/presentation/theme/deep_ui_tokens.dart';

void main() {
  group('DeviceStyleProfile fingerprint resolution', () {
    test('separates TV box and landscape phone at identical 960x540 resolution', () {
      const sameSize = Size(960, 540);

      final tvProfile = DeviceStyleProfileResolver.resolveFromFingerprint(
        const DeviceFingerprintSignal(
          osName: 'Android',
          deviceBrand: 'Xiaomi',
          deviceModel: 'MiBox4',
          systemFeatures: ['android.software.leanback'],
          logicalSize: sameSize,
        ),
      );

      final phoneProfile = DeviceStyleProfileResolver.resolveFromFingerprint(
        const DeviceFingerprintSignal(
          osName: 'Android',
          deviceBrand: 'Xiaomi',
          deviceModel: '23127PN0CC',
          systemFeatures: ['android.hardware.telephony', 'android.hardware.touchscreen'],
          capabilities: NativeDeviceCapabilities(
            hasTouchscreen: true,
            hasTelephony: true,
          ),
          logicalSize: sameSize,
        ),
      );

      expect(tvProfile, DeviceStyleProfile.tv);
      expect(phoneProfile, DeviceStyleProfile.mobilePhone);
      expect(tvProfile.defaultControlStyle, 'glow');
      expect(tvProfile.defaultDensity, 'comfortable');
      expect(phoneProfile.defaultDensity, 'default');
    });

    test('distinguishes Windows and macOS desktop profiles', () {
      final win = DeviceStyleProfileResolver.resolveFromFingerprint(
        const DeviceFingerprintSignal(
          osName: 'Windows',
          isDesktopPlatform: true,
          logicalSize: Size(1280, 800),
        ),
      );
      final mac = DeviceStyleProfileResolver.resolveFromFingerprint(
        const DeviceFingerprintSignal(
          osName: 'macOS',
          isDesktopPlatform: true,
          isMacOs: true,
          logicalSize: Size(1280, 800),
        ),
      );

      expect(win, DeviceStyleProfile.windowsDesktop);
      expect(mac, DeviceStyleProfile.macosDesktop);
      expect(win.defaultDensity, 'compact');
      expect(mac.defaultControlStyle, 'glass');
    });

    test('DeepUiTokens yields distinct scales and effects for TV vs Mobile vs Desktop', () {
      final tvTokens = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFF4F46E5),
        styleProfile: DeviceStyleProfile.tv,
      );
      final mobileTokens = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFF4F46E5),
        styleProfile: DeviceStyleProfile.mobilePhone,
      );
      final desktopTokens = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFF4F46E5),
        styleProfile: DeviceStyleProfile.macosDesktop,
      );

      expect(tvTokens.textScale, greaterThan(mobileTokens.textScale));
      expect(tvTokens.spaceMd, greaterThan(mobileTokens.spaceMd));
      expect(desktopTokens.spaceMd, lessThan(mobileTokens.spaceMd));
      expect(tvTokens.controlStyle, 'glow');
      expect(tvTokens.disableHeavyEffects, isTrue);
      expect(desktopTokens.enableHoverFeedback, isTrue);
      expect(mobileTokens.enableHoverFeedback, isFalse);
    });
  });
}
