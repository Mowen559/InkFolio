import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingPlayer extends PlatformPlayer {
  _RecordingPlayer() : super(configuration: const PlayerConfiguration());

  final opened = <Media>[];

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add(playable as Media);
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
}
