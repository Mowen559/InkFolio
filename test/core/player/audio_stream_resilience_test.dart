import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_stream_resilience_helper.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';

void main() {
  test('Live 电台指数退避计算 (1s -> 2s -> 4s -> null) 与 ICY StreamTitle 解析', () {
    expect(AudioStreamResilienceHelper.computeLiveReconnectDelay(0), const Duration(seconds: 1));
    expect(AudioStreamResilienceHelper.computeLiveReconnectDelay(1), const Duration(seconds: 2));
    expect(AudioStreamResilienceHelper.computeLiveReconnectDelay(2), const Duration(seconds: 4));
    expect(AudioStreamResilienceHelper.computeLiveReconnectDelay(3), isNull);

    expect(
      AudioStreamResilienceHelper.parseLiveProgramTitle("StreamTitle='午夜故事会 - 第3期';StreamUrl='';"),
      '午夜故事会 - 第3期',
    );
    expect(AudioStreamResilienceHelper.parseLiveProgramTitle('新闻广播 Live'), '新闻广播 Live');
  });

  test('M3U8 本地代理生成单次 no_clean=1 回退 URL 且不循环，AudioTrack 支持 extractAudioOnly 与代理包装', () async {
    const proxied = 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fcdn.example.com%2Fa.m3u8';
    final fallback = AudioStreamResilienceHelper.buildNoCleanFallbackUrl(proxied);
    expect(fallback, isNotNull);
    expect(Uri.parse(fallback!).queryParameters['no_clean'], '1');
    expect(AudioStreamResilienceHelper.buildNoCleanFallbackUrl(fallback), isNull);

    const track = AudioTrack(
      id: 'v_audio_1',
      title: '纯听视频课程',
      url: 'https://cdn.example.com/lecture.m3u8',
      audioMode: AudioMode.podcast,
      extractAudioOnly: true,
    );
    final prepared = await AudioStreamResilienceHelper.prepareAudioTarget(track.url, track: track);
    expect(prepared.url.isNotEmpty, isTrue);
  });
}
