import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:deepcloud_mobile/presentation/components/global_video_pip_overlay.dart';

void main() {
  testWidgets('视频小窗中枢与全局悬浮层：无活跃小窗时安全隐匿且平台能力查询不抛异常', (tester) async {
    final navKey = GlobalKey<NavigatorState>();
    expect(VideoPipManager.instance.hasActivePip, isFalse);

    final supported = await VideoPipManager.instance.isSystemPipSupported();
    expect(supported, isA<bool>());

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: Stack(
          children: [
            const Scaffold(body: Center(child: Text('Home'))),
            GlobalVideoPipOverlay(navigatorKey: navKey),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Home'), findsOneWidget);
    expect(find.byIcon(Icons.open_in_full_rounded), findsNothing);
  });
}
