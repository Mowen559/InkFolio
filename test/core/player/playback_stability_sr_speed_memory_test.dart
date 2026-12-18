import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:deepcloud_mobile/core/player/episode_preloader_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_cenc_proxy_handler.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_catalog.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_cue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _RecordingRatePlatformPlayer extends PlatformPlayer {
  _RecordingRatePlatformPlayer()
      : super(configuration: const PlayerConfiguration());

  final List<(String, String)> setPropertiesLog = [];
  double appliedRate = 1.0;

  Future<void> setProperty(String property, String value) async {
    setPropertiesLog.add((property, value));
  }

  @override
  Future<void> setRate(double rate) async {
    appliedRate = rate;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ActiveMediaCoordinator.instance.resetForTest();
  });

  test('applyPlaybackRateWithAvSync 在倍速时自动切换 framedrop=vo 与 bilinear 缩放并在回常速恢复', () async {
    final platform = _RecordingRatePlatformPlayer();
    final player = Player(platformPlayer: platform);

    await applyPlaybackRateWithAvSync(player, 2.0);
    expect(platform.appliedRate, 2.0);
    expect(platform.setPropertiesLog, contains(('framedrop', 'vo')));
    expect(platform.setPropertiesLog, contains(('scale', 'bilinear')));
    expect(platform.setPropertiesLog, contains(('cscale', 'bilinear')));
    expect(platform.setPropertiesLog, contains(('dscale', 'bilinear')));
    expect(platform.setPropertiesLog.any((e) => e.$1 == 'glsl-shaders'), isFalse);

    platform.setPropertiesLog.clear();
    await applyPlaybackRateWithAvSync(player, 3.0);
    expect(platform.setPropertiesLog, contains(('glsl-shaders', '')));

    platform.setPropertiesLog.clear();
    await applyPlaybackRateWithAvSync(player, 1.0);
    expect(platform.appliedRate, 1.0);
    expect(platform.setPropertiesLog, contains(('framedrop', 'decoder+vo')));
  });

  test('VideoThumbnailCatalog 严格受限 maxCues=160 防止长片浏览内存无限膨胀', () {
    final catalog = VideoThumbnailCatalog();
    catalog.select('id_long_movie', duration: const Duration(hours: 3));
    for (var i = 0; i < 200; i++) {
      catalog.publish(
        'id_long_movie',
        VideoThumbnailCue(
          start: Duration(seconds: i * 10),
          end: Duration(seconds: (i + 1) * 10),
          imageUri: Uri.parse('mem://$i'),
        ),
      );
    }
    expect(catalog.cues.length, VideoThumbnailCatalog.maxCues);
    expect(EpisodePreloaderService.maxCachedEntries, 6);
    HikerCencProxyHandler.clearCache();
  });

  testWidgets('PlayerLaunchGuard.pushNamedVideoPlayer 压入全屏前暂停旧活跃视频槽位', (tester) async {
    var pausedOld = false;
    ActiveMediaCoordinator.instance.claimVideoSlot(onPause: () => pausedOld = true);
    await tester.pumpWidget(
      MaterialApp(
        routes: {'/player': (_) => const SizedBox.shrink()},
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => PlayerLaunchGuard.pushNamedVideoPlayer(
              ctx,
              arguments: const {'videoUrl': 'https://example.com/a.m3u8', 'title': 'A'},
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(pausedOld, isTrue);
  });
}
