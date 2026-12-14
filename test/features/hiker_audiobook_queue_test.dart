import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/player/audio_queue_preloader.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingPlayer extends PlatformPlayer {
  _RecordingPlayer() : super(configuration: const PlayerConfiguration());

  final opened = <Media>[];
  final seeked = <Duration>[];

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add(playable as Media);
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration duration) async {
    seeked.add(duration);
  }

  void emitTiming({required Duration position, required Duration duration}) {
    if (!durationController.isClosed) durationController.add(duration);
    if (!positionController.isClosed) positionController.add(position);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Each audiobook chapter resolves its own action and headers', () async {
    final directory = await Directory.systemTemp.createTemp('hiker-audiobook-');
    AppDatabase.ensureFfiInitialized();
    await databaseFactory.setDatabasesPath(directory.path);
    final db = await AppDatabase.instance.database;
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      await directory.delete(recursive: true);
    });

    final platform = _RecordingPlayer();
    final audio = AudioService.withPlayer(Player(platformPlayer: platform));
    addTearDown(audio.dispose);
    final rule =
        HikerRule(id: 'audiobook', title: '听书测试', url: 'hiker://empty');
    const first = AudioTrack(
      id: '1',
      title: '第一章',
      url: 'https://media.test/chapter1.mp3;{Cookie@chapter=1}',
    );
    final second = AudioTrack(
      id: '2',
      title: '第二章',
      url: jsonEncode({
        'urls': [
          "hiker://empty@lazyRule=.js:return 'https://media.test/' + "
              "MY_PARAMS.track + ';{Cookie@chapter=2}';",
        ],
        'headers': {'Referer': 'https://book.test/2', 'cookie': 'stale=1'},
      }),
      rule: rule,
      pageParams: const {'track': 'open'},
    );

    await audio.playTrack(first, playlist: [first, second]);
    await audio.next();

    expect(audio.currentIndex, 1);
    expect(platform.opened.map((media) => media.uri), [
      'https://media.test/chapter1.mp3',
      'https://media.test/open',
    ]);
    expect(platform.opened.first.httpHeaders, {'Cookie': 'chapter=1'});
    expect(platform.opened.last.httpHeaders, {
      'Referer': 'https://book.test/2',
      'Cookie': 'chapter=2',
    });
  });

  test('Audiobook pause flushes history progress & breakpoint and restores on replay', () async {
    final directory = await Directory.systemTemp.createTemp('hiker-audiobook-progress-');
    AppDatabase.ensureFfiInitialized();
    await databaseFactory.setDatabasesPath(directory.path);
    final db = await AppDatabase.instance.database;
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      await directory.delete(recursive: true);
    });

    final platform = _RecordingPlayer();
    final audio = AudioService.withPlayer(Player(platformPlayer: platform));
    addTearDown(audio.dispose);
    const detailUrl = 'https://book.test/album/100';
    final rule = HikerRule(id: 'ab-prog', title: '听书进度规则', url: 'https://book.test');
    final ch1 = AudioTrack(
      id: 'ch1',
      title: '第01集 初入',
      artist: '听书进度规则',
      album: '斗破无上',
      url: 'https://media.test/ch1.mp3',
      ruleTitle: rule.title,
      detailUrl: detailUrl,
      sourceUrl: 'https://book.test/play/1',
      rule: rule,
      isAudiobook: true,
      bookId: detailUrl,
      chapterIndex: 0,
    );
    final ch2 = AudioTrack(
      id: 'ch2',
      title: '第02集 突破',
      artist: '听书进度规则',
      album: '斗破无上',
      url: 'https://media.test/ch2.mp3',
      ruleTitle: rule.title,
      detailUrl: detailUrl,
      sourceUrl: 'https://book.test/play/2',
      rule: rule,
      isAudiobook: true,
      bookId: detailUrl,
      chapterIndex: 1,
    );

    await audio.playTrack(ch2, playlist: [ch1, ch2]);
    platform.emitTiming(
      position: const Duration(seconds: 42),
      duration: const Duration(seconds: 180),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await audio.pause();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(await AppDatabase.instance.getAudiobookProgress(detailUrl, 1), 42000);
    final historyRow = await AppDatabase.instance.getDetailHistory(rule.title, detailUrl);
    expect(historyRow, isNotNull);
    expect(historyRow!['progress'], 42);
    expect(historyRow['duration'], 180);
    expect(historyRow['episode_title'], '第02集 突破');

    platform.seeked.clear();
    await audio.playTrack(ch2, playlist: [ch1, ch2]);
    expect(platform.seeked, [const Duration(milliseconds: 42000)]);
  });

  test('AudioService pre-resolves next chapter in background and reuses cache on next()', () async {
    final directory = await Directory.systemTemp.createTemp('hiker-audiobook-prefetch-');
    AppDatabase.ensureFfiInitialized();
    await databaseFactory.setDatabasesPath(directory.path);
    final db = await AppDatabase.instance.database;
    final preloader = AudioQueuePreloader.instance;
    preloader.clear();
    preloader.prefetchDelay = Duration.zero;
    final resolveCalls = <String, int>{};
    preloader.debugResolverOverride = (track, pos) async {
      resolveCalls[track.id] = (resolveCalls[track.id] ?? 0) + 1;
      return (
        url: 'https://cdn.test/${track.id}.mp3',
        headers: {'Referer': 'https://book.test'},
        lyric: null,
      );
    };
    addTearDown(() async {
      preloader.clear();
      preloader.prefetchDelay = const Duration(milliseconds: 900);
      preloader.debugResolverOverride = null;
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      await directory.delete(recursive: true);
    });

    final platform = _RecordingPlayer();
    final audio = AudioService.withPlayer(Player(platformPlayer: platform));
    addTearDown(audio.dispose);
    const detailUrl = 'https://book.test/album/200';
    final rule = HikerRule(id: 'ab-pre', title: '听书预缓存规则', url: 'https://book.test');
    final ch1 = AudioTrack(
      id: 'ch1', title: '第01集', artist: '听书预缓存规则', album: '神墓',
      url: 'https://book.test/ep/1@lazyRule=.js:input', ruleTitle: rule.title,
      detailUrl: detailUrl, sourceUrl: 'https://book.test/ep/1@lazyRule=.js:input',
      rule: rule, isAudiobook: true, bookId: detailUrl, chapterIndex: 0,
    );
    final ch2 = AudioTrack(
      id: 'ch2', title: '第02集', artist: '听书预缓存规则', album: '神墓',
      url: 'https://book.test/ep/2@lazyRule=.js:input', ruleTitle: rule.title,
      detailUrl: detailUrl, sourceUrl: 'https://book.test/ep/2@lazyRule=.js:input',
      rule: rule, isAudiobook: true, bookId: detailUrl, chapterIndex: 1,
    );

    await audio.playTrack(ch1, playlist: [ch1, ch2]);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(resolveCalls['ch1'], 1);
    expect(resolveCalls['ch2'], 1);

    await audio.next();
    expect(resolveCalls['ch2'], 1);
    expect(platform.opened.last.uri, 'https://cdn.test/ch2.mp3');
  });
}
