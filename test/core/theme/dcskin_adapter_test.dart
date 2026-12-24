import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/theme/dcskin_adapter.dart';

void main() {
  group('DcSkinAdapter & Presets', () {
    test('provides all 21 cross-platform presets (4 seasonal + 17 classic)', () {
      expect(kDeepSkinPresets.length, 21);
      expect(DcSkinAdapter.findPreset('spring-breeze').id, 'spring-breeze');
      expect(DcSkinAdapter.findPreset('winter-snow').id, 'winter-snow');
      expect(DcSkinAdapter.findPreset('cyberpunk').id, 'cyberpunk');
      expect(DcSkinAdapter.findPreset('ink-wash').id, 'ink-wash');
    });

    test('imports valid .dcskin 2.0 json and exports roundtrip cleanly', () {
      final exported = DcSkinAdapter.exportToJson(
        name: '夜樱微光',
        primaryColor: const Color(0xFFEC4899),
        skinId: 'sakura',
        appearance: 'dark',
        surfaceMode: 'glass',
        surfaceOpacity: 0.62,
        density: 'compact',
        controlStyle: 'glow',
        wallpaperDim: 0.42,
      );

      final parsed = DcSkinAdapter.importFromJson(exported);
      expect(parsed, isNotNull);
      expect(parsed!.name, '夜樱微光');
      expect(parsed.surfaceMode, 'glass');
      expect(parsed.surfaceOpacity, closeTo(0.62, 0.01));
      expect(parsed.density, 'compact');
      expect(parsed.controlStyle, 'glow');
      expect(parsed.wallpaperDim, closeTo(0.42, 0.01));
    });

    test('normalizes extreme white or black primaries via WCAG luminance bounds', () {
      const pureWhiteJson = '{"name":"PureWhite","primary":"#FFFFFF","surfaceOpacity":0.02}';
      const pureBlackJson = '{"name":"PureBlack","primary":"#000000"}';

      final whitePkg = DcSkinAdapter.importFromJson(pureWhiteJson);
      final blackPkg = DcSkinAdapter.importFromJson(pureBlackJson);

      expect(whitePkg, isNotNull);
      expect(whitePkg!.primaryColor.computeLuminance(), lessThan(0.7));
      expect(whitePkg.surfaceOpacity, greaterThanOrEqualTo(0.20));

      expect(blackPkg, isNotNull);
      expect(blackPkg!.primaryColor.computeLuminance(), greaterThan(0.05));
    });

    test('returns null safely on malformed json or missing primary color', () {
      expect(DcSkinAdapter.importFromJson('not-json'), isNull);
      expect(DcSkinAdapter.importFromJson('{"name":"NoColor"}'), isNull);
      expect(DcSkinAdapter.importFromJson('{"primary":"javascript:alert(1)"}'), isNull);
    });
  });
}
