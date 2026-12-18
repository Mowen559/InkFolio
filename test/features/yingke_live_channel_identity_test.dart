import 'package:deepcloud_mobile/core/toolkits/live_playlist_channel_identity.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('M3U 保留 tvg-id，频道地址变化后稳定键不变', () {
    final channel = TvBoxLiveParser.parseLivePlaylistText('''
#EXTM3U
#EXTINF:-1 tvg-id="cctv-1" tvg-logo="https://img.example/logo.png" group-title="央视",CCTV-1
https://edge-a.example/live.m3u8
''').single;
    final changedAddress = {
      ...channel,
      'url': 'https://edge-b.example/live.m3u8',
    };

    expect(channel['tvgId'], 'cctv-1');
    expect(
      LivePlaylistChannelIdentity.stableKey('source-a', channel),
      LivePlaylistChannelIdentity.stableKey('source-a', changedAddress),
    );
  });

  test('缺少 tvg-id 时使用地址区分同名频道，且不同源互相隔离', () {
    final first = {'title': '新闻台', 'url': 'https://one.example/live.m3u8'};
    final second = {'title': '新闻台', 'url': 'https://two.example/live.m3u8'};
    final key = LivePlaylistChannelIdentity.stableKey('source-a', first);

    expect(
        key, isNot(LivePlaylistChannelIdentity.stableKey('source-a', second)));
    expect(
        key, isNot(LivePlaylistChannelIdentity.stableKey('source-b', first)));
    expect(key, isNot(contains('https://one.example')));
  });

  test('带相同 tvg-id 的重复名称频道共享稳定标识', () {
    final first = {
      'title': '综合频道',
      'tvgId': 'channel-7',
      'url': 'https://first.example/live.m3u8',
    };
    final duplicate = {
      'title': '综合频道',
      'tvgId': 'channel-7',
      'url': 'https://second.example/live.m3u8',
    };

    expect(
      LivePlaylistChannelIdentity.stableKey('source-a', first),
      LivePlaylistChannelIdentity.stableKey('source-a', duplicate),
    );
  });
}
