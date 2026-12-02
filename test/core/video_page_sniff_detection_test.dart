import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/hiker_browser_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

void main() {
  setUp(() {
    HikerBrowserService.instance.debugSniffOverride = null;
    debugExecuteMediaActionOverride = null;
  });

  tearDown(() {
    HikerBrowserService.instance.debugSniffOverride = null;
    debugExecuteMediaActionOverride = null;
  });

  test('1. isWebVideoPage 与 needsHikerVideoResolution 精确识别伪静态播放页与显式 video:// 协议且不误伤直链', () {
    expect(needsHikerVideoResolution('video://https://www.ttdm7.me/vod/5787/'), isTrue);
    expect(needsHikerVideoResolution('video://https://www.ttdm7.me/vod/5787/;{Referer@https://www.ttdm7.me/}'), isTrue);
    expect(needsHikerVideoResolution('https://www.ttdm7.me/vod-play/5787-2-1/'), isTrue);
    expect(needsHikerVideoResolution('hiker://videohttps://site.test/vodplay/99-1-1'), isTrue);
    expect(needsHikerVideoResolution('https://site.test/play/123.html'), isTrue);
    expect(needsHikerVideoResolution('https://site.test/watch/456'), isTrue);

    expect(needsHikerVideoResolution('video://https://example.com/42.mp4'), isFalse);
    expect(needsHikerVideoResolution('https://cdn.example.com/vod/12345/index.m3u8'), isFalse);
    expect(needsHikerVideoResolution('https://cn-gdgz.bilivideo.com/upgcxcode/123/456'), isFalse);
    expect(needsHikerVideoResolution('http://127.0.0.1:19896/proxy?url=https://www.ttdm7.me/vod-play/5787-2-1/'), isFalse);
    expect(needsHikerVideoResolution('file:///tmp/movie.mp4'), isFalse);
  });

  test('2. resolveHikerVideoSource 针对 video:///vod/ 与 /vod-play/ 调用无头嗅探并返回流及防盗链头', () async {
    final sniffCalls = <String>[];
    HikerBrowserService.instance.debugSniffOverride = (targetUrl, headers) async {
      sniffCalls.add(targetUrl);
      return (
        url: 'https://cdn.ttdm7.me/hls/5787/index.m3u8',
        headers: {'Referer': targetUrl, 'User-Agent': 'SniffUA/1.0'},
      );
    };

    final res1 = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: '默认线路', url: 'video://https://www.ttdm7.me/vod/5787/'),
      ruleTitle: '书签UI',
      detailUrl: 'https://www.ttdm7.me/vod/5787/',
      position: 0,
      cancelled: Completer<void>().future,
    );
    expect(res1.length, 1);
    expect(res1.first.url, 'https://cdn.ttdm7.me/hls/5787/index.m3u8');
    expect(res1.first.headers['Referer'], 'https://www.ttdm7.me/vod/5787/');

    final res2 = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: '默认线路', url: 'https://www.ttdm7.me/vod-play/5787-2-1/'),
      ruleTitle: '书签UI',
      detailUrl: 'https://www.ttdm7.me/vod/5787/',
      position: 0,
      cancelled: Completer<void>().future,
    );
    expect(res2.length, 1);
    expect(res2.first.url, 'https://cdn.ttdm7.me/hls/5787/index.m3u8');
    expect(sniffCalls, ['https://www.ttdm7.me/vod/5787/', 'https://www.ttdm7.me/vod-play/5787-2-1/']);

    // 直链 .mp4 不应误触发嗅探
    final directRes = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: '直链', url: 'video://https://example.com/42.mp4'),
      ruleTitle: '书签UI',
      detailUrl: null,
      position: 0,
      cancelled: Completer<void>().future,
    );
    expect(directRes.first.url, 'https://example.com/42.mp4');
    expect(sniffCalls.length, 2);
  });

  test('3. 容器格式识别失败（如本地代理返回 HTML 报 Failed to recognize file format.）自动单次转无头嗅探兜底', () async {
    final sniffCalls = <String>[];
    HikerBrowserService.instance.debugSniffOverride = (targetUrl, headers) async {
      sniffCalls.add(targetUrl);
      return (
        url: 'https://stream.example.com/recovered/index.m3u8',
        headers: {'Referer': 'https://www.ttdm7.me/'},
      );
    };

    final tracker = EpisodeRecoveryTracker();
    final step1 = PlayerRecoveryCoordinator.decideRecoveryStep(
      errorText: 'Failed to recognize file format.',
      activeUrl: 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fwww.ttdm7.me%2Fcustom-route%2F',
      upstreamUrl: 'https://www.ttdm7.me/custom-route/',
      tracker: tracker,
      hasRemainingTracksOrBackups: false,
      hasLazyAction: false,
    );
    expect(step1, RecoveryStep.headlessSniffFallback);

    String? reopenedUrl;
    Map<String, String>? reopenedHeaders;
    final recovered = await PlayerTrackController.handlePlaybackError(
      errorText: 'Failed to recognize file format.',
      request: Completer<void>(),
      tracker: tracker,
      resolvedPlayUrl: 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fwww.ttdm7.me%2Fcustom-route%2F',
      currentTrack: const M3u8Track(label: '默认线路', url: 'https://www.ttdm7.me/custom-route/', bandwidth: 0, isDefault: true),
      m3u8Tracks: const [],
      failedTrackUrls: <String>{},
      episodes: null,
      currentEpIndex: 0,
      currentBackupIndex: 0,
      defaultVideoUrl: 'https://www.ttdm7.me/custom-route/',
      isCurrentEpisode: (_) => true,
      disableHwDecode: () async {},
      reopenMedia: (_, {required bool forceProxy}) async => false,
      markTrackFailed: (_) {},
      tryFailoverToBackup: () async => false,
      trySelfHealLazy: () async => false,
      trySniffAndReopen: (url, headers) async {
        reopenedUrl = url;
        reopenedHeaders = headers;
        return true;
      },
    );

    expect(recovered, isTrue);
    expect(tracker.hasTriedSniffFallback, isTrue);
    expect(sniffCalls, ['https://www.ttdm7.me/custom-route/']);
    expect(reopenedUrl, 'https://stream.example.com/recovered/index.m3u8');
    expect(reopenedHeaders?['Referer'], 'https://www.ttdm7.me/');

    // 第二次若再次失败不得无限循环触发嗅探
    final step2 = PlayerRecoveryCoordinator.decideRecoveryStep(
      errorText: 'Failed to recognize file format.',
      activeUrl: reopenedUrl,
      upstreamUrl: 'https://www.ttdm7.me/custom-route/',
      tracker: tracker,
      hasRemainingTracksOrBackups: false,
      hasLazyAction: false,
    );
    expect(step2, isNot(RecoveryStep.headlessSniffFallback));
  });
}
