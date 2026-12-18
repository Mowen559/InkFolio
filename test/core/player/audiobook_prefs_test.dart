import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audiobook_prefs_helper.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';

void main() {
  setUp(() {
    AudiobookPrefsHelper.resetForTest();
  });

  test('按 bookId 独立持久化倍速与片头/片尾跳过规则，切换书籍互不串味且音乐独立还原', () async {
    final store = <String, String>{};
    AudiobookPrefsHelper.debugGetVarOverride = (k) async => store[k];
    AudiobookPrefsHelper.debugPutVarOverride = (k, v) async => store[k] = v;

    const bookA = AudioTrack(
      id: 'a_1',
      title: '第1章',
      url: 'https://example.com/a1.mp3',
      audioMode: AudioMode.audiobook,
      isAudiobook: true,
      bookId: 'book_alpha',
    );
    const bookB = AudioTrack(
      id: 'b_1',
      title: '第1回',
      url: 'https://example.com/b1.mp3',
      audioMode: AudioMode.pingshu,
      bookId: 'book_beta',
    );
    const musicTrack = AudioTrack(
      id: 'm_1',
      title: '晴天',
      url: 'https://example.com/m1.mp3',
      audioMode: AudioMode.music,
    );

    final keyA = AudiobookPrefsHelper.resolveBookKey(bookA);
    final keyB = AudiobookPrefsHelper.resolveBookKey(bookB);
    final keyMusic = AudiobookPrefsHelper.resolveBookKey(musicTrack);
    expect(keyA, 'book_alpha');
    expect(keyB, 'book_beta');
    expect(keyMusic, '');

    await AudiobookPrefsHelper.saveBookPrefs(
      keyA,
      const AudiobookPrefs(playbackRate: 1.5, skipIntroSec: 12, skipOutroSec: 18, ascOrder: false),
    );
    await AudiobookPrefsHelper.setMusicBaseRate(1.0);

    // 清空内存缓存，验证持久化回读
    AudiobookPrefsHelper.resetForTest();
    AudiobookPrefsHelper.debugGetVarOverride = (k) async => store[k];
    AudiobookPrefsHelper.debugPutVarOverride = (k, v) async => store[k] = v;

    final loadedA = await AudiobookPrefsHelper.loadBookPrefs(keyA);
    final loadedB = await AudiobookPrefsHelper.loadBookPrefs(keyB);
    final loadedMusicRate = await AudiobookPrefsHelper.getMusicBaseRate();

    expect(loadedA.playbackRate, 1.5);
    expect(loadedA.skipIntroSec, 12);
    expect(loadedA.skipOutroSec, 18);
    expect(loadedA.ascOrder, isFalse);

    expect(loadedB.playbackRate, 1.0);
    expect(loadedB.skipIntroSec, 0);
    expect(loadedMusicRate, 1.0);
  });

  test('AudioTrack JSON 序列化与反序列化保持扩展有声模态字段', () {
    const radio = AudioTrack(
      id: 'r_1',
      title: '综合广播',
      url: 'https://example.com/live.m3u8',
      audioMode: AudioMode.radio,
      isLive: true,
      epgPipeline: 'fetchEpg',
      extractAudioOnly: true,
    );

    final roundtrip = AudioTrack.fromMap(radio.toMap());
    expect(roundtrip.effectiveAudioMode, AudioMode.radio);
    expect(roundtrip.isLive, isTrue);
    expect(roundtrip.epgPipeline, 'fetchEpg');
    expect(roundtrip.extractAudioOnly, isTrue);
  });
}
