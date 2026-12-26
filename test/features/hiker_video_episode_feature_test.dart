import 'dart:async';
import 'dart:convert';

import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const lazy = 'hiker://empty@lazyRule=.js:return "https://cdn.test/media";';

  test('fused playback retains deferred lines and nested per-line headers', () {
    final nested = jsonEncode({
      'urls': ['https://cdn.test/second.m3u8'],
      'names': ['源站'],
      'headers': [
        {'Referer': 'https://source.test/detail'}
      ],
    });
    final raw = jsonEncode({
      'urls': [nested, lazy],
      'names': ['聚合', '解析']
    });
    final playback = HikerActionParser.parsePlaybackPayload(raw);
    expect(playback.map((entry) => entry.url),
        ['https://cdn.test/second.m3u8', lazy]);
    expect(playback.first.headers['Referer'], 'https://source.test/detail');
    expect(playback.last.label, '解析');

    final mixed = HikerActionParser.parsePlaybackPayload(
      jsonEncode({
        'urls': [lazy, 'https://cdn.test/backup.m3u8']
      }),
    );
    expect(mixed.map((entry) => entry.url),
        [lazy, 'https://cdn.test/backup.m3u8']);
  });

  test('subpage playing a fused episode escapes quotes and script expressions',
      () {
    final anchor = RuleItem(title: '第1集', url: lazy);
    final backup = RuleItem(title: '01', url: 'https://cdn.test/backup.m3u8');
    final payload =
        EpisodeCluster.resolveFusedVideoUrl([anchor, backup], anchor);
    expect(HikerActionParser.parsePlaybackPayload(payload).map((e) => e.url),
        [lazy, backup.url]);
  });
  test(
      'selected lazy source receives native position and keeps structured headers',
      () async {
    final rule = HikerRule(
        id: 'video-position', title: 'Video position', url: 'hiker://empty');
    const detail = 'hiker://page/detail?id=4';
    const raw = 'https://cdn.test/lookup#noLoading#@lazyRule=.js:'
        'return {url: input + "?episode=" + MY_POSITION + "&id=" + MY_PARAMS.id, headers:{Referer:MY_URL, Cookie:"episode=2"}};';
    final resolved = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: 'selected', url: raw),
      ruleTitle: rule.title,
      rule: rule,
      detailUrl: detail,
      position: 2,
      cancelled: Completer<void>().future,
    );
    expect(resolved.single.url, 'https://cdn.test/lookup?episode=2&id=4');
    expect(resolved.single.headers, {'Referer': detail, 'Cookie': 'episode=2'});
  });

  test('lazy source returning x5Play payload keeps url and headers (4K河豚 河豚4K 线路)',
      () async {
    final rule = HikerRule(
        id: 'video-x5play', title: 'Video x5play', url: 'hiker://empty');
    const raw = 'hiker://empty@lazyRule=.js:'
        'return \'x5Play://{urls:["https://cdn.test/x5.m3u8?token=abc"],names:["默认"],headers:[{"User-Agent":"UA-X5","Referer":"https://ref.test/"}]}\';';
    final resolved = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: '河豚4K 1', url: raw),
      ruleTitle: rule.title,
      rule: rule,
      detailUrl: 'hiker://page/detail?id=571697',
      position: 0,
      cancelled: Completer<void>().future,
    );
    expect(resolved.length, 1);
    expect(resolved.single.url, 'https://cdn.test/x5.m3u8?token=abc');
    expect(resolved.single.label, '河豚4K 1');
    expect(resolved.single.headers['User-Agent'], 'UA-X5');
    expect(resolved.single.headers['Referer'], 'https://ref.test/');
  });

  test('native selector is distinct from a JavaScript lazy rule', () {
    final action = HikerActionParser.parseScriptAction(
        'https://source.test/play.html@lazyRule=video&&src');
    expect(action?.isSelector, isTrue);
    expect(action?.executionCode,
        contains('pd(request(input), "video&&src", input)'));
  });
}
