import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/dsl/dsl_audio_queue_builder.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter_test/flutter_test.dart';

DeepAppPackage _buildAudioApp() => DeepAppPackage.fromJson({
      'dslVersion': '3.0',
      'app': {'id': 'zhenyin-music', 'name': '枕音', 'version': 3},
      'entryPage': 'home',
      'pages': {
        'home': {
          'title': '首页',
          'root': {'id': 'r', 'type': 'Column'},
        },
      },
    });

File? _findZhenyinRuleFile() {
  for (final path in const [
    '../deepcloud-rules/rules/audio/zhenyin-music/rule.json',
    'deepcloud-rules/rules/audio/zhenyin-music/rule.json',
  ]) {
    final f = File(path);
    if (f.existsSync()) return f;
  }
  return null;
}

void main() {
  test('DslExpressionAndExtractors resolveUrl pipe supports explicit base URL', () {
    const kuwoBase = 'https://img4.kuwo.cn/star/albumcover/';
    expect(
      DslExpressionAndExtractors.runJsonExtract(
        {
          'abslist': [
            {
              'SONGNAME': '风言风语（空灵版）',
              'hts_MVPIC': '',
              'web_albumpic_short': '120/s3s75/36/3792286212.jpg',
            },
            {
              'SONGNAME': '已有完整封面',
              'hts_MVPIC': 'https://img1.kuwo.cn/full.jpg',
              'web_albumpic_short': '120/ignored.jpg',
            },
            {
              'SONGNAME': '无封面',
              'hts_MVPIC': '',
              'web_albumpic_short': '',
            },
          ],
        },
        const {
          'root': r'$.abslist[*]',
          'fields': {
            'title': 'SONGNAME | trim',
            'cover': "hts_MVPIC || web_albumpic_short | resolveUrl('https://img4.kuwo.cn/star/albumcover/')",
          },
        },
      ),
      [
        {
          'title': '风言风语（空灵版）',
          'cover': '${kuwoBase}120/s3s75/36/3792286212.jpg',
        },
        {
          'title': '已有完整封面',
          'cover': 'https://img1.kuwo.cn/full.jpg',
        },
        {
          'title': '无封面',
          'cover': '',
        },
      ],
    );
  });

  test('buildPlaybackContext and DslAudioQueueBuilder propagate per-track cover even when route.cover is empty', () {
    final pkg = _buildAudioApp();
    final item = {
      'id': '43016856',
      'title': '风言风语（空灵版）',
      'artist': '风言风语',
      'cover': 'https://img4.kuwo.cn/star/albumcover/120/s3s75/36/3792286212.jpg',
    };
    final act = {
      'type': 'playVideo',
      'mediaType': 'audio',
      'title': '风言风语（空灵版）',
      'episodeTitle': '风言风语',
      'cover': 'https://img4.kuwo.cn/star/albumcover/120/s3s75/36/3792286212.jpg',
      'resolvePlayPipeline': 'resolveSongUrl',
    };

    final ctx = DslHistoryFavoriteBridge.buildPlaybackContext(
      pkg: pkg,
      act: act,
      scope: {'route': const <String, dynamic>{}, 'state': const <String, dynamic>{}, 'item': item},
    );
    expect(ctx.coverUrl, 'https://img4.kuwo.cn/star/albumcover/120/s3s75/36/3792286212.jpg');

    final queue = DslAudioQueueBuilder.buildQueue(
      pkg: pkg,
      rawAct: act,
      evaluatedAct: act,
      scope: {'route': const <String, dynamic>{}, 'state': const <String, dynamic>{}, 'item': item, 'index': 0},
      resolvedUrl: 'https://cdn.example.com/song.mp3',
      siblingItems: [item],
    );
    expect(queue.current.coverUrl, 'https://img4.kuwo.cn/star/albumcover/120/s3s75/36/3792286212.jpg');
  });

  test('zhenyin-music rule.json uses Kuwo web_albumpic_short and NetEase cloudsearch al.picUrl', () {
    final file = _findZhenyinRuleFile();
    expect(file, isNotNull);
    final raw = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
    final pipelines = raw['pipelines'] as Map<String, dynamic>;
    final searchSteps = pipelines['searchMusic']['steps'] as List<dynamic>;
    final sources = searchSteps.first['sources'] as List<dynamic>;

    final kw = sources.firstWhere((e) => e['id'] == 'kw') as Map<String, dynamic>;
    final wy = sources.firstWhere((e) => e['id'] == 'wy') as Map<String, dynamic>;

    expect('${kw['extract']['fields']['cover']}', contains('web_albumpic_short'));
    expect('${wy['url']}', contains('cloudsearch/pc'));
    expect('${wy['extract']['fields']['cover']}', contains('al.picUrl'));
  });
}
