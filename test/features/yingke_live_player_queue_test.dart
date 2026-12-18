import 'dart:convert';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_play_payload_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/yingke_live_state_store.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_episode_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

List<Map<String, String>> _queue() =>
    DslPlayPayloadHelper.buildLiveChannelEpisodes([
      {
        'sourceId': 'source-a',
        'sourceType': 'live_playlist',
        'channelKey': 'news-1',
        'title': '新闻综合',
        'group': '新闻',
        'url': 'https://stream.example/news.m3u8',
        'urls': [
          {'name': '备用', 'url': 'https://backup.example/news.m3u8'},
        ],
        'headers': {
          'Referer': 'https://origin.example/',
          'Authorization': 'private-token'
        },
        'apiBase': 'https://api.example/live',
      },
      {
        'sourceId': 'source-a',
        'sourceType': 'live_playlist',
        'channelKey': 'news-2',
        'title': '新闻财经',
        'group': '新闻',
        'url': 'https://stream.example/finance.m3u8',
        'headers': {'Referer': 'https://origin.example/'},
      },
      {
        'sourceId': 'source-a',
        'channelKey': 'sports-1',
        'title': '体育赛事',
        'group': '体育',
        'url': 'https://stream.example/sport.m3u8',
      },
    ]);

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;
  });

  setUp(() async {
    await AppDatabase.instance.clearVar(
      YingkeLiveStateStore.storageKey('yingke-player-test'),
    );
  });

  tearDown(() async {
    await AppDatabase.instance.clearVar(
      YingkeLiveStateStore.storageKey('yingke-player-test'),
    );
  });

  test('直播队列保留完整顺序、备用线路、请求头和频道解析参数', () {
    final episodes = _queue();
    expect(episodes, hasLength(3));
    expect(DslPlayPayloadHelper.resolveLiveChannelIndex(episodes, 'news-2'), 1);
    expect(
        DslPlayPayloadHelper.resolveLiveChannelIndex(episodes, 'removed'), 0);

    final metadata = jsonDecode(episodes.first['dslItem']!);
    final params = jsonDecode(episodes.first['dslParams']!);
    expect(metadata['channelKey'], 'news-1');
    expect(metadata['group'], '新闻');
    expect(params['sourceId'], 'source-a');
    expect(params['sourceType'], 'live_playlist');
    expect(params['headers']['Authorization'], 'private-token');
    expect(episodes.first['url'], contains('backup.example'));
  });

  test('切台时只替换当前频道 DSL 参数并保留播放器应用上下文', () {
    final episodes = _queue();
    final params = DslEpisodePlayResolver.withEpisodeParams(
      {
        '__dslAppId': 'yingke',
        '__dslResolvePlayParams': {'sourceId': 'old-source', 'preserved': true},
      },
      episodes,
      1,
    )!;
    final resolveParams = params['__dslResolvePlayParams'] as Map;
    final trackItem = params['__dslTrackItem'] as Map;

    expect(params['__dslAppId'], 'yingke');
    expect(resolveParams['preserved'], true);
    expect(resolveParams['sourceId'], 'source-a');
    expect(resolveParams['url'], 'https://stream.example/finance.m3u8');
    expect(trackItem['channelKey'], 'news-2');
  });

  test('上一台和下一台遵循当前频道分组边界，筛选只改变可见项', () {
    final episodes = _queue();
    expect(PlayerLiveChannelQueueHelper.adjacentIndex(episodes, 0, -1), -1);
    expect(PlayerLiveChannelQueueHelper.adjacentIndex(episodes, 0, 1), 1);
    expect(PlayerLiveChannelQueueHelper.adjacentIndex(episodes, 1, 1), -1);
    expect(PlayerLiveChannelQueueHelper.groupsFor(episodes), ['新闻', '体育']);
    expect(
        PlayerLiveChannelQueueHelper.visibleIndices(episodes, '财经', ''), [1]);
    expect(
        PlayerLiveChannelQueueHelper.visibleIndices(episodes, '', '体育'), [2]);
  });

  test('只有直播队列成功首帧后才写本机当前频道和最近观看', () async {
    final episodes = _queue();
    await PlayerLiveChannelQueueHelper.recordSuccessfulStart(
      {'__isLiveChannelQueue': true, '__dslAppId': 'yingke-player-test'},
      episodes,
      0,
    );
    await PlayerLiveChannelQueueHelper.recordSuccessfulStart(
      {'__isLiveChannelQueue': true, '__dslAppId': 'yingke-player-test'},
      episodes,
      2,
    );
    final saved = await YingkeLiveStateStore.load('yingke-player-test');
    final raw = await AppDatabase.instance.getVar(
      YingkeLiveStateStore.storageKey('yingke-player-test'),
    );

    expect(saved['selectedChannelKey'], 'sports-1');
    expect((saved['recent'] as List).first['channelKey'], 'sports-1');
    expect(raw, isNot(contains('stream.example')));
    expect(raw, isNot(contains('private-token')));
  });

  test('没有直播队列标记时不写入影客直播状态', () async {
    await PlayerLiveChannelQueueHelper.recordSuccessfulStart(
      {'__dslAppId': 'yingke-player-test'},
      _queue(),
      0,
    );

    final saved = await YingkeLiveStateStore.load('yingke-player-test');
    expect(saved['selectedChannelKey'], isNot('news-1'));
    expect(saved['recent'], isEmpty);
  });

  testWidgets('全屏频道面板可搜索、筛组选台并响应遥控器确认', (tester) async {
    final episodes = _queue();
    int? selectedIndex;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          PlayerEpisodeDrawer(
            screenWidth: 1920,
            episodes: episodes,
            currentEpIndex: 0,
            episodePageSize: 50,
            episodeRangeIndex: 0,
            isEpisodesReversed: false,
            isBatchDownloadMode: false,
            isLiveChannelQueue: true,
            selectedDownloadIndices: const {},
            downloadStatusMap: const {},
            isEnqueueingBatch: false,
            onSelectEpisode: (index) => selectedIndex = index,
            onRangeIndexChanged: (_) {},
            onToggleReversed: () {},
            onEnterBatchDownloadMode: () {},
            onExitBatchDownloadMode: () {},
            onToggleSelectAll: () {},
            onToggleDownloadItem: (_) {},
            onStartBatchDownload: () {},
            onClose: () {},
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('频道列表 (共 3 台)'), findsOneWidget);
    expect(find.text('搜索频道'), findsOneWidget);
    expect(find.text('新闻'), findsWidgets);
    expect(find.byTooltip('批量选择离线下载'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(selectedIndex, 0);
    await tester.tap(find.byKey(const ValueKey('drawer-live-channel-0')));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '体育');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-live-channel-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-live-channel-0')), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '体育'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer-live-channel-2')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-live-channel-0')), findsNothing);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drawer-live-channel-1')));
    await tester.pump();
    expect(selectedIndex, 1);
    expect(find.text('频道列表 (共 3 台)'), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer-live-channel-0')), findsOneWidget);
  });

  testWidgets('普通剧集仍显示选集与离线下载入口', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          PlayerEpisodeDrawer(
            screenWidth: 720,
            episodes: const [
              {'title': '第 1 集', 'url': 'https://vod.example/ep1.m3u8'},
            ],
            currentEpIndex: 0,
            episodePageSize: 50,
            episodeRangeIndex: 0,
            isEpisodesReversed: false,
            isBatchDownloadMode: false,
            selectedDownloadIndices: const {},
            downloadStatusMap: const {},
            isEnqueueingBatch: false,
            onSelectEpisode: (_) {},
            onRangeIndexChanged: (_) {},
            onToggleReversed: () {},
            onEnterBatchDownloadMode: () {},
            onExitBatchDownloadMode: () {},
            onToggleSelectAll: () {},
            onToggleDownloadItem: (_) {},
            onStartBatchDownload: () {},
            onClose: () {},
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('剧集选集 (共 1 集)'), findsOneWidget);
    expect(find.byTooltip('批量选择离线下载'), findsOneWidget);
    expect(find.byTooltip('切换为倒序'), findsOneWidget);
  });
}
