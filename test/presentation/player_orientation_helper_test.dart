import 'package:deepcloud_mobile/presentation/pages/player/player_orientation_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlayerOrientationHelper.windowChannel, null);
  });

  test('initialOrientationsFor omits portraitUp when initialFullscreen is true', () {
    expect(
      PlayerOrientationHelper.initialOrientationsFor(initialFullscreen: true),
      const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    );
    expect(
      PlayerOrientationHelper.initialOrientationsFor(initialFullscreen: false),
      const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
        DeviceOrientation.portraitUp,
      ],
    );
  });

  test('applyMobileOrientations invokes iOS setOrientation and reports rotation status', () async {
    final recorded = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlayerOrientationHelper.windowChannel, (call) async {
      recorded.add(call);
      return <String, dynamic>{'requested': true, 'rotated': true};
    });

    final ok = await PlayerOrientationHelper.applyMobileOrientations(
      PlayerOrientationHelper.landscapeOnly,
      fullscreen: true,
      isIosOverride: true,
      isAndroidOverride: false,
    );

    expect(ok, isTrue);
    expect(recorded, hasLength(1));
    expect(recorded.first.method, 'setOrientation');
    expect(recorded.first.arguments, {
      'orientations': ['landscapeLeft', 'landscapeRight'],
      'fullscreen': true,
    });
  });

  test('applyMobileOrientations returns false on iOS when container blocks or throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlayerOrientationHelper.windowChannel, (_) async {
      return <String, dynamic>{'requested': true, 'rotated': false};
    });

    final blocked = await PlayerOrientationHelper.applyMobileOrientations(
      PlayerOrientationHelper.landscapeOnly,
      fullscreen: true,
      isIosOverride: true,
      isAndroidOverride: false,
    );
    expect(blocked, isFalse);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlayerOrientationHelper.windowChannel, (_) async {
      throw MissingPluginException('not implemented');
    });

    final failed = await PlayerOrientationHelper.applyMobileOrientations(
      PlayerOrientationHelper.landscapeOnly,
      fullscreen: true,
      isIosOverride: true,
      isAndroidOverride: false,
    );
    expect(failed, isFalse);
  });

  test('applyMobileOrientations unlocks Android via setFullscreen', () async {
    final recorded = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PlayerOrientationHelper.windowChannel, (call) async {
      recorded.add(call);
      return true;
    });

    final ok = await PlayerOrientationHelper.applyMobileOrientations(
      PlayerOrientationHelper.mobilePlayerAllowed,
      fullscreen: false,
      isIosOverride: false,
      isAndroidOverride: true,
    );

    expect(ok, isTrue);
    expect(recorded, hasLength(1));
    expect(recorded.first.method, 'setFullscreen');
    expect(recorded.first.arguments, {'fullscreen': false});
  });

  test('shouldUseSoftwareLandscapeFallback prevents double rotation and scopes to iOS', () {
    expect(
      PlayerOrientationHelper.shouldUseSoftwareLandscapeFallback(
        isIos: true,
        isFullscreen: true,
        embeddedMode: false,
        inSystemPip: false,
        nativeRotationBlocked: true,
        viewportWidth: 390,
        viewportHeight: 844,
      ),
      isTrue,
    );
    expect(
      PlayerOrientationHelper.shouldUseSoftwareLandscapeFallback(
        isIos: true,
        isFullscreen: true,
        embeddedMode: false,
        inSystemPip: false,
        nativeRotationBlocked: true,
        viewportWidth: 844,
        viewportHeight: 390,
      ),
      isFalse,
    );
    expect(
      PlayerOrientationHelper.shouldUseSoftwareLandscapeFallback(
        isIos: false,
        isFullscreen: true,
        embeddedMode: false,
        inSystemPip: false,
        nativeRotationBlocked: true,
        viewportWidth: 390,
        viewportHeight: 844,
      ),
      isFalse,
    );
    expect(
      PlayerOrientationHelper.shouldUseSoftwareLandscapeFallback(
        isIos: true,
        isFullscreen: false,
        embeddedMode: false,
        inSystemPip: false,
        nativeRotationBlocked: true,
        viewportWidth: 390,
        viewportHeight: 844,
      ),
      isFalse,
    );
  });

  test('rotatePaddingClockwise maps physical safe-area insets to rotated child edges', () {
    const orig = EdgeInsets.fromLTRB(10, 47, 12, 34);
    expect(
      PlayerOrientationHelper.rotatePaddingClockwise(orig),
      const EdgeInsets.fromLTRB(47, 12, 34, 10),
    );
  });

  testWidgets('wrapSoftwareLandscapeIfNeeded rotates child and swaps MediaQuery on portrait',
      (tester) async {
    MediaQueryData? captured;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(390, 844),
          padding: EdgeInsets.fromLTRB(0, 59, 0, 34),
          viewPadding: EdgeInsets.fromLTRB(0, 59, 0, 34),
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) => PlayerOrientationHelper.wrapSoftwareLandscapeIfNeeded(
              context: ctx,
              active: true,
              child: Builder(
                builder: (innerCtx) {
                  captured = MediaQuery.of(innerCtx);
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(RotatedBox), findsOneWidget);
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 1);
    expect(captured?.size, const Size(844, 390));
    expect(captured?.padding, const EdgeInsets.fromLTRB(59, 0, 34, 0));
    expect(captured?.viewPadding, const EdgeInsets.fromLTRB(59, 0, 34, 0));
  });

  testWidgets('wrapSoftwareLandscapeIfNeeded bypasses RotatedBox once viewport is landscape',
      (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(844, 390)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) => PlayerOrientationHelper.wrapSoftwareLandscapeIfNeeded(
              context: ctx,
              active: true,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(RotatedBox), findsNothing);
  });
}
