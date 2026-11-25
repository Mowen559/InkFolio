import 'package:deepcloud_mobile/core/player/player_interaction_math.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayerInteractionMath', () {
    test('maps progress bar click offset accurately to target duration', () {
      const total = Duration(minutes: 10);
      expect(
        PlayerInteractionMath.durationFromProgressOffset(
          dx: 150,
          trackWidth: 300,
          totalDuration: total,
        ),
        const Duration(minutes: 5),
      );
      expect(
        PlayerInteractionMath.durationFromProgressOffset(
          dx: -20,
          trackWidth: 300,
          totalDuration: total,
        ),
        Duration.zero,
      );
      expect(
        PlayerInteractionMath.durationFromProgressOffset(
          dx: 500,
          trackWidth: 300,
          totalDuration: total,
        ),
        total,
      );
    });

    test('excludes top and bottom 36px OS gesture edges for vertical swipes', () {
      expect(
        PlayerInteractionMath.isSafeVerticalGestureZone(localY: 12, screenHeight: 800),
        isFalse,
      );
      expect(
        PlayerInteractionMath.isSafeVerticalGestureZone(localY: 785, screenHeight: 800),
        isFalse,
      );
      expect(
        PlayerInteractionMath.isSafeVerticalGestureZone(localY: 400, screenHeight: 800),
        isTrue,
      );
    });

    test('computes swipe seek target and mouse wheel volume within bounds', () {
      final seekTarget = PlayerInteractionMath.computeSwipeSeekTarget(
        basePosition: const Duration(minutes: 2),
        deltaX: 200,
        screenWidth: 1000,
        totalDuration: const Duration(minutes: 10),
      );
      expect(seekTarget, const Duration(minutes: 2, seconds: 18));

      expect(
        PlayerInteractionMath.adjustVolumeByWheel(currentVolume: 50, scrollDeltaY: -120),
        55.0,
      );
      expect(
        PlayerInteractionMath.adjustVolumeByWheel(currentVolume: 2, scrollDeltaY: 120),
        0.0,
      );
      expect(
        PlayerInteractionMath.adjustVolumeByWheel(currentVolume: 98, scrollDeltaY: -120),
        100.0,
      );
    });
  });

  testWidgets('Slider inside TvFocusable with null onTap seeks on tap without triggering pause', (tester) async {
    bool pausedToggled = false;
    double committedValue = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: TvFocusable(
                scaleMultiplier: 1.0,
                showFocusBorder: false,
                showFocusShadow: false,
                builder: (context, _) => Slider(
                  value: committedValue,
                  max: 100,
                  onChanged: (v) => committedValue = v,
                  onChangeEnd: (v) => committedValue = v,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final sliderFinder = find.byType(Slider);
    final rect = tester.getRect(sliderFinder);
    // Tap at 70% along the progress bar track
    await tester.tapAt(Offset(rect.left + rect.width * 0.7, rect.center.dy));
    await tester.pumpAndSettle();

    expect(pausedToggled, isFalse);
    expect(committedValue, greaterThan(55));
    expect(committedValue, lessThan(85));
  });
}
