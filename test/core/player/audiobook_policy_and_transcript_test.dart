import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audiobook_playback_policy.dart';
import 'package:deepcloud_mobile/core/player/lyrics/audiobook_transcript_helper.dart';
import 'package:deepcloud_mobile/core/player/models/audio_sound_effect_config.dart';
import 'package:deepcloud_mobile/core/player/models/lrc_parser.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/core/player/sleep_timer_service.dart';

void main() {
  test('AudiobookPlaybackPolicy 支持防重入片头/片尾跳过、音乐豁免及 ±15s/+30s 边界夹紧', () {
    final policy = AudiobookPlaybackPolicy();
    const book = AudioTrack(
      id: 'ep_1',
      title: '第1章',
      url: 'https://example.com/1.mp3',
      audioMode: AudioMode.audiobook,
    );
    const music = AudioTrack(
      id: 'song_1',
      title: '夜曲',
      url: 'https://example.com/song.mp3',
      audioMode: AudioMode.music,
    );

    // 音乐模式绝不跳过
    expect(
      policy.checkIntroSkip(track: music, position: const Duration(seconds: 2), requestSeq: 1, skipIntroSec: 15),
      isNull,
    );

    // 听书片头只触发一次
    expect(
      policy.checkIntroSkip(track: book, position: const Duration(seconds: 2), requestSeq: 1, skipIntroSec: 15),
      const Duration(seconds: 15),
    );
    expect(
      policy.checkIntroSkip(track: book, position: const Duration(seconds: 3), requestSeq: 1, skipIntroSec: 15),
      isNull,
    );

    // 断点续听抑制片头跳过
    policy.suppressIntroForCurrentSession();
    expect(
      policy.checkIntroSkip(track: book, position: const Duration(seconds: 2), requestSeq: 2, skipIntroSec: 15),
      isNull,
    );

    // 拖动时不误触发片尾；松手进入片尾区间仅触发一次
    expect(
      policy.checkOutroTrigger(
        track: book,
        position: const Duration(seconds: 90),
        duration: const Duration(seconds: 100),
        requestSeq: 1,
        skipOutroSec: 12,
        isUserSeeking: true,
      ),
      isFalse,
    );
    expect(
      policy.checkOutroTrigger(
        track: book,
        position: const Duration(seconds: 90),
        duration: const Duration(seconds: 100),
        requestSeq: 1,
        skipOutroSec: 12,
      ),
      isTrue,
    );
    expect(
      policy.checkOutroTrigger(
        track: book,
        position: const Duration(seconds: 92),
        duration: const Duration(seconds: 100),
        requestSeq: 1,
        skipOutroSec: 12,
      ),
      isFalse,
    );

    // ±15s / +30s 边界夹紧
    expect(
      AudiobookPlaybackPolicy.clampStepSeek(
        current: const Duration(seconds: 5),
        duration: const Duration(seconds: 120),
        deltaSeconds: -15,
      ),
      Duration.zero,
    );
    expect(
      AudiobookPlaybackPolicy.clampStepSeek(
        current: const Duration(seconds: 105),
        duration: const Duration(seconds: 120),
        deltaSeconds: 30,
      ),
      const Duration(seconds: 120),
    );
  });

  test('SleepTimerService 支持播完指定 N 集递减停止及兼容单集开关', () {
    final sleep = SleepTimerService.instance..cancel();
    sleep.setStopAfterChapters(2);
    expect(sleep.stopAfterChapters, 2);
    expect(sleep.stopAfterCurrent, isTrue);

    expect(sleep.consumeStopAfterCurrent(), isFalse);
    expect(sleep.stopAfterChapters, 1);

    expect(sleep.consumeStopAfterCurrent(), isTrue);
    expect(sleep.stopAfterChapters, 0);
    expect(sleep.isActive, isFalse);

    sleep.setStopAfterCurrent(true);
    expect(sleep.consumeStopAfterCurrent(), isTrue);
  });

  test('AudiobookTranscriptHelper 生成比例同步 LRC 且音效含 voice_clarity 预设', () {
    expect(kMusicEqPresets.any((p) => p.id == 'voice_clarity' && p.name == '有声清亮'), isTrue);

    final meta = AudiobookTranscriptHelper.parseAudiobookMeta('《凡人修仙传》 第015章 墨大夫', artist: '演播A');
    expect(meta.isAudiobook, isTrue);
    expect(meta.bookName, '凡人修仙传');
    expect(meta.chapterNumber, 15);

    final lrc = AudiobookTranscriptHelper.convertTextToSyncedTranscript('短句。\n这是第二段较长的正文描写内容用于比例分配测试。', 30);
    final lines = LrcParser.parse(lrc);
    expect(lines.length, 2);
    expect(lines[0].timeMs, 0);
    expect(lines[1].timeMs, greaterThan(2000));
  });
}
