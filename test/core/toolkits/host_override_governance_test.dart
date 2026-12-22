import 'package:deepcloud_mobile/core/dsl/dsl_federation_engine.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/host_source_provider_materializer.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('applyHostPolicyToSources 通用覆写 URL、备用域名、代理、禁用与排序（跨音频/影视域）', () {
    final raw = <Map>[
      {'id': 'kw', 'url': 'https://old-kw.example?q=\${state.keyword}'},
      {'id': 'wy', 'url': 'https://old-wy.example?q=\${state.keyword}'},
      {'id': 'mg', 'url': 'https://old-mg.example?q=\${state.keyword}'},
    ];

    final out = DslFederationEngine.applyHostPolicyToSources(
      raw,
      disabledSubIds: {'mg'},
      orderedSubIds: ['wy', 'kw'],
      overrides: {
        'kw': (
          overriddenUrl: 'https://mirror-kw.example?q=\${state.keyword}',
          backupUrls: ['https://bak-kw.example?q=\${state.keyword}'],
          proxyEnabled: true,
        ),
      },
    );

    expect(out.map((e) => e['id']).toList(), ['wy', 'kw']);
    expect(out[1]['url'], 'https://mirror-kw.example?q=\${state.keyword}');
    expect(out[1]['urls'], [
      'https://mirror-kw.example?q=\${state.keyword}',
      'https://bak-kw.example?q=\${state.keyword}',
    ]);
    expect(out[1]['proxyEnabled'], isTrue);
    // 原始输入对象未被原地污染
    expect(raw[0]['url'], 'https://old-kw.example?q=\${state.keyword}');
  });

  test('ToolkitResourceEntry.effectiveUrl 优先使用宿主覆写并支持恢复规则默认', () {
    const entry = ToolkitResourceEntry(
      id: 'app_demo__cms1',
      kind: 'app_contributed_source',
      domain: 'video',
      ownerAppId: 'demo-video',
      title: '影视通道',
      baseUrl: 'https://default-cms.example/api',
    );
    expect(entry.effectiveUrl, 'https://default-cms.example/api');

    final overridden = entry.copyWith(overriddenUrl: 'https://new-mirror.example/api', proxyEnabled: true);
    expect(overridden.effectiveUrl, 'https://new-mirror.example/api');
    final decoded = ToolkitResourceEntry.fromJson(overridden.toJson());
    expect(decoded.overriddenUrl, 'https://new-mirror.example/api');
    expect(decoded.proxyEnabled, isTrue);

    final restored = decoded.copyWith(overriddenUrl: '', backupUrls: const [], proxyEnabled: false);
    expect(restored.effectiveUrl, 'https://default-cms.example/api');
    expect(restored.proxyEnabled, isFalse);
  });

  test('HostSourceProviderMaterializer.resolveCandidateUrls 优先覆写地址并去重备用地址', () {
    const entry = ToolkitResourceEntry(
      id: 'custom_audio_test',
      kind: 'audio_api',
      domain: 'audio',
      title: '自定义搜歌通道',
      baseUrl: 'https://origin.example/search?q=\${keyword}',
      overriddenUrl: 'https://mirror.example/search?q=\${keyword}',
      backupUrls: [
        'https://mirror.example/search?q=\${keyword}',
        'https://bak.example/search?q=\${keyword}',
        '   ',
      ],
    );
    expect(HostSourceProviderMaterializer.resolveCandidateUrls(entry), [
      'https://mirror.example/search?q=\${keyword}',
      'https://bak.example/search?q=\${keyword}',
    ]);
  });

  test('UnifiedSourceDomain.shortLabelForRole 仅输出简洁中文能力短标签', () {
    expect(UnifiedSourceDomain.shortLabelForRole('audio-search'), '搜歌');
    expect(UnifiedSourceDomain.shortLabelForRole('audio-resolver'), '解析');
    expect(UnifiedSourceDomain.shortLabelForRole('audio-discover'), '歌单');
    expect(UnifiedSourceDomain.shortLabelForRole('novel-source'), '书源');
    expect(UnifiedSourceDomain.shortLabelForRole('comic-source'), '漫画');
    expect(UnifiedSourceDomain.shortLabelForRole('internal-unknown-role'), '');
    expect(UnifiedSourceDomain.shortLabelForKind('live_playlist'), '直播');
    expect(UnifiedSourceDomain.shortLabelForKind('tvbox_parses'), '解析');
    expect(UnifiedSourceDomain.shortLabelForKind('tvbox_cat'), '猫源');
    expect(UnifiedSourceDomain.shortLabelForKind('unknown_kind'), '');
  });

  test('DslSourceProjectionService.projectSources 透传真实 packTitle 供影客对齐包名', () {
    const pack = DslResourcePack(id: 'pack_chuyi', title: '初忆本地包12.7', kind: 'tvbox_pack');
    const site = ToolkitResourceEntry(
      id: 'tvbox_cat_1',
      kind: 'tvbox_cat',
      domain: 'video',
      packId: 'pack_chuyi',
      group: 'api',
      title: '测试站点',
      baseUrl: 'https://api.example/vod',
    );
    final cards = DslSourceProjectionService.projectSources(
      hostAppId: 'biecuile-shell-template',
      toolkitSources: const [site],
      resourcePacks: const [pack],
    );
    expect(cards.length, 1);
    expect(cards.first['packId'], 'pack_chuyi');
    expect(cards.first['packTitle'], '初忆本地包12.7');
    expect(cards.first['subGroup'], 'api');
  });
}
