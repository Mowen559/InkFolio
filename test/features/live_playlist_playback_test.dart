import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/live_playlist_catalog_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('M3U live channels retain VLC request headers and backup URLs', () {
    const m3u = '''
#EXTM3U
#EXTINF:-1 group-title="测试",频道一
#EXTVLCOPT:http-user-agent=Live Client/1.0
#EXTVLCOPT:http-referrer=https://tv.example/
https://stream.example/live.m3u8#https://backup.example/live.m3u8
''';

    final channel = TvBoxLiveParser.parseLivePlaylistText(m3u).single;
    expect(channel['url'], 'https://stream.example/live.m3u8');
    expect(channel['altUrls'], [
      'https://stream.example/live.m3u8',
      'https://backup.example/live.m3u8',
    ]);
    expect(channel['headers'], {
      'User-Agent': 'Live Client/1.0',
      'Referer': 'https://tv.example/',
    });
  });

  test(
      'live catalog click and play route preserve stream headers and alternatives',
      () async {
    final entry = ToolkitResourceEntry(
      id: 'live-test',
      kind: 'live_playlist',
      title: '测试直播',
      cachedChannels: const [
        {
          'title': '频道一',
          'url': 'https://stream.example/live.m3u8',
          'altUrls': [
            'https://stream.example/live.m3u8',
            'https://backup.example/live.m3u8'
          ],
          'headers': {'Referer': 'https://tv.example/'},
        },
      ],
    );
    final rows = await LivePlaylistCatalogHelper.handleStage(
      entry,
      stage: 'list',
      category: '',
      keyword: '',
      itemId: '',
      title: '',
      dio: Dio(),
    ) as List;
    expect(rows.single['sourceId'], 'live-test');
    expect(rows.single['sourceType'], 'live_playlist');

    final detail = await LivePlaylistCatalogHelper.handleStage(
      entry,
      stage: 'detail',
      category: '',
      keyword: '',
      itemId: 'https://stream.example/live.m3u8',
      title: '频道一',
      dio: Dio(),
    ) as Map<String, dynamic>;
    final episode =
        (((detail['playlists'] as List).first as Map)['episodes'] as List).first
            as Map;
    expect(episode['urls'], [
      'https://stream.example/live.m3u8',
      'https://backup.example/live.m3u8'
    ]);
    expect(episode['headers'], {'Referer': 'https://tv.example/'});

    final resolved = await DslToolkitCatalogRouter.handleCatalogStage(
      entry,
      stage: 'play',
      step: {
        'url': episode['url'],
        'urls': episode['urls'],
        'headers': episode['headers'],
      },
      dio: Dio(),
    ) as Map<String, dynamic>;
    expect(resolved['url'], 'https://stream.example/live.m3u8');
    expect(resolved['urls'], episode['urls']);
    expect(resolved['headers'], {'Referer': 'https://tv.example/'});

    final failed = await DslToolkitCatalogRouter.handleCatalogStage(
      entry,
      stage: 'play',
      step: {'url': ''},
      dio: Dio(),
    ) as Map<String, dynamic>;
    expect(failed['error'], contains('没有可播放地址'));
  });
}
