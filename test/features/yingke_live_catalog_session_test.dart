import 'dart:async';

import 'package:deepcloud_mobile/core/toolkits/live_playlist_catalog_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('目录状态从未加载进入加载中并完成就绪', () async {
    final session = LivePlaylistCatalogSession();
    final completer = Completer<List<Map<String, dynamic>>>();
    final pending = session.load(sourceId: 'a', fetch: () => completer.future);

    expect(session.snapshotFor('a').phase, LivePlaylistLoadPhase.loading);
    completer.complete([
      {'title': '新闻', 'group': '综合', 'channelKey': 'a:news'},
    ]);
    expect(await pending, hasLength(1));
    expect(session.snapshotFor('a').phase, LivePlaylistLoadPhase.ready);
  });

  test('空列表有独立状态，搜索和分组筛选复用已加载快照', () async {
    final session = LivePlaylistCatalogSession();
    var fetchCount = 0;
    await session.load(
      sourceId: 'empty',
      fetch: () async {
        fetchCount++;
        return [];
      },
    );
    expect(session.snapshotFor('empty').phase, LivePlaylistLoadPhase.empty);

    await session.load(
      sourceId: 'channels',
      fetch: () async {
        fetchCount++;
        return [
          {'title': '新闻一', 'group': '央视', 'channelKey': '1'},
          {'title': '新闻二', 'group': '卫视', 'channelKey': '2'},
          {'title': '少儿', 'group': '卫视', 'channelKey': '3'},
        ];
      },
    );
    expect(session.filtered(sourceId: 'channels', group: '卫视', keyword: '新闻'),
        hasLength(1));
    expect(fetchCount, 2);
    await session.load(
        sourceId: 'channels', fetch: () async => throw StateError('不应重取'));
    expect(fetchCount, 2);
  });

  test('加载失败显示错误并可重试成功', () async {
    final session = LivePlaylistCatalogSession();
    await expectLater(
      session.load(
        sourceId: 'retry',
        fetch: () async => throw StateError('网络不可用'),
      ),
      throwsA(isA<StateError>()),
    );
    expect(session.snapshotFor('retry').phase, LivePlaylistLoadPhase.failed);
    expect(session.snapshotFor('retry').error, contains('网络不可用'));

    await session.load(
      sourceId: 'retry',
      fetch: () async => [
        {'title': '恢复频道', 'channelKey': 'retry:1'},
      ],
    );
    expect(session.snapshotFor('retry').phase, LivePlaylistLoadPhase.ready);
  });

  test('显式刷新绕过会话快照并重新加载', () async {
    final session = LivePlaylistCatalogSession();
    var fetchCount = 0;
    Future<List<Map<String, dynamic>>> fetch() async {
      fetchCount++;
      return [
        {'title': '版本 $fetchCount', 'channelKey': 'refresh:$fetchCount'},
      ];
    }

    await session.load(sourceId: 'refresh', fetch: fetch);
    await session.load(sourceId: 'refresh', fetch: fetch);
    expect(fetchCount, 1);
    await session.load(sourceId: 'refresh', fetch: fetch, force: true);
    expect(fetchCount, 2);
    expect(session.snapshotFor('refresh').channels.single['title'], '版本 2');
  });
}
