import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:deepcloud_mobile/core/player/line_aggregator_helpers.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    PlayerQualityMemory.instance.clearForTesting();
  });

  test('calculateLineScore ranks dominant quality tiers without keyword stacking or unbounded index inversion', () {
    final s4k = LineAggregatorHelpers.calculateLineScore('4K', 0);
    final s4kLate = LineAggregatorHelpers.calculateLineScore('4K 原画', 30);
    final s2k = LineAggregatorHelpers.calculateLineScore('2K', 0);
    final sOrig = LineAggregatorHelpers.calculateLineScore('原画', 0);
    final s1080Marketing = LineAggregatorHelpers.calculateLineScore('1080P 官源 秒播 推荐 腾讯 阿里', 0);
    final s720Marketing = LineAggregatorHelpers.calculateLineScore('720P 腾讯 阿里 夸克 专线 推荐', 0);
    final sUnknownFirst = LineAggregatorHelpers.calculateLineScore('默认线路', 0);
    final s360Marketing = LineAggregatorHelpers.calculateLineScore('流畅 360P 官源 秒播 推荐', 0);

    expect(s4k, greaterThan(s2k));
    expect(s2k, greaterThan(sOrig));
    expect(sOrig, greaterThan(s1080Marketing));
    expect(s1080Marketing, greaterThan(s720Marketing));
    expect(s4kLate, greaterThan(sUnknownFirst));
    expect(s4kLate, greaterThan(s1080Marketing));
    expect(sUnknownFirst, greaterThan(s360Marketing));
  });

  test('PlayerQualityMemory distinguishes 原画 above 1080P for auto-upgrade', () {
    expect(PlayerQualityMemory.qualityTierRank('原画'), greaterThan(PlayerQualityMemory.qualityTierRank('1080P')));
    expect(
      PlayerQualityMemory.shouldAutoUpgrade(
        current: const M3u8Track(label: '1080P', url: 'https://cdn.example/1080.m3u8', bandwidth: 0),
        candidate: const M3u8Track(label: '原画', url: 'https://cdn.example/orig.mp4', bandwidth: 0),
      ),
      isTrue,
    );
  });

  test('MultiLineRacingEngine honors preferredQuality 720P over 8K and preserves Master M3U8 sibling tracks', () async {
    const masterPlaylist = '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=16000000,RESOLUTION=3840x2160\n'
        'https://cdn.example/4k.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080\n'
        'https://cdn.example/1080.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720\n'
        'https://cdn.example/720.m3u8\n';

    MultiLineRacingEngine.instance.debugHttpProbeOverride = (url, headers, cancelToken) async {
      if (url.contains('master.m3u8')) {
        return (statusCode: 200, data: utf8.encode(masterPlaylist), contentType: 'application/vnd.apple.mpegurl');
      }
      return (statusCode: 206, data: utf8.encode('#EXTM3U\n#EXTINF:5'), contentType: 'application/vnd.apple.mpegurl');
    };

    final payload = jsonEncode({
      'names': ['8K 专线', '自适应 Master'],
      'urls': ['https://cdn.example/8k.m3u8', 'https://cdn.example/master.m3u8'],
    });
    final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
      rawPlayUrl: payload,
      preferredQuality: '720P',
      staggerIntervalMs: 0,
      qualityGraceWindowMs: 400,
      overallTimeoutMs: 1500,
    );

    expect(winner.playUrl, 'https://cdn.example/720.m3u8');
    expect(winner.candidateTracks.first.url, 'https://cdn.example/720.m3u8');
    expect(winner.candidateTracks.any((t) => t.url == 'https://cdn.example/4k.m3u8'), isTrue);
    expect(winner.candidateTracks.any((t) => t.url == 'https://cdn.example/1080.m3u8'), isTrue);
  });

  test('probeHttpStream fails fast on HTML 403 without issuing a second GET', () async {
    int requests = 0;
    final dio = Dio();
    dio.httpClientAdapter = _FakeHtml403Adapter(onRequest: () => requests++);

    final res = await RacingQualityPolicy.probeHttpStream(
      dio,
      'https://cdn.example/forbidden.m3u8',
      const {},
      CancelToken(),
    );
    expect(res.statusCode, 403);
    expect(requests, 1);
  });
}

class _FakeHtml403Adapter implements HttpClientAdapter {
  _FakeHtml403Adapter({required this.onRequest});
  final void Function() onRequest;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    onRequest();
    final bytes = utf8.encode('<html><body>403 Forbidden</body></html>');
    return ResponseBody.fromBytes(
      bytes,
      403,
      headers: {
        'content-type': ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
