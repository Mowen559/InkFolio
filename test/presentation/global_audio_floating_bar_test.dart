import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/audio/audio_service.dart';
import 'package:deepcloud_mobile/presentation/components/global_audio_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('全局音频悬浮胶囊与大舞台生命周期测试', () {
    final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

    setUp(() {
      GlobalAudioService.instance.isStageOpen = false;
    });

    test('isStageOpen 状态应能驱动 isStageOpenNotifier 准确广播', () {
      final audio = GlobalAudioService.instance;
      expect(audio.isStageOpen, isFalse);

      bool notified = false;
      audio.isStageOpenNotifier.addListener(() {
        notified = true;
      });

      audio.isStageOpen = true;
      expect(audio.isStageOpen, isTrue);
      expect(notified, isTrue);

      audio.isStageOpen = false;
      expect(audio.isStageOpen, isFalse);
    });

    testWidgets('PopScope 在 AudioStagePage 退出时应同步重置 isStageOpen', (tester) async {
      final audio = GlobalAudioService.instance;
      audio.isStageOpen = true;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AudioStagePage()),
                    );
                  },
                  child: const Text('打开大舞台'),
                ),
              );
            },
          ),
        ),
      );

      // 模拟进入 AudioStagePage
      await tester.tap(find.text('打开大舞台'));
      await tester.pumpAndSettle();

      expect(audio.isStageOpen, isTrue);
      expect(find.byType(AudioStagePage), findsOneWidget);

      // 模拟手机系统返回手势 / pop
      navKey.currentState?.pop();
      await tester.pumpAndSettle();

      // 验证返回后 isStageOpen 立即同步恢复为 false
      expect(audio.isStageOpen, isFalse);
      expect(find.byType(AudioStagePage), findsNothing);
    });
  });
}
