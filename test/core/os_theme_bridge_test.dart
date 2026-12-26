import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/platform/os_theme_bridge.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = AppearanceConfigService.instance;
  final bridge = OsThemeBridge.instance;
  final memStore = <String, String>{};

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (key) async => memStore[key];
    service.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    await service.resetDefaults();
    bridge.debugOsAccentReader = () async => const Color(0xFFFFFFFF); // 极端纯白，检验 WCAG 保护
    bridge.debugBrightnessReader = () => Brightness.dark;
  });

  tearDown(() async {
    bridge.detach();
    bridge.debugOsAccentReader = null;
    bridge.debugBrightnessReader = null;
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
  });

  test('followOsAccent syncs normalized OS color and auto-disables on preset/dcskin change', () async {
    expect(service.followOsAccent, isFalse);

    await bridge.syncFromOs(service);
    expect(service.accentColorValue, AppearanceConfigService.defaultAccentColorValue);

    final osColor = await bridge.readOsAccentColor();
    expect(osColor, isNotNull);
    await service.setFollowOsAccent(true, resolvedOsAccent: osColor);
    expect(service.followOsAccent, isTrue);
    expect(service.accentColor.computeLuminance(), lessThan(0.85));

    await service.applyOsAccentUpdate(const Color(0xFF00B4D8));
    expect(service.followOsAccent, isTrue);
    expect(service.accentColorValue, isNot(AppearanceConfigService.defaultAccentColorValue));

    await service.setSkinId('rose');
    expect(service.followOsAccent, isFalse);
    expect(service.accentColorValue, 0xFFE11D48);

    await service.setFollowOsAccent(true, resolvedOsAccent: const Color(0xFF10B981));
    expect(service.followOsAccent, isTrue);
    await service.applyDcSkinJson('{"schemaVersion":"2.0.0","name":"手选皮肤","primary":"#8B5CF6"}');
    expect(service.followOsAccent, isFalse);
  });

  testWidgets('AppearanceSettingsSheet toggles followOsAccent switch cleanly', (tester) async {
    bridge.debugOsAccentReader = () async => const Color(0xFF0284C7);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Center(child: AppearanceSettingsTile()))),
    );
    await tester.tap(find.text('外观与主题'));
    await tester.pumpAndSettle();

    final sw = find.byKey(const ValueKey('follow_os_accent_switch'));
    await tester.ensureVisible(sw);
    await tester.tap(sw);
    await tester.pumpAndSettle();

    expect(service.followOsAccent, isTrue);
    expect(service.accentColorValue, isNot(AppearanceConfigService.defaultAccentColorValue));
  });
}
