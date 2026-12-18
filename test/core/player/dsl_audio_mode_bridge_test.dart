import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_audio_queue_builder.dart';
import 'package:deepcloud_mobile/core/engine/audio_queue_cluster.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  test('DslAudioQueueBuilder 完整识别有声/评书/电台/播客多态 playMedia 并透传扩展元数据', () {
    final pkg = DeepAppPackage.fromJson({
      'app': {'id': 'ab_test', 'name': '白盒有声'},
      'pages': {'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page', 'children': []}}},
    });

    final act = {
      'type': 'playMedia',
      'mediaType': 'pingshu',
      'bookId': 'ps_book_1',
      'chapterIndex': 4,
      'skipIntroSec': 15,
      'skipOutroSec': 20,
      'textPipeline': 'fetchChapterText',
      'epgPipeline': 'fetchEpg',
      'extractAudioOnly': true,
      'title': '三国演义评书',
      'episodeTitle': '第5回',
      'url': 'https://example.com/ps5.mp3',
    };

    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: act,
        scope: const {},
        streamUrl: 'https://example.com/ps5.mp3',
      ),
      isTrue,
    );

    final built = DslAudioQueueBuilder.buildQueue(
      pkg: pkg,
      rawAct: act,
      evaluatedAct: act,
      scope: {
        'item': {'name': '第5回', 'url': 'https://example.com/ps5.mp3'},
        'index': 4,
      },
      resolvedUrl: 'https://example.com/ps5.mp3',
    );

    expect(built.current.effectiveAudioMode, AudioMode.pingshu);
    expect(built.current.effectiveIsAudiobook, isTrue);
    expect(built.current.bookId, 'ps_book_1');
    expect(built.current.chapterIndex, 4);
    expect(built.current.skipIntroSec, 15);
    expect(built.current.skipOutroSec, 20);
    expect(built.current.textPipeline, 'fetchChapterText');
    expect(built.current.extractAudioOnly, isTrue);

    final radioAct = {
      'type': 'playMedia',
      'mediaType': 'radio',
      'isLive': true,
      'epgPipeline': 'fetchEpg',
      'title': '财经之声',
      'url': 'https://example.com/live.m3u8',
    };
    final radioBuilt = DslAudioQueueBuilder.buildQueue(
      pkg: pkg,
      rawAct: radioAct,
      evaluatedAct: radioAct,
      scope: const {'item': {}, 'index': 0},
      resolvedUrl: 'https://example.com/live.m3u8',
    );
    expect(radioBuilt.current.effectiveAudioMode, AudioMode.radio);
    expect(radioBuilt.current.isLive, isTrue);
  });

  test('AudioQueueCluster 按规则组与 extra 自动识别评书与广播电台模态', () {
    final radioRule = HikerRule(id: 'fm_test', title: '全国 FM 电台', url: 'https://example.com', group: '广播');
    final mode = AudioQueueCluster.inferAudioMode(rule: radioRule, isLive: true);
    expect(mode, AudioMode.radio);

    final anchor = RuleItem(
      title: '经济广播',
      url: 'https://example.com/fm.m3u8',
      extra: {'isLive': true, 'audioMode': 'radio'},
    );
    final res = AudioQueueCluster.buildPlaylist(
      frameItems: [anchor],
      anchorItem: anchor,
      activeTrack: const AudioTrack(
        id: 'fm1',
        title: '经济广播',
        url: 'https://example.com/fm.m3u8',
        isLive: true,
        audioMode: AudioMode.radio,
      ),
      rule: radioRule,
      detailUrl: 'https://example.com/radio',
    );
    expect(res.current.effectiveAudioMode, AudioMode.radio);
    expect(res.current.isLive, isTrue);
  });
}
