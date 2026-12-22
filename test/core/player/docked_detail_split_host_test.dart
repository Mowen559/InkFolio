import 'package:deepcloud_mobile/presentation/pages/player/docked_player_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'DockedDetailSplitHost preserves player and detail state across portrait/landscape resize',
    (tester) async {
      int initCount = 0;
      int disposeCount = 0;

      Widget buildHost(Size size) {
        return MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: size),
            child: Scaffold(
              body: SizedBox(
                width: size.width,
                height: size.height,
                child: DockedDetailSplitHost(
                  player: _LifecycleProbeWidget(
                    onInit: () => initCount++,
                    onDispose: () => disposeCount++,
                  ),
                  detail: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildHost(const Size(390, 844)));
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.pumpWidget(buildHost(const Size(844, 390)));
      expect(initCount, 1);
      expect(disposeCount, 0);

      await tester.pumpWidget(buildHost(const Size(390, 844)));
      expect(initCount, 1);
      expect(disposeCount, 0);
    },
  );
}

class _LifecycleProbeWidget extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDispose;
  const _LifecycleProbeWidget({required this.onInit, required this.onDispose});

  @override
  State<_LifecycleProbeWidget> createState() => _LifecycleProbeWidgetState();
}

class _LifecycleProbeWidgetState extends State<_LifecycleProbeWidget> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}
