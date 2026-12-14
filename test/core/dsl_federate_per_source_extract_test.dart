import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_audio_queue_builder.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_federation_engine.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

class _TimeoutResolveExecutor extends DslIsolateExecutor {
  _TimeoutResolveExecutor() : super(dio: Dio());

  @override
  Future<DslPipelineOutcome> execute(
    DeepAppPackage pkg,
    String pipelineName,
    Map<String, dynamic> context, {
    CancelToken? cancelToken,
    bool bypassCache = false,
    int callDepth = 0,
    void Function(dynamic partialData)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    throw TimeoutException('after 0:00:08.450000: Future not completed');
  }
}

void main() {
  setUp(() {
    DslFederationEngine.resetMemoryForTest();
  });

  test('runFederateStep supports per-source extract overrides with fallback to step extract', () async {
    final rawStep = <String, dynamic>{
      'op': 'federate',
      'mode': 'search',
      'keyword': r'${state.keyword}',
      'strictMatch': false,
      'safeFilter': false,
      'extract': <String, dynamic>{
        'type': 'json',
        'root': r'$.fallbackItems[*]',
        'fields': <String, dynamic>{
          'id': 'sid',
          'title': 'songName',
          'subtitle': 'singer',
        },
      },
      'sources': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'kw',
          'url': r'https://api.kw.invalid/search?q=${state.keyword}',
          'extract': <String, dynamic>{
            'type': 'json',
            'root': r'$.abslist[*]',
            'fields': <String, dynamic>{
              'id': r"MUSICRID | regex('(\d+)', 1)",
              'kwRid': r"MUSICRID | regex('(\d+)', 1)",
              'title': 'SONGNAME | trim',
              'subtitle': 'ARTIST | trim',
              'badge': 'ALBUM',
            },
          },
        },
        <String, dynamic>{
          'id': 'wy',
          'url': r'https://api.wy.invalid/search?q=${state.keyword}',
          'extract': <String, dynamic>{
            'type': 'json',
            'root': r'$.result.songs[*]',
            'fields': <String, dynamic>{
              'id': 'id',
              'title': 'name | trim',
              'subtitle': 'artists[0].name | trim',
              'cover': 'album.picUrl',
            },
          },
        },
        <String, dynamic>{
          'id': 'fallbackSrc',
          'url': r'https://api.fb.invalid/search?q=${state.keyword}',
        },
      ],
    };

    final stepCtx = <String, dynamic>{
      'state': <String, dynamic>{'keyword': '晴天'},
      'params': <String, dynamic>{},
    };

    final result = await DslFederationEngine.runFederateStep(
      dio: Dio(),
      rawStep: rawStep,
      stepCtx: stepCtx,
      appId: 'federate-extract-test',
      customHttpAdapter: (req) async {
        final url = req['url']?.toString() ?? '';
        if (url.contains('api.kw.invalid')) {
          return (
            status: 200,
            body: jsonEncode({
              'abslist': [
                {
                  'MUSICRID': 'MUSIC_228908',
                  'SONGNAME': '晴天',
                  'ARTIST': '周杰伦',
                  'ALBUM': '叶惠美',
                },
              ],
            }),
            finalUrl: url,
          );
        }
        if (url.contains('api.wy.invalid')) {
          return (
            status: 200,
            body: jsonEncode({
              'result': {
                'songs': [
                  {
                    'id': 186016,
                    'name': '晴天',
                    'artists': [
                      {'name': '周杰伦'}
                    ],
                    'album': {'picUrl': 'https://img.example.invalid/qt.jpg'},
                  },
                  {
                    'id': 999001,
                    'name': '晴天 (Live)',
                    'artists': [
                      {'name': '周杰伦'}
                    ],
                    'album': {'picUrl': 'https://img.example.invalid/live.jpg'},
                  },
                ],
              },
            }),
            finalUrl: url,
          );
        }
        return (
          status: 200,
          body: jsonEncode({
            'fallbackItems': [
              {'sid': 'fb-1', 'songName': '晴天故事', 'singer': '未知歌手'},
            ],
          }),
          finalUrl: url,
        );
      },
    );

    expect(result, isA<List>());
    final list = (result as List).cast<Map<String, dynamic>>();
    expect(list.length, 3);
    final exact = list.firstWhere((it) => it['title'] == '晴天');
    expect(exact['subtitle'], '周杰伦');
    expect(exact['kwRid'], '228908');
    expect(exact['cover'], 'https://img.example.invalid/qt.jpg');
    expect(list.any((it) => it['title'] == '晴天 (Live)'), isTrue);
    expect(
      list.any((it) => it['title'] == '晴天故事' && it['subtitle'] == '未知歌手'),
      isTrue,
    );
  });

  testWidgets('isAudioPlayback safely handles null candidateUrls and playMedia catches resolve timeout cleanly', (tester) async {
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: const {'mediaType': 'audio'},
        scope: const {},
        streamUrl: 'https://cdn.example.invalid/song.mp3',
        candidateUrls: null,
      ),
      isTrue,
    );
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: const {},
        scope: const {},
        streamUrl: 'https://cdn.example.invalid/song.mp3',
        candidateUrls: null,
      ),
      isTrue,
    );

    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(builder: (ctx) {
            capturedContext = ctx;
            return const SizedBox.shrink();
          }),
        ),
      ),
    );

    const pkg = DeepAppPackage(
      id: 'zhenyin-timeout-test',
      name: '枕音测试',
      version: 1,
      entryPage: 'home',
      pipelines: {
        'resolveSongUrl': [
          {'op': 'http', 'url': 'https://slow.example.invalid/resolve', 'timeoutMs': 100},
        ],
      },
      pages: {},
    );
    final executor = DslActionExecutor(pipelineExecutor: _TimeoutResolveExecutor());

    await executor.executeActions(
      actions: const [
        {
          'type': 'playMedia',
          'mediaType': 'audio',
          'resolvePlayPipeline': 'resolveSongUrl',
          'params': {'title': '风言风语'},
        },
      ],
      pkg: pkg,
      state: const {},
      route: const {},
      form: const {},
      uiContext: capturedContext,
      onStateUpdated: (_) {},
      onNavigate: (_, __) {},
    );
    await tester.pump();
    expect(find.text('网络请求超时，请重试或切换其他搜索结果'), findsOneWidget);
  });
}
