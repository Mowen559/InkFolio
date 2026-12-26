import 'dart:convert';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';
import 'package:deepcloud_mobile/core/theme/dcskin_adapter.dart';
import 'package:deepcloud_mobile/core/theme/deep_skin_palettes.dart';
import 'package:deepcloud_mobile/core/theme/local_skin_library_service.dart';
import 'package:deepcloud_mobile/presentation/theme/deep_ui_tokens.dart';
import 'package:deepcloud_mobile/presentation/theme/seasonal_fx_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = AppearanceConfigService.instance;
  final library = LocalSkinLibraryService.instance;
  final memStore = <String, String>{};

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (key) async => memStore[key];
    service.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    library.debugVarReaderOverride = (key) async => memStore[key];
    library.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    await library.clear();
    await service.resetDefaults();
  });

  tearDown(() async {
    await library.clear();
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
    library.debugVarReaderOverride = null;
    library.debugVarWriterOverride = null;
  });

  test('all 5 curated skins (4 seasonal + ink-wash) provide distinct dual-mode palettes', () {
    final lightBgs = <int>{};
    final darkBgs = <int>{};
    final lightAccents = <int>{};
    final darkAccents = <int>{};

    expect(kSeasonalSkinIds.length, 5);
    expect(kSeasonalSkinIds.contains('ink-wash'), isTrue);

    for (final id in kSeasonalSkinIds) {
      final light = DeepUiTokens.fromAppearance(
        brightness: Brightness.light,
        accent: Colors.blue,
        skinId: id,
      );
      final dark = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: Colors.blue,
        skinId: id,
      );
      expect(light.skinId, id);
      expect(dark.skinId, id);
      expect(light.bg, isNot(equals(dark.bg)));
      expect(light.accent, isNot(equals(light.secondaryAccent)));
      lightBgs.add(light.bg.value);
      darkBgs.add(dark.bg.value);
      lightAccents.add(light.accent.value);
      darkAccents.add(dark.accent.value);
    }

    expect(lightBgs.length, 5);
    expect(darkBgs.length, 5);
    expect(lightAccents.length, 5);
    expect(darkAccents.length, 5);

    final ink = DeepSkinPalettes.findCurated('ink-wash');
    expect(ink?.label, '水墨丹青');
    expect(ink?.badgeColor, const Color(0xFFB84A39));
    expect(ink?.defaultFxConfig?.shape, 'mist');
  });

  test('dcskin 2.0 round-trips full dual-mode palettes, fxConfig, badgeColor, and local library', () async {
    await service.applySeasonalSuite('ink-wash');
    expect(service.skinId, 'ink-wash');
    expect(service.surfaceMode, 'glass');
    expect(service.effectType, 'ink-wash');
    expect(service.activeBadgeColor, const Color(0xFFB84A39));

    final exported = service.exportDcSkinJson(name: '敦煌飞天');
    final decoded = jsonDecode(exported) as Map<String, dynamic>;
    expect(decoded['palettes'], isA<Map>());
    expect(decoded['fxConfig'], isA<Map>());
    expect(decoded['badgeColor'], '#B84A39');

    final customPayload = jsonEncode({
      'schemaVersion': '2.0.0',
      'id': 'dunhuang-test',
      'name': '敦煌测试',
      'tagline': '石青泥金',
      'primary': '#2D6A73',
      'badgeColor': '#C45335',
      'surface': 'glass',
      'surfaceOpacity': 0.80,
      'palettes': {
        'light': {
          'bg': '#FAF4E8',
          'surface': '#FFFDF8',
          'primary': '#2D6A73',
          'secondary': '#D4A04A',
          'textPrimary': '#241B12',
        },
        'dark': {
          'bg': '#14100B',
          'surface': '#1E1810',
          'primary': '#58B4BE',
          'secondary': '#E6BA67',
          'textPrimary': '#F5ECE0',
        },
      },
      'fxConfig': {
        'shape': 'spark',
        'colors': ['#D4A04A', '#58B4BE', 'javascript:alert(1)'],
        'count': 999,
        'speed': 5.0,
        'direction': 'up',
        'ambientRays': true,
      },
    });

    final pkg = await service.applyDcSkinJson(customPayload);
    expect(pkg, isNotNull);
    expect(pkg!.fxConfig?.colors.length, 2);
    expect(pkg.fxConfig?.count, 60);
    expect(pkg.fxConfig?.speed, 2.0);
    expect(service.activeToneFor(Brightness.light)?.bg, const Color(0xFFFAF4E8));
    expect(service.activeToneFor(Brightness.dark)?.bg, const Color(0xFF14100B));
    expect(library.entries.length, 1);
    expect(SyncStorageFilter.isLocalOnlyStorageKey(LocalSkinLibraryService.storageKey), isTrue);

    final customTokens = DeepUiTokens.fromAppearance(
      brightness: Brightness.light,
      accent: Colors.blue,
      customToneOverride: service.activeToneFor(Brightness.light),
    );
    expect(customTokens.bg, const Color(0xFFFAF4E8));
    expect(customTokens.accent, const Color(0xFF2D6A73));
    expect(customTokens.secondaryAccent, const Color(0xFFD4A04A));
  });

  testWidgets('SeasonalFxOverlay renders declarative fxConfig without blocking taps', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: Stack(
            children: [
              Center(
                child: ElevatedButton(
                  onPressed: () => tapped = true,
                  child: const Text('Click'),
                ),
              ),
              const Positioned.fill(
                child: SeasonalFxOverlay(
                  effectType: 'none',
                  fxConfig: DcSkinFxConfig(
                    shape: 'mist',
                    colors: [Color(0xFF3F6A85), Color(0xFF4F8C78)],
                    count: 8,
                    speed: 0.3,
                    direction: 'up',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Click'));
    await tester.pump();
    expect(tapped, isTrue);
  });
}
