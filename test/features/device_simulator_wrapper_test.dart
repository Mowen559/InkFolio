import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/device_simulator_wrapper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _StatefulProbePage extends StatefulWidget {
  const _StatefulProbePage();

  @override
  State<_StatefulProbePage> createState() => _StatefulProbePageState();
}

class _StatefulProbePageState extends State<_StatefulProbePage> {
  int _counter = 0;

  @override
  Widget build(BuildContext context) {
    final formFactor = DeviceProfile.getFormFactor(context);
    final size = MediaQuery.of(context).size;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('factor:${formFactor.name}'),
            Text('size:${size.width.toInt()}x${size.height.toInt()}'),
            Text('count:$_counter'),
            ElevatedButton(
              onPressed: () => setState(() => _counter++),
              child: const Text('inc'),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    DeviceProfile.overrideModeNotifier.value = FormFactorOverride.auto;
  });

  testWidgets(
    'DeviceSimulatorWrapper expands, switches PC/手机/平板/电视 without unmounting child or throwing Overlay errors',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => DeviceSimulatorWrapper(
              child: child ?? const SizedBox.shrink(),
            ),
            home: const _StatefulProbePage(),
          ),
        );
        await tester.pumpAndSettle();

        // Increment state inside child before switching simulator modes
        await tester.tap(find.text('inc'));
        await tester.pumpAndSettle();
        expect(find.text('count:1'), findsOneWidget);
        expect(find.text('PC端'), findsOneWidget);

        // Expand floating toolbar
        await tester.tap(find.text('PC端'));
        await tester.pumpAndSettle();
        expect(find.text('手机'), findsOneWidget);
        expect(find.text('平板'), findsOneWidget);
        expect(find.text('电视'), findsOneWidget);

        // Hover close button above Navigator — must NOT throw No Overlay widget found
        final closeFinder = find.byIcon(Icons.close_rounded);
        expect(closeFinder, findsOneWidget);
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(closeFinder));
        await tester.pumpAndSettle();

        // Switch to 手机
        await tester.tap(find.text('手机'));
        await tester.pumpAndSettle();
        expect(find.text('factor:phone'), findsOneWidget);
        expect(find.text('size:390x844'), findsOneWidget);
        expect(find.text('count:1'), findsOneWidget);

        // Expand again and switch to 平板
        await tester.tap(find.text('手机'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('平板'));
        await tester.pumpAndSettle();
        expect(find.text('factor:tablet'), findsOneWidget);
        expect(find.text('size:820x1080'), findsOneWidget);
        expect(find.text('count:1'), findsOneWidget);

        // Expand again and switch to 电视
        await tester.tap(find.text('平板'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('电视'));
        await tester.pumpAndSettle();
        expect(find.text('factor:tv'), findsOneWidget);
        expect(find.text('size:1280x720'), findsOneWidget);
        expect(find.text('count:1'), findsOneWidget);

        // Expand again and switch back to PC端
        await tester.tap(find.text('电视'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('PC端'));
        await tester.pumpAndSettle();
        expect(find.text('size:1400x900'), findsOneWidget);
        expect(find.text('count:1'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
