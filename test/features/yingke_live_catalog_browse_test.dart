import 'package:deepcloud_mobile/core/toolkits/live_playlist_catalog_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => LivePlaylistCatalogHelper.session.clear());
  tearDown(() => LivePlaylistCatalogHelper.session.clear());

  test('M3U 与 TXT 频道快照保留分组、台标和稳定频道键', () async {
    final m3u = TvBoxLiveParser.parseLivePlaylistText('''
#EXTM3U
#EXTINF:-1 tvg-id="news-1" tvg-logo="https://img.example/news.png" group-title="新闻",新闻台
https://play.example/news.m3u8
''');
    final m3uRows = await _snapshot('m3u-source', m3u);
    expect(m3uRows.single['sourceId'], 'm3u-source');
    expect(m3uRows.single['group'], '新闻');
    expect(m3uRows.single['cover'], 'https://img.example/news.png');
    expect(m3uRows.single['channelKey'], isNotEmpty);

    final txt = TvBoxLiveParser.parseLivePlaylistText('''
卫视,#genre#
综合台,https://play.example/general.m3u8#https://backup.example/general.m3u8
''');
    final txtRows = await _snapshot('txt-source', txt);
    expect(txtRows.single['group'], '卫视');
    expect(txtRows.single['sourceId'], 'txt-source');
    expect(txtRows.single['urls'], hasLength(2));
  });

  test('TVBox 导入的缓存直播条目使用同一选台目录契约', () async {
    final rows = await _snapshot('tvbox-live-source', [
      {
        'title': 'TVBox 体育',
        'group': '体育',
        'url': 'https://play.example/sport.m3u8',
        'altUrls': ['https://play.example/sport.m3u8'],
        'headers': {'User-Agent': 'test'},
      },
    ]);

    expect(rows.single['sourceId'], 'tvbox-live-source');
    expect(rows.single['sourceType'], 'live_playlist');
    expect(rows.single['title'], 'TVBox 体育');
    expect(rows.single['headers'], {'User-Agent': 'test'});
  });

  test('播放解析保留当前频道的线路与请求头，缺少地址时返回可读错误', () async {
    const entry = ToolkitResourceEntry(
      id: 'selected-live-source',
      kind: 'live_playlist',
      title: '选中源',
    );
    final playable = await DslToolkitCatalogRouter.handleCatalogStage(
      entry,
      stage: 'play',
      step: {
        'url': 'https://play.example/channel.m3u8',
        'urls': [
          'https://play.example/channel.m3u8',
          'https://backup.example/channel.m3u8'
        ],
        'headers': {'Referer': 'https://origin.example/'},
      },
      dio: Dio(),
      appId: 'yingke-play-test',
    ) as Map;
    final missing = await DslToolkitCatalogRouter.handleCatalogStage(
      entry,
      stage: 'play',
      step: const {},
      dio: Dio(),
      appId: 'yingke-play-test',
    ) as Map;

    expect(playable['url'], 'https://play.example/channel.m3u8');
    expect((playable['urls'] as List).length, 2);
    expect(playable['headers'], {'Referer': 'https://origin.example/'});
    expect(missing['error'], contains('没有可播放地址'));
  });

  test('播放失败保留频道供重试，成功时采用解析出的播放地址', () {
    final failed = DslHikerInteropHelper.applyResolvedPlayOutcome(
      resolvedData: {'error': '线路暂时不可用'},
      initialUrl: '',
      candidateUrls: const [],
      headers: const {},
    );
    final retried = DslHikerInteropHelper.applyResolvedPlayOutcome(
      resolvedData: {
        'url': 'https://play.example/recovered.m3u8',
        'urls': ['https://play.example/recovered.m3u8'],
        'headers': {'Referer': 'https://origin.example/'},
      },
      initialUrl: '',
      candidateUrls: const [],
      headers: const {},
    );

    expect(failed.streamUrl, isEmpty);
    expect(failed.error, '线路暂时不可用');
    expect(retried.streamUrl, 'https://play.example/recovered.m3u8');
    expect(retried.headers['Referer'], 'https://origin.example/');
  });
}

Future<List<Map<String, dynamic>>> _snapshot(
  String sourceId,
  List<Map<String, dynamic>> channels,
) async =>
    (await LivePlaylistCatalogHelper.handleStage(
      ToolkitResourceEntry(
        id: sourceId,
        kind: 'live_playlist',
        title: sourceId,
        baseUrl: 'https://unused.example/playlist.m3u',
        cachedChannels: channels,
        liveLoadStatus: 'ready',
      ),
      stage: 'snapshot',
      category: '',
      keyword: '',
      itemId: '',
      title: '',
      dio: Dio(),
    )) as List<Map<String, dynamic>>;
