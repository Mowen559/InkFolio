import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/deep_breakpoints.dart';

void main() {
  group('DeepBreakpoints', () {
    test('maps boundary widths strictly across 4 tiers', () {
      expect(DeepBreakpoints.ofWidth(599), DeepBreakpointTier.compact);
      expect(DeepBreakpoints.ofWidth(600), DeepBreakpointTier.medium);
      expect(DeepBreakpoints.ofWidth(839), DeepBreakpointTier.medium);
      expect(DeepBreakpoints.ofWidth(840), DeepBreakpointTier.expanded);
      expect(DeepBreakpoints.ofWidth(1199), DeepBreakpointTier.expanded);
      expect(DeepBreakpoints.ofWidth(1200), DeepBreakpointTier.large);
    });

    test('resolves grid columns using container width and bridges 2-tier DSL configs', () {
      const legacyColumns = {'mobile': 2, 'desktop': 4, 'tv': 6};

      expect(
        DeepBreakpoints.resolveGridColumns(availableWidth: 420, columns: legacyColumns),
        2,
      );
      expect(
        DeepBreakpoints.resolveGridColumns(availableWidth: 700, columns: legacyColumns),
        3, // medium 区间平滑插值 ceil((2+4)/2)
      );
      expect(
        DeepBreakpoints.resolveGridColumns(availableWidth: 960, columns: legacyColumns),
        4,
      );
      expect(
        DeepBreakpoints.resolveGridColumns(availableWidth: 1400, columns: legacyColumns),
        6,
      );
      expect(
        DeepBreakpoints.resolveGridColumns(
          availableWidth: 500,
          columns: legacyColumns,
          isTv: true,
        ),
        6,
      );
    });

    test('resolves responsive style for both 4-tier and legacy 2-tier overrides', () {
      final style = {
        'padding': 16,
        'responsive': {
          'mobile': {'padding': 8},
          'desktop': {'padding': 24},
        },
      };
      expect(
        DeepBreakpoints.resolveResponsiveStyle(availableWidth: 500, rawStyle: style)['padding'],
        8,
      );
      expect(
        DeepBreakpoints.resolveResponsiveStyle(availableWidth: 700, rawStyle: style)['padding'],
        8,
      );
      expect(
        DeepBreakpoints.resolveResponsiveStyle(availableWidth: 900, rawStyle: style)['padding'],
        24,
      );

      final fourTierStyle = {
        'padding': 16,
        'responsive': {
          'compact': {'padding': 6},
          'medium': {'padding': 12},
          'expanded': {'padding': 20},
          'large': {'padding': 28},
        },
      };
      expect(
        DeepBreakpoints.resolveResponsiveStyle(availableWidth: 700, rawStyle: fourTierStyle)['padding'],
        12,
      );
      expect(
        DeepBreakpoints.resolveResponsiveStyle(availableWidth: 1300, rawStyle: fourTierStyle)['padding'],
        28,
      );
    });
  });
}
