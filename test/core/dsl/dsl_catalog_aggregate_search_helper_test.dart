import 'dart:async';
import 'package:deepcloud_mobile/core/dsl/dsl_catalog_aggregate_search_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const packAVod1 = ToolkitResourceEntry(id: 'vod_a1', kind: 'tvbox_cms', title: '站A1', packId: 'pack_a', domain: 'video');
  const packAVod2 = ToolkitResourceEntry(id: 'vod_a2', kind: 'tvbox_cat', title: '站A2', packId: 'pack_a', domain: 'video');
  const packALive = ToolkitResourceEntry(id: 'live_a', kind: 'live_playlist', title: '直播A', packId: 'pack_a', domain: 'video');
  const packAAux = ToolkitResourceEntry(id: 'tvbox_env_deps', kind: 'tvbox_env_deps', title: '依赖', packId: 'pack_a');
  const packBVod1 = ToolkitResourceEntry(id: 'vod_b1', kind: 'tvbox_cms', title: '站B1', packId: 'pack_b', domain: 'video');
  const soloVod = ToolkitResourceEntry(id: 'vod_solo', kind: 'tvbox_cms', title: '独立源', domain: 'video');

  const allEntries = [packAVod1, packAVod2, packALive, packAAux, packBVod1, soloVod];

  test('selectCandidateSources 按 packId 精确过滤非直播影视源，无 packId 时回退单源', () {
    final packTargets = DslCatalogAggregateSearchHelper.selectCandidateSources(
      allEntries: allEntries,
      scope: 'pack',
      activeSourceId: 'vod_a1',
    );
    expect(packTargets.map((e) => e.id).toList(), ['vod_a1', 'vod_a2']);

    final soloFallback = DslCatalogAggregateSearchHelper.selectCandidateSources(
      allEntries: allEntries,
      scope: 'pack',
      activeSourceId: 'vod_solo',
    );
    expect(soloFallback.map((e) => e.id).toList(), ['vod_solo']);

    final allTargets = DslCatalogAggregateSearchHelper.selectCandidateSources(
      allEntries: allEntries,
      scope: 'all',
      activeSourceId: 'vod_a1',
    );
    expect(allTargets.map((e) => e.id).toList(), ['vod_a1', 'vod_a2', 'vod_b1', 'vod_solo']);
  });

  test('executeAggregateSearch 跳过失败与超时源，保留健康源结果并补齐来源归属', () async {
    final results = await DslCatalogAggregateSearchHelper.executeAggregateSearch(
      step: const {'keyword': '光阴之外', 'scope': 'pack'},
      hostAppId: 'test-agg-1',
      activeSourceId: 'vod_a1',
      dio: Dio(),
      perSourceTimeout: const Duration(milliseconds: 120),
      sourceLoader: () async => [
        packAVod1,
        packAVod2,
        const ToolkitResourceEntry(id: 'vod_a3', kind: 'tvbox_cms', title: '慢源A3', packId: 'pack_a', domain: 'video'),
      ],
      singleSearcher: (entry, step, token) async {
        if (entry.id == 'vod_a1') {
          return const [
            {'id': '1', 'title': '光阴之外', 'url': 'https://a1.example/1'},
          ];
        }
        if (entry.id == 'vod_a2') {
          throw StateError('network failed');
        }
        await Future.delayed(const Duration(milliseconds: 300));
        return const [
          {'id': '3', 'title': '迟到结果'},
        ];
      },
    );

    expect(results.length, 1);
    expect(results.first['sourceId'], 'vod_a1');
    expect(results.first['sourceTitle'], '站A1');
    expect(results.first['sourceType'], 'tvbox_cms');
    expect(results.first['packId'], 'pack_a');
  });

  test('新搜索发起时丢弃旧请求的迟到结果', () async {
    final gate = Completer<void>();
    final oldFuture = DslCatalogAggregateSearchHelper.executeAggregateSearch(
      step: const {'keyword': '旧词', 'scope': 'pack'},
      hostAppId: 'test-agg-race',
      activeSourceId: 'vod_a1',
      dio: Dio(),
      sourceLoader: () async => [packAVod1],
      singleSearcher: (entry, step, token) async {
        await gate.future;
        return const [
          {'id': 'old', 'title': '旧结果'},
        ];
      },
    );

    final newResults = await DslCatalogAggregateSearchHelper.executeAggregateSearch(
      step: const {'keyword': '新词', 'scope': 'pack'},
      hostAppId: 'test-agg-race',
      activeSourceId: 'vod_a1',
      dio: Dio(),
      sourceLoader: () async => [packAVod1],
      singleSearcher: (entry, step, token) async => const [
        {'id': 'new', 'title': '新结果'},
      ],
    );

    gate.complete();
    final oldResults = await oldFuture;
    expect(newResults.map((e) => e['id']).toList(), ['new']);
    expect(oldResults, isEmpty);
  });
}
