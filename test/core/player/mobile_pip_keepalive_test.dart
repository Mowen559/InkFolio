import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    VideoPipManager.instance.resetKeepaliveForTest();
  });

  test('updateKeepaliveMeta 正确发送标题与播放态并对相同状态去重', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    VideoPipManager.instance.debugInvokeOverride = (method, args) async {
      calls.add((method, args));
    };

    await VideoPipManager.instance.updateKeepaliveMeta(title: '星辰大海', isPlaying: true);
    await VideoPipManager.instance.updateKeepaliveMeta(title: '星辰大海', isPlaying: true);
    await VideoPipManager.instance.updateKeepaliveMeta(title: '星辰大海', isPlaying: false);

    expect(calls.length, 2);
    expect(calls[0].$1, 'updateKeepaliveMeta');
    expect(calls[0].$2, {'title': '星辰大海', 'isPlaying': true});
    expect(calls[1].$2, {'title': '星辰大海', 'isPlaying': false});
  });

  test('updateKeepaliveMeta 透传 canPrev / canNext 并在状态变化时触发更新', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    VideoPipManager.instance.debugInvokeOverride = (method, args) async {
      calls.add((method, args));
    };

    await VideoPipManager.instance.updateKeepaliveMeta(
      title: '测试剧 - 第2集',
      isPlaying: true,
      canPrev: true,
      canNext: true,
    );
    await VideoPipManager.instance.updateKeepaliveMeta(
      title: '测试剧 - 第2集',
      isPlaying: true,
      canPrev: true,
      canNext: true,
    );
    await VideoPipManager.instance.updateKeepaliveMeta(
      title: '测试剧 - 第3集',
      isPlaying: true,
      canPrev: true,
      canNext: false,
    );

    expect(calls.length, 2);
    expect(calls[0].$2, {
      'title': '测试剧 - 第2集',
      'isPlaying': true,
      'canPrev': true,
      'canNext': true,
    });
    expect(calls[1].$2, {
      'title': '测试剧 - 第3集',
      'isPlaying': true,
      'canPrev': true,
      'canNext': false,
    });
  });

  test('SystemPipReadiness 仅在已初始化、首帧完成且无错时允许自动画中画', () {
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
  });
}
