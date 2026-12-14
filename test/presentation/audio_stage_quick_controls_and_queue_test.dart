import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_audio_queue_builder.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/audio/audio_stage_track_actions.dart';
import 'package:deepcloud_mobile/presentation/components/audio/playlist_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/audio_stage_page.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    DslEpisodePlayResolver.debugResolveOverride = null;
    AppDatabase.instance.setDatabaseForTesting(null);
    AudioService.instance.setLoopMode(AudioLoopMode.sequence);
  });

  tearDown(() {
    DslEpisodePlayResolver.debugResolveOverride = null;
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  test('AudioStageFavoriteHelper toggles hk_favorites and preserves audio metadata for DSL favorites', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    final detailUri = DslHistoryFavoriteBridge.buildDetailUri('zhenyin-music', {
      'id': '228908',
      'kwRid': '228908',
      'title': '晴天',
      'artist': '周杰伦',
      'cover': 'https://img.example.invalid/qt.jpg',
      'mediaType': 'audio',
    });

    final track = AudioTrack(
      id: 'dsl_zhenyin-music_0_228908',
      title: '晴天',
      artist: '周杰伦',
      url: 'https://stream.example.invalid/qt.mp3',
      coverUrl: 'https://img.example.invalid/qt.jpg',
      ruleTitle: '枕音',
      detailUrl: detailUri,
    );

    expect(await AudioStageFavoriteHelper.isFavorited(track), isFalse);
    final added = await AudioStageFavoriteHelper.toggleFavorite(track);
    expect(added, isTrue);
    expect(await AudioStageFavoriteHelper.isFavorited(track), isTrue);

    final favList = await DslHistoryFavoriteBridge.loadFavoritesForDsl(
      'zhenyin-music',
      appName: '枕音',
      currentAppOnly: true,
    );
    expect(favList.length, 1);
    expect(favList.first['mediaType'], 'audio');
    expect(favList.first['kwRid'], '228908');
    expect(favList.first['artist'], '周杰伦');

    final removed = await AudioStageFavoriteHelper.toggleFavorite(track);
    expect(removed, isFalse);
    expect(await AudioStageFavoriteHelper.isFavorited(track), isFalse);
  });

  test('DslAudioQueueBuilder loads entire list into queue and resolveHikerAudioSource lazily resolves queued tracks', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'zhenyin-music', 'name': '枕音', 'version': 3, 'entryPage': 'home'},
      'pipelines': {
        'resolveSongUrl': {
          'steps': [
            {'op': 'http', 'url': 'https://api.example.invalid/song'}
          ]
        }
      },
      'pages': {
        'home': {
          'title': 'Home',
          'root': {'id': 'root', 'type': 'Page', 'children': []}
        }
      },
    });

    final rawAct = <String, dynamic>{
      'type': 'playMedia',
      'mediaType': 'audio',
      'resolvePlayPipeline': 'resolveSongUrl',
      'params': {
        'kwRid': r'${item.kwRid}',
        'id': r'${item.id}',
        'title': r'${item.title}',
        'artist': r'${item.artist}',
        'quality': r'${state.quality}',
      },
      'title': r'${item.title}',
      'episodeTitle': r'${item.subtitle}',
      'cover': r'${item.cover}',
    };

    final siblingItems = <Map<String, dynamic>>[
      {'id': '1', 'kwRid': '101', 'title': '第一首', 'artist': '歌手A', 'subtitle': '歌手A', 'cover': 'https://img.invalid/1.jpg'},
      {'id': '2', 'kwRid': '102', 'title': '第二首', 'artist': '歌手B', 'subtitle': '歌手B', 'cover': 'https://img.invalid/2.jpg'},
      {'id': '3', 'kwRid': '103', 'title': '第三首', 'artist': '歌手C', 'subtitle': '歌手C', 'cover': 'https://img.invalid/3.jpg'},
    ];

    final evaluatedAct = <String, dynamic>{
      'type': 'playMedia',
      'mediaType': 'audio',
      'resolvePlayPipeline': 'resolveSongUrl',
      'params': {'kwRid': '102', 'id': '2', 'title': '第二首', 'artist': '歌手B', 'quality': '320kmp3'},
      'title': '第二首',
      'episodeTitle': '歌手B',
      'cover': 'https://img.invalid/2.jpg',
    };

    final queue = DslAudioQueueBuilder.buildQueue(
      pkg: pkg,
      rawAct: rawAct,
      evaluatedAct: evaluatedAct,
      scope: {
        'state': {'quality': '320kmp3'},
        'route': <String, dynamic>{},
        'item': siblingItems[1],
        'index': 1,
      },
      resolvedUrl: 'https://cdn.example.invalid/song_102.mp3',
      siblingItems: siblingItems,
    );

    expect(queue.playlist.length, 3);
    expect(queue.current.title, '第二首');
    expect(queue.current.url, 'https://cdn.example.invalid/song_102.mp3');
    expect(queue.playlist[0].url, startsWith('dsl-resolve://zhenyin-music/resolveSongUrl'));
    expect(queue.playlist[2].url, startsWith('dsl-resolve://zhenyin-music/resolveSongUrl'));

    Map<String, dynamic>? capturedScope;
    DslEpisodePlayResolver.debugResolveOverride = ({
      required String appId,
      required String pipelineName,
      required Map<String, dynamic> scope,
      bool bypassCache = true,
    }) async {
      capturedScope = scope;
      return {'url': 'https://cdn.example.invalid/song_103.mp3'};
    };

    final resolvedNext = await resolveHikerAudioSource(
      queue.playlist[2].url,
      ruleTitle: queue.playlist[2].ruleTitle,
      detailUrl: queue.playlist[2].detailUrl,
      position: 2,
      pageParams: queue.playlist[2].pageParams,
    );

    expect(resolvedNext, isNotNull);
    expect(resolvedNext!.url, 'https://cdn.example.invalid/song_103.mp3');
    expect(jsonDecode(jsonEncode(capturedScope?['params']))['kwRid'], '103');
    expect((capturedScope?['state'] as Map?)?['quality'], '320kmp3');
  });

  testWidgets('AudioStagePage renders fixed Favorite/Download buttons unaffected by lyric length and cycles loop modes', (tester) async {
    tester.view.physicalSize = const Size(1280, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final memDb = await tester.runAsync(() async {
      final d = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
      );
      await DatabaseSchemaMigrator.ensureTableColumns(d);
      return d;
    });
    AppDatabase.instance.setDatabaseForTesting(memDb);
    addTearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await tester.runAsync(() => memDb!.close());
    });

    final audio = AudioService.instance;
    await tester.runAsync(() => audio.playTrack(const AudioTrack(
      id: 'stage_ctrl_track',
      title: '晴天',
      artist: '周杰伦',
      url: 'https://example.invalid/qt.mp3',
      lyric: '[00:00.00]短歌词\n[00:10.00]这是一句非常非常长的歌词用来测试右侧按钮位置是否保持固定不动',
      ruleTitle: '枕音',
    )));

    await tester.pumpWidget(
      const MaterialApp(
        home: AudioStagePage(),
      ),
    );
    await tester.pumpAndSettle();

    final favFinder = find.byKey(const Key('audio_stage_favorite_button'));
    final dlFinder = find.byKey(const Key('audio_stage_download_button'));
    expect(find.byKey(const Key('audio_stage_loop_mode_button')), findsOneWidget);
    expect(favFinder, findsOneWidget);
    expect(dlFinder, findsOneWidget);
    expect(tester.takeException(), isNull);

    final favPosBefore = tester.getTopLeft(favFinder);
    final dlPosBefore = tester.getTopLeft(dlFinder);

    audio.setLyric('[00:00.00]这是一句非常非常长而且会触发截断省略号的歌词用来验证按钮坐标不随歌词长短左右跳动');
    await tester.pump();
    expect(tester.getTopLeft(favFinder), favPosBefore);
    expect(tester.getTopLeft(dlFinder), dlPosBefore);

    await tester.tap(find.byKey(const Key('audio_stage_loop_mode_button')));
    await tester.pump();
    expect(audio.loopMode, AudioLoopMode.listLoop);

    await tester.tap(find.byKey(const Key('audio_stage_loop_mode_button')));
    await tester.pump();
    expect(audio.loopMode, AudioLoopMode.singleLoop);

    await tester.tap(find.byKey(const Key('audio_stage_loop_mode_button')));
    await tester.pump();
    expect(audio.loopMode, AudioLoopMode.shuffle);
  });

  testWidgets('PlaylistDrawer auto-scrolls to current chapter and supports quick locate button', (tester) async {
    tester.view.physicalSize = const Size(900, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final audio = AudioService.instance;
    final chapters = List.generate(
      80,
      (i) => AudioTrack(
        id: 'book_ch_$i',
        title: '第${(i + 1).toString().padLeft(4, '0')}集 章节测试',
        artist: '书音FM听书',
        album: '测试全本',
        url: 'https://example.invalid/$i.mp3',
        isAudiobook: true,
        bookId: 'https://book.invalid/detail/1',
        chapterIndex: i,
        ruleTitle: '书音FM听书',
      ),
    );
    await tester.runAsync(() => audio.playTrack(chapters[55], playlist: chapters));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PlaylistDrawer(audio: audio)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.my_location_rounded), findsOneWidget);
    expect(find.text('第0056集 章节测试'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, 2000));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.my_location_rounded));
    await tester.pumpAndSettle();
    expect(find.text('第0056集 章节测试'), findsOneWidget);
  });
}
