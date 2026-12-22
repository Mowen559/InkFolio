import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import 'package:deepcloud_mobile/core/player/danmaku/hiker_danmaku_plugin_resolver.dart';
import 'package:deepcloud_mobile/core/player/danmaku/logvar_danmaku_api_helper.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/toolkits/danmaku_source_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/toolkits/host_channel_create_dialog.dart';

void main() {
  tearDown(() => DanmakuSourceBridge.resetForTest());

  test('UnifiedSourceDomain 与新建通道弹窗暴露「弹幕」能力徽标与角色', () {
    expect(UnifiedSourceDomain.shortLabelForRole('danmaku-provider'), '弹幕');
    expect(UnifiedSourceDomain.shortLabelForKind('danmaku_api'), '弹幕');
    expect(UnifiedSourceDomain.shortLabelForKind('danmaku_rule'), '弹幕');
    final videoRoles = HostChannelCreateDialog.rolesForDomain(UnifiedSourceDomain.video);
    expect(videoRoles.any((r) => r.role == 'danmaku-provider'), isTrue);
  });

  test('DanmakuSourceBridge 管控默认兜底通道启停、网关覆写与规则弹幕插件禁用', () {
    DanmakuSourceBridge.applyEntries([
      const ToolkitResourceEntry(
        id: DanmakuSourceBridge.fallbackAId,
        kind: DanmakuSourceBridge.kindApi,
        domain: UnifiedSourceDomain.video,
        title: '默认弹幕通道 A',
        baseUrl: 'https://api.danmaku.weeblify.app',
        overriddenUrl: 'https://mirror.example.com/',
        enabled: false,
      ),
      const ToolkitResourceEntry(
        id: DanmakuSourceBridge.fallbackBId,
        kind: DanmakuSourceBridge.kindApi,
        domain: UnifiedSourceDomain.video,
        title: '默认弹幕通道 B',
        baseUrl: 'https://api.bilibili.com',
        enabled: true,
      ),
      ToolkitResourceEntry(
        id: DanmakuSourceBridge.ruleEntryId('hiker:sample_dm'),
        kind: DanmakuSourceBridge.kindRule,
        domain: UnifiedSourceDomain.video,
        ownerAppId: 'hiker:sample_dm',
        title: '示例弹幕插件',
        enabled: false,
      ),
    ]);

    expect(DanmakuSourceBridge.isFallbackAEnabled, isFalse);
    expect(DanmakuSourceBridge.isFallbackBEnabled, isTrue);
    expect(DanmakuSourceBridge.fallbackAGatewayOverride, 'https://mirror.example.com');
    expect(DanmakuSourceBridge.isRulePluginDisabled(providerId: 'hiker:sample_dm'), isTrue);
    expect(DanmakuSourceBridge.isRulePluginDisabled(title: '示例弹幕插件'), isTrue);

    final built = DanmakuService.instance.buildRequestUrl(isWeeblify: true, apiPath: '/search/episodes');
    expect(built, 'https://mirror.example.com/api/v2/search/episodes');
  });

  test('LogVarDanmakuApiHelper 自动识别直连与 Weeblify 网关协议，并准确分类探测响应', () {
    expect(
      LogVarDanmakuApiHelper.normalizeBaseUrl('https://dm.example.com/token/api/v2/'),
      'https://dm.example.com/token',
    );
    expect(
      LogVarDanmakuApiHelper.buildEndpointUrl(
        baseUrl: 'https://dm.example.com/mytoken/',
        apiPath: '/search/episodes',
        query: const {'anime': 'test'},
      ),
      'https://dm.example.com/mytoken/api/v2/search/episodes?anime=test',
    );
    expect(
      LogVarDanmakuApiHelper.buildEndpointUrl(
        baseUrl: 'https://api.danmaku.weeblify.app',
        apiPath: '/search/episodes',
        query: const {'anime': 'test'},
      ),
      'https://api.danmaku.weeblify.app/ddp/v1?path=%2Fv2%2Fsearch%2Fepisodes%3Fanime%3Dtest',
    );

    expect(
      LogVarDanmakuApiHelper.classifyProbeResponse(statusCode: 200, body: '{"animes":[]}', elapsedMs: 120),
      (ok: true, note: '120ms 可用'),
    );
    expect(
      LogVarDanmakuApiHelper.classifyProbeResponse(statusCode: 401, body: '{"errorCode":401}', elapsedMs: 90).ok,
      isFalse,
    );
    expect(
      LogVarDanmakuApiHelper.classifyProbeResponse(statusCode: 200, body: '{"errorCode":1003}', elapsedMs: 90).note,
      'Token无效/无权限',
    );
    expect(
      LogVarDanmakuApiHelper.classifyProbeResponse(statusCode: 200, body: '<html>ok</html>', elapsedMs: 90).note,
      '非标准弹幕接口',
    );
  });

  test('DanmakuSourceBridge.customApiEndpoints 按顺序收集已启用自定义源及备链且排除内置兜底', () {
    DanmakuSourceBridge.applyEntries(const [
      ToolkitResourceEntry(
        id: DanmakuSourceBridge.fallbackAId,
        kind: DanmakuSourceBridge.kindApi,
        domain: UnifiedSourceDomain.video,
        title: '默认弹幕通道 A',
        baseUrl: 'https://api.danmaku.weeblify.app',
      ),
      ToolkitResourceEntry(
        id: 'custom_1',
        kind: DanmakuSourceBridge.kindApi,
        domain: UnifiedSourceDomain.video,
        title: '自建弹幕 1',
        baseUrl: 'https://dm1.example.com/tok',
        backupUrls: ['https://dm1-bak.example.com/tok'],
      ),
      ToolkitResourceEntry(
        id: 'custom_disabled',
        kind: DanmakuSourceBridge.kindApi,
        domain: UnifiedSourceDomain.video,
        title: '已停用弹幕',
        baseUrl: 'https://dm2.example.com/tok',
        enabled: false,
      ),
    ]);

    final eps = DanmakuSourceBridge.customApiEndpoints;
    expect(eps.length, 1);
    expect(eps.first.title, '自建弹幕 1');
    expect(eps.first.candidateUrls, ['https://dm1.example.com/tok', 'https://dm1-bak.example.com/tok']);
  });

  test('findInstalledDanmakuPlugin 不再硬编码优先返回 dm盒子，按注册顺序公平匹配', () {
    final rules = [
      HikerRule(id: '1', title: '通用弹幕助手', url: 'https://example.com/dm'),
      HikerRule(id: '2', title: 'dm盒子', url: 'https://example.com/dmbox'),
    ];
    expect(HikerDanmakuPluginResolver.findInstalledDanmakuPlugin(rules)?.title, '通用弹幕助手');
  });

  test('HikerAdapter.isDanmakuProviderRule 支持特征探测与手动角色绑定，且不误判普通影视规则', () {
    final neutralWithDanmuSubpage = HikerRule(
      id: 'd1',
      title: '我的小助手',
      url: 'https://example.com',
      pages: '[{"path":"danmu#示例","rule":""}]',
    );
    final plainVideo = HikerRule(
      id: 'v1',
      title: '普通影院',
      url: 'https://example.com/vod',
      findRule: 'js:setResult([]);',
    );
    expect(HikerAdapter.isDanmakuProviderRule(neutralWithDanmuSubpage), isTrue);
    expect(HikerAdapter.isDanmakuProviderRule(plainVideo), isFalse);
    expect(
      HikerAdapter.isDanmakuProviderRule(plainVideo, manualProviderIds: {'hiker:v1'}),
      isTrue,
    );
  });

  test('DynamicDanmakuPluginCoordinator 过滤回环污染节点并剥离重复前缀', () {
    final reg = ContributionRegistry.instance.providers;
    reg.register(const ContributedProviderDescriptor(
      id: 'danmaku-provider',
      providerId: 'hostsrc:danmaku_rule_hostsrc:dm_bad',
      role: 'danmaku-provider',
      pipeline: 'danmaku-provider',
      description: '宿主托管音源: 宿主托管音源: dm盒子',
    ));
    reg.register(const ContributedProviderDescriptor(
      id: 'danmaku-provider',
      providerId: 'hostsrc:builtin_danmaku_fallback_a',
      role: 'danmaku-provider',
      pipeline: 'danmaku-provider',
      description: '宿主托管音源: 默认弹幕通道 A',
    ));
    reg.register(const ContributedProviderDescriptor(
      id: 'danmaku-provider',
      providerId: 'hostsrc:custom_dm_api',
      role: 'danmaku-provider',
      pipeline: 'danmaku-provider',
      description: '宿主托管音源: 弹幕源: 自建LogVar',
    ));
    try {
      final list = DynamicDanmakuPluginCoordinator.listInjectedProvidersSync();
      expect(list.any((p) => p.providerId.contains('danmaku_rule_')), isFalse);
      expect(list.any((p) => p.providerId.contains('builtin_danmaku_fallback_')), isFalse);
      final custom = list.where((p) => p.providerId == 'hostsrc:custom_dm_api').firstOrNull;
      expect(custom?.displayName, '自建LogVar');
    } finally {
      reg.unregisterByProvider('hostsrc:danmaku_rule_hostsrc:dm_bad');
      reg.unregisterByProvider('hostsrc:builtin_danmaku_fallback_a');
      reg.unregisterByProvider('hostsrc:custom_dm_api');
    }
  });
}
