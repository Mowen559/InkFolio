import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_lifecycle_guard.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';

class _RecordingPlatformPlayer extends PlatformPlayer {
  _RecordingPlatformPlayer({this.onPropertyWrite})
      : super(configuration: const PlayerConfiguration());

  final void Function(String key, String value)? onPropertyWrite;
  final List<(String, String)> setPropertiesLog = [];
  final List<List<String>> commandsLog = [];
  int disposeCalls = 0;

  @override
  Future<void> dispose() async {
    disposeCalls++;
    isDisposing = true;
    await super.dispose();
  }

  Future<void> setProperty(String property, String value) async {
    setPropertiesLog.add((property, value));
    onPropertyWrite?.call(property, value);
  }

  Future<void> command(List<String> args) async {
    commandsLog.add(args);
  }
}

void main() {
  group('PlayerLifecycleGuard 与起播早退取消测试', () {
    test('disposePlayerSafely 幂等且能识别 platform.isDisposing 状态', () async {
      final platform = _RecordingPlatformPlayer();
      final player = Player(platformPlayer: platform);

      expect(isPlayerDisposed(player), isFalse);
      platform.isDisposing = true;
      expect(isPlayerDisposed(player), isTrue);

      final platform2 = _RecordingPlatformPlayer();
      final player2 = Player(platformPlayer: platform2);
      disposePlayerSafely(player2);
      disposePlayerSafely(player2);
      await Future<void>.delayed(Duration.zero);

      expect(isPlayerDisposed(player2), isTrue);
      expect(platform2.disposeCalls, 1);
    });

    test('configurePlayerDirectAndUa 在中途取消或销毁后立即中止后续属性注入', () async {
      var cancelled = false;
      late _RecordingPlatformPlayer platform;
      platform = _RecordingPlatformPlayer(
        onPropertyWrite: (key, _) {
          if (platform.setPropertiesLog.length >= 3) {
            cancelled = true;
          }
        },
      );
      final player = Player(platformPlayer: platform);

      await configurePlayerDirectAndUa(
        player,
        userAgent: 'TestAgent/1.0',
        isCancelled: () => cancelled,
      );

      expect(platform.setPropertiesLog.length, lessThanOrEqualTo(4));

      final afterCount = platform.setPropertiesLog.length;
      disposePlayerSafely(player);
      await configurePlayerStreamingPerformance(player);
      await configurePlayerAvSync(player);
      await configurePlayerExternalAudio(player, audioUrl: 'https://example.com/a.m4s');

      expect(platform.setPropertiesLog.length, afterCount);
      expect(platform.commandsLog, isEmpty);
    });

    test('VideoFastLoaderService.prewarmM3u8Segments 收到 cancelled 后放弃预热分片请求', () async {
      final segmentHits = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final cancelCompleter = Completer<void>();
      server.listen((req) async {
        if (req.uri.path == '/playlist.m3u8') {
          if (!cancelCompleter.isCompleted) {
            cancelCompleter.complete();
          }
          req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXTINF:5.0,\nseg1.ts\n');
        } else {
          segmentHits.add(req.uri.path);
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      await VideoFastLoaderService.instance.prewarmM3u8Segments(
        'http://127.0.0.1:${server.port}/playlist.m3u8',
        cancelled: cancelCompleter.future,
      );

      expect(segmentHits, isEmpty);
    });

    test('切至兼容软解后复配 configurePlayerDirectAndUa 仍守住 hwdec=no 与 4MiB 探测窗口', () async {
      final platform = _RecordingPlatformPlayer();
      final player = Player(platformPlayer: platform);

      await configurePlayerDirectAndUa(player, targetUrl: 'https://example.com/a.m3u8');
      await setPlayerHardwareDecodeEnabled(player, enabled: false);
      await configurePlayerDirectAndUa(
        player,
        targetUrl: 'http://127.0.0.1:8080/live.m3u8',
        isLiveStream: true,
      );

      final lastValues = <String, String>{};
      for (final entry in platform.setPropertiesLog) {
        lastValues[entry.$1] = entry.$2;
      }
      expect(lastValues['hwdec'], 'no');
      expect(lastValues['vd-lavc-dr'], 'no');
      expect(lastValues['demuxer-lavf-probesize'], '4194304');
      expect(lastValues['demuxer-lavf-analyzeduration'], '2.5');
    });
  });
}
