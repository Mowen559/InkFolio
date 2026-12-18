import 'dart:convert';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_sync_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/live_playlist_channel_identity.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/yingke_live_state_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;
  });

  setUp(() async {
    await AppDatabase.instance.clearVar(DslResourcePackStore.storageKey);
    await AppDatabase.instance.clearVar(DslResourceSourceStore.storageKey);
    await AppDatabase.instance
        .clearVar(YingkeLiveStateStore.storageKey('yingke-test'));
    await AppDatabase.instance
        .clearVar(YingkeLiveStateStore.storageKey('other-app'));
  });

  tearDown(() async {
    await AppDatabase.instance.clearVar(DslResourcePackStore.storageKey);
    await AppDatabase.instance.clearVar(DslResourceSourceStore.storageKey);
    await AppDatabase.instance
        .clearVar(YingkeLiveStateStore.storageKey('yingke-test'));
    await AppDatabase.instance
        .clearVar(YingkeLiveStateStore.storageKey('other-app'));
  });

  test('删除订阅包内选中的直播源时保留同包频道源', () async {
    await DslResourcePackStore.upsert(
      const DslResourcePack(id: 'live_pack', kind: 'live', title: '直播订阅'),
    );
    await DslResourceSourceStore.upsertAll(const [
      ToolkitResourceEntry(
        id: 'live_a',
        kind: 'live_playlist',
        title: '直播 A',
        packId: 'live_pack',
      ),
      ToolkitResourceEntry(
        id: 'live_b',
        kind: 'live_playlist',
        title: '直播 B',
        packId: 'live_pack',
      ),
    ]);

    expect(await DslResourcePackSyncService.deleteEntry('live_b'), isTrue);
    expect(await DslResourceSourceStore.findById('live_b'), isNull);
    expect(await DslResourceSourceStore.findById('live_a'), isNotNull);
    expect(await DslResourcePackStore.findById('live_pack'), isNotNull);
  });

  test('删除资源包内最后一条直播源时清理空包', () async {
    await DslResourcePackStore.upsert(
      const DslResourcePack(id: 'last_pack', kind: 'live', title: '单源包'),
    );
    await DslResourceSourceStore.upsert(
      const ToolkitResourceEntry(
        id: 'only_live',
        kind: 'live_playlist',
        title: '唯一频道源',
        packId: 'last_pack',
      ),
    );

    expect(await DslResourcePackSyncService.deleteEntry('only_live'), isTrue);
    expect(await DslResourceSourceStore.findById('only_live'), isNull);
    expect(await DslResourcePackStore.findById('last_pack'), isNull);
  });

  test('直播源资源卡片只读取缓存计数和最近加载状态', () {
    final pending = const ToolkitResourceEntry(
      id: 'remote_live',
      kind: 'live_playlist',
      title: '远端直播',
    ).toSourceCardMap();
    expect(pending['channelCount'], 0);
    expect(pending['liveLoadStatus'], '');
    expect(pending['metricRight'], '就绪');

    final loaded = const ToolkitResourceEntry(
      id: 'loaded_live',
      kind: 'live_playlist',
      title: '已加载直播',
      cachedChannels: [
        {'title': '频道一', 'url': 'https://example.invalid/one.m3u8'},
        {'title': '频道二', 'url': 'https://example.invalid/two.m3u8'},
      ],
      liveLoadStatus: 'failed',
      liveLastLoadAtMs: 123,
    ).toSourceCardMap();
    expect(loaded['channelCount'], 2);
    expect(loaded['liveLoadStatus'], 'failed');
    expect(loaded['lastLoadAtMs'], 123);
  });

  test('影客资源卡片使用影客作用域保存的频道数与状态', () {
    final cards = DslSourceProjectionService.projectSources(
      hostAppId: 'yingke-test',
      toolkitSources: const [
        ToolkitResourceEntry(
          id: 'remote_live',
          kind: 'live_playlist',
          title: '远端直播',
        ),
      ],
      liveState: {
        'sources': {
          'remote_live': {
            'channelCount': 24,
            'status': 'ready',
            'updatedAtMs': 789,
          },
        },
      },
    );
    final card = cards.singleWhere((item) => item['id'] == 'remote_live');

    expect(card['channelCount'], 24);
    expect(card['liveLoadStatus'], 'ready');
    expect(card['lastLoadAtMs'], 789);
  });

  test('直播目录状态按 DeepApp 隔离并可从本机持久化恢复', () async {
    await YingkeLiveStateStore.recordSourceLoad(
      'yingke-test',
      'source-a',
      18,
      'ready',
      atMs: 456,
    );
    final restored = await YingkeLiveStateStore.load('yingke-test');
    final other = await YingkeLiveStateStore.load('other-app');

    expect(restored['version'], YingkeLiveStateStore.version);
    expect((restored['sources'] as Map)['source-a'], {
      'channelCount': 18,
      'status': 'ready',
      'updatedAtMs': 456,
    });
    expect((other['sources'] as Map), isEmpty);
  });

  test('影客直播状态只保存源和频道标识，不保存播放地址或请求头', () async {
    await YingkeLiveStateStore.save('yingke-test', {
      'version': 1,
      'selectedSourceId': 'source-a',
      'selectedChannelKey': 'live:opaque-key',
      'favorites': [
        {
          'sourceId': 'source-a',
          'channelKey': 'live:opaque-key',
          'title': '频道一',
          'url': 'https://play.example/live.m3u8?token=secret',
          'headers': {'Authorization': 'secret'},
        },
      ],
    });

    final restored = await YingkeLiveStateStore.load('yingke-test');
    final raw = await AppDatabase.instance.getVar(
      YingkeLiveStateStore.storageKey('yingke-test'),
    );
    final favorite = (restored['favorites'] as List).single as Map;
    expect(favorite['channelKey'], 'live:opaque-key');
    expect(favorite.containsKey('url'), isFalse);
    expect(favorite.containsKey('headers'), isFalse);
    expect(raw, isNot(contains('play.example')));
    expect(raw, isNot(contains('Authorization')));
  });

  test('影客直播状态从旧版本升级，收藏与最近观看按频道稳定键恢复并限为 30 条', () async {
    final favoriteChannel = {
      'sourceId': 'source-a',
      'channelKey': LivePlaylistChannelIdentity.stableKey('source-a', {
        'tvgId': 'cctv-1',
        'url': 'https://old.example/channel.m3u8',
      }),
      'title': 'CCTV-1',
      'group': '央视',
    };
    final sameChannelAfterUrlChange = LivePlaylistChannelIdentity.stableKey(
      'source-a',
      {'tvgId': 'cctv-1', 'url': 'https://new.example/channel.m3u8'},
    );
    final oldState = {
      'version': 0,
      'selectedSourceId': 'source-a',
      'selectedGroup': '央视',
      'selectedChannelKey': favoriteChannel['channelKey'],
      'favorites': [favoriteChannel],
      'recent': List.generate(
          35,
          (index) => {
                'sourceId': 'source-a',
                'channelKey': 'channel-$index',
                'title': '频道 $index',
                'url': 'https://play.example/$index.m3u8',
                'headers': {'Authorization': 'secret'},
                'watchedAtMs': index,
              }),
    };
    await AppDatabase.instance.putVar(
      YingkeLiveStateStore.storageKey('yingke-test'),
      jsonEncode({
        'theme': 'dark',
        YingkeLiveStateStore.prefKey: oldState,
      }),
    );

    final upgraded = await YingkeLiveStateStore.load('yingke-test');
    await YingkeLiveStateStore.save('yingke-test', upgraded);
    final restored = await YingkeLiveStateStore.load('yingke-test');
    final favorite = (restored['favorites'] as List).single as Map;

    expect(restored['version'], YingkeLiveStateStore.version);
    expect(favorite['channelKey'], sameChannelAfterUrlChange);
    expect((restored['recent'] as List), hasLength(30));
    expect(
        jsonDecode((await AppDatabase.instance.getVar(
          YingkeLiveStateStore.storageKey('yingke-test'),
        ))!)['theme'],
        'dark');
    expect(
        (await AppDatabase.instance.getVar(
          YingkeLiveStateStore.storageKey('yingke-test'),
        )),
        isNot(contains('play.example')));
  });

  test('收藏与最近观看变更写入本机状态并可重启恢复', () async {
    final channel = {
      'sourceId': 'source-a',
      'channelKey': 'live:stable-id',
      'title': '新闻台',
      'group': '新闻',
      'url': 'https://play.example/news.m3u8',
      'headers': {'Referer': 'https://origin.example/'},
    };
    await YingkeLiveStateStore.toggleFavorite('yingke-test', channel);
    await YingkeLiveStateStore.recordWatched('yingke-test', channel);
    final restored = await YingkeLiveStateStore.load('yingke-test');

    expect(
        (restored['favorites'] as List).single['channelKey'], 'live:stable-id');
    expect((restored['recent'] as List).single['channelKey'], 'live:stable-id');
    expect(jsonEncode(restored), isNot(contains('play.example')));
    expect(jsonEncode(restored), isNot(contains('Referer')));

    final toggled = await YingkeLiveStateStore.toggleFavorite(
      'yingke-test',
      channel,
    );
    expect(toggled['favorites'], isEmpty);
    await YingkeLiveStateStore.toggleFavorite('yingke-test', channel);
    await YingkeLiveStateStore.removeRecord(
      'yingke-test',
      'favorites',
      'source-a',
      'live:stable-id',
    );
    final cleaned = await YingkeLiveStateStore.removeRecord(
      'yingke-test',
      'recent',
      'source-a',
      'live:stable-id',
    );
    expect(cleaned['favorites'], isEmpty);
    expect(cleaned['recent'], isEmpty);
  });
}
