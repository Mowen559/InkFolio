import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _FakePlayer extends Fake implements Player {}

class _FakeController extends Fake implements VideoController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pipChannel = MethodChannel('deepcloud/pip');
  final List<MethodCall> recordedCalls = [];

  setUp(() {
    recordedCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pipChannel, (MethodCall call) async {
      recordedCalls.add(call);
      switch (call.method) {
        case 'isSystemPipSupported':
          return true;
        case 'isInSystemPip':
          return false;
        case 'setAutoPipOnLeave':
          return true;
        case 'enterSystemPip':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pipChannel, null);
  });

  group('SystemPipReadiness 准入与直退守卫', () {
    test('未出首帧、正在解析、未初始化、暂停或报错时严禁开启自动系统画中画', () {
      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: false,
          hasRenderedFirstFrame: false,
          resolvingSource: true,
          hasPlaybackError: false,
          isPlaying: true,
        ),
        isFalse,
      );

      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: false,
          resolvingSource: false,
          hasPlaybackError: false,
          isPlaying: true,
        ),
        isFalse,
      );

      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: true,
          hasPlaybackError: false,
          isPlaying: true,
        ),
        isFalse,
      );

      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: false,
          hasPlaybackError: true,
          isPlaying: true,
        ),
        isFalse,
      );

      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: false,
          hasPlaybackError: false,
          isPlaying: false,
        ),
        isFalse,
      );

      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: true,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: false,
          hasPlaybackError: false,
          isPlaying: true,
        ),
        isFalse,
      );
    });

    test('仅非内嵌、已初始化、已出首帧、未解析、无错误且播放中才允许自动系统画中画', () {
      expect(
        SystemPipReadiness.shouldAllowAutoPip(
          embeddedMode: false,
          handedOffToPip: false,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: false,
          hasPlaybackError: false,
          isPlaying: true,
        ),
        isTrue,
      );
    });

    test('手动系统画中画仅在已出首帧且无报错/非解析态放行', () {
      expect(
        SystemPipReadiness.canEnterManualPip(
          isInitialized: true,
          hasRenderedFirstFrame: false,
          resolvingSource: false,
          hasPlaybackError: false,
        ),
        isFalse,
      );
      expect(
        SystemPipReadiness.canEnterManualPip(
          isInitialized: true,
          hasRenderedFirstFrame: true,
          resolvingSource: false,
          hasPlaybackError: false,
        ),
        isTrue,
      );
    });

    test('未出首帧或播放失败时允许直接退出播放器（仅选集抽屉开启时先收起抽屉）', () {
      expect(
        SystemPipReadiness.shouldAllowDirectExit(
          hasRenderedFirstFrame: false,
          hasPlaybackError: false,
          showEpisodeDrawer: false,
        ),
        isTrue,
      );
      expect(
        SystemPipReadiness.shouldAllowDirectExit(
          hasRenderedFirstFrame: true,
          hasPlaybackError: true,
          showEpisodeDrawer: false,
        ),
        isTrue,
      );
      expect(
        SystemPipReadiness.shouldAllowDirectExit(
          hasRenderedFirstFrame: false,
          hasPlaybackError: false,
          showEpisodeDrawer: true,
        ),
        isFalse,
      );
      expect(
        SystemPipReadiness.shouldAllowDirectExit(
          hasRenderedFirstFrame: true,
          hasPlaybackError: false,
          showEpisodeDrawer: false,
        ),
        isFalse,
      );
    });
  });

  group('VideoPipManager 通道状态同步与关闭事件', () {
    test('ensureChannelInitialized 正确响应 onSystemPipChanged 与 onSystemPipDismissed', () async {
      final mgr = VideoPipManager.instance;
      mgr.ensureChannelInitialized();
      final initialDismissTick = mgr.systemPipDismissedTick.value;

      const codec = StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'deepcloud/pip',
        codec.encodeMethodCall(const MethodCall('onSystemPipChanged', true)),
        (_) {},
      );
      expect(mgr.isInSystemPip.value, isTrue);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'deepcloud/pip',
        codec.encodeMethodCall(const MethodCall('onSystemPipDismissed')),
        (_) {},
      );
      expect(mgr.isInSystemPip.value, isFalse);
      expect(mgr.systemPipDismissedTick.value, initialDismissTick + 1);
    });

    test('VideoPipSession.copyWithSnapshot 保留 isMediaOpened 标记', () {
      final session = VideoPipSession(
        player: _FakePlayer(),
        controller: _FakeController(),
        videoUrl: 'https://example.com/v.m3u8',
        title: 'Test',
        isMediaOpened: false,
      );
      expect(session.isMediaOpened, isFalse);
      final snap = session.copyWithSnapshot(lastPosition: const Duration(seconds: 12));
      expect(snap.isMediaOpened, isFalse);
      expect(snap.lastPosition, const Duration(seconds: 12));
    });
  });
}
