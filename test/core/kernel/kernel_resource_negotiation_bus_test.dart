import 'package:deepcloud_mobile/core/engine/audio_script_source_runner.dart';
import 'package:deepcloud_mobile/core/kernel/negotiation_trace.dart';
import 'package:deepcloud_mobile/core/kernel/role_contract_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/source_grant_models.dart';
import 'package:deepcloud_mobile/core/toolkits/source_grant_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SourceGrantStore.memoryOverrideForTest = {};
    AudioScriptSourceRunner.clearUrlCache();
  });

  tearDown(() {
    SourceGrantStore.memoryOverrideForTest = null;
    AudioScriptSourceRunner.clearUrlCache();
  });

  test('P0 #2: sharedToPool == true 的自带通道按三级真值表放行跨应用授权', () {
    const privateCh = ToolkitResourceEntry(
      id: 'app_zhenyin-music__kw',
      kind: 'app_contributed_source',
      domain: 'audio',
      originType: UnifiedSourceDomain.originRuleRegistered,
      ownerAppId: 'zhenyin-music',
      title: '酷我搜歌通道（私有）',
      sharedToPool: false,
    );
    final sharedCh = privateCh.copyWith(sharedToPool: true);

    const otherApp = SourceGrantPolicy(
      appId: 'other-music',
      mode: SourceGrantMode.allowAll,
      allowedDomains: {'audio'},
    );
    const ownerApp = SourceGrantPolicy(
      appId: 'zhenyin-music',
      mode: SourceGrantMode.deny,
    );

    expect(SourceGrantStore.isEntryAllowedForApp(otherApp, privateCh), isFalse);
    expect(SourceGrantStore.isEntryAllowedForApp(otherApp, sharedCh), isTrue);
    expect(SourceGrantStore.isEntryAllowedForApp(ownerApp, privateCh), isTrue);
  });

  test('P0 #3 & P1 #5: NegotiationTrace 随调用返回，且撤销/删源联动失效直链缓存', () async {
    const script = '''
      const { EVENT_NAMES, on } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ info }) => {
        if (info.type === '320k') return 'https://audio.example/trace-320.mp3';
        return '';
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_trace_cache_demo',
      kind: 'audio_custom_script',
      domain: 'audio',
      title: 'Trace Demo',
      scriptCode: script,
    );

    final first = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'id': '777', 'quality': 'flac'},
      Dio(),
    );
    expect(first, isNotNull);
    final trace1 = first!['trace'] as Map<String, dynamic>;
    expect(trace1['providerId'], 'lx_trace_cache_demo');
    expect(trace1['variantLabel'], '320k');
    expect(trace1['fromCache'], isFalse);
    expect(trace1['fallbackUsed'], isTrue);
    expect(first['sourceSummary'], contains('320k'));
    expect(AudioScriptSourceRunner.urlCacheLength, 1);

    final second = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'id': '777', 'quality': 'flac'},
      Dio(),
    );
    expect((second!['trace'] as Map)['fromCache'], isTrue);
    expect(second['sourceSummary'], contains('缓存'));

    await SourceGrantStore.onSourcesRemoved({'lx_trace_cache_demo'});
    expect(AudioScriptSourceRunner.urlCacheLength, 0);
  });

  test('RoleContractRegistry 统一归一化异构数据并过滤脏条目', () {
    final audioItems = RoleContractRegistry.instance.normalize('audio-search', [
      {'MUSICRID': 'MUSIC_42', 'song': '测试曲', 'singer': '歌手'},
      {'id': '', 'title': '无ID'},
    ]);
    expect(audioItems.length, 1);
    expect(audioItems.first['sourceTag'], 'kw');

    final videoItems = RoleContractRegistry.instance.normalize(
      'catalog-provider',
      [
        {'id': 'v1', 'name': '影片A'},
        {'id': 'v2', 'name': ''},
      ],
      fallbackTag: 'cms1',
    );
    expect(videoItems.length, 1);
    expect(videoItems.first['title'], '影片A');
    expect(videoItems.first['sourceTag'], 'cms1');

    const trace = NegotiationTrace(
      role: 'stream-resolver',
      providerId: 'r1',
      providerTitle: '解析器A',
      variantLabel: '1080P',
      fallbackUsed: true,
    );
    expect(trace.summary, '由「解析器A · 1080P」解析（兜底）');
  });
}
