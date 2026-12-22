import 'package:deepcloud_mobile/core/toolkits/source_grant_models.dart';
import 'package:deepcloud_mobile/core/toolkits/source_grant_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    SourceGrantStore.memoryOverrideForTest = {};
  });

  tearDown(() {
    SourceGrantStore.memoryOverrideForTest = null;
  });

  test('三级授权真值表：全局停用 > 单源黑/白 > 包黑/白 > 整域模式', () {
    const entryA = ToolkitResourceEntry(id: 's1', kind: 'tvbox_cms', domain: 'video', packId: 'p1', title: '站1');
    const entryB = ToolkitResourceEntry(id: 's2', kind: 'tvbox_cms', domain: 'video', packId: 'p1', title: '站2（增量）');
    const entryDisabled = ToolkitResourceEntry(id: 's3', kind: 'tvbox_cms', domain: 'video', packId: 'p1', title: '站3', enabled: false);

    // 1. deny 默认态
    const denyPolicy = SourceGrantPolicy(appId: 'new-app', mode: SourceGrantMode.deny, allowedDomains: {'video'});
    expect(SourceGrantStore.isEntryAllowedForApp(denyPolicy, entryA), isFalse);

    // 2. custom 整包授权：自动继承同 packId 新增的 s2，但单源黑名单可覆盖撤销 s1
    const customPolicy = SourceGrantPolicy(
      appId: 'custom-app',
      mode: SourceGrantMode.custom,
      allowedPackIds: {'p1'},
      deniedSourceIds: {'s1'},
    );
    expect(SourceGrantStore.isEntryAllowedForApp(customPolicy, entryA), isFalse);
    expect(SourceGrantStore.isEntryAllowedForApp(customPolicy, entryB), isTrue);
    expect(SourceGrantStore.isEntryAllowedForApp(customPolicy, entryDisabled), isFalse);

    // 3. 自带通道仅归属本应用
    const ownChannel = ToolkitResourceEntry(
      id: 'own_1',
      kind: 'app_contributed_source',
      domain: 'audio',
      originType: UnifiedSourceDomain.originRuleRegistered,
      ownerAppId: 'zhenyin-music',
      title: '酷我通道',
    );
    const otherApp = SourceGrantPolicy(appId: 'other-music', mode: SourceGrantMode.allowAll, allowedDomains: {'audio'});
    const ownerApp = SourceGrantPolicy(appId: 'zhenyin-music', mode: SourceGrantMode.allowAll, allowedDomains: {'audio'});
    expect(SourceGrantStore.isEntryAllowedForApp(otherApp, ownChannel), isFalse);
    expect(SourceGrantStore.isEntryAllowedForApp(ownerApp, ownChannel), isTrue);
  });

  test('存量影客/枕音自动迁移为 allowAll，新装第三方默认 deny', () async {
    final zhenyin = await SourceGrantStore.loadForApp('zhenyin-music', declaredDomains: {'audio'});
    expect(zhenyin.mode, SourceGrantMode.allowAll);
    expect(zhenyin.allowedDomains, contains('audio'));

    final yingke = await SourceGrantStore.loadForApp('biecuile-shell-template');
    expect(yingke.mode, SourceGrantMode.allowAll);
    expect(yingke.allowedDomains, contains('video'));

    final thirdParty = await SourceGrantStore.loadForApp('unknown-third-party', declaredDomains: {'audio'});
    expect(thirdParty.mode, SourceGrantMode.deny);
  });

  test('取消授权仅影响当前应用，删源级联清理幽灵 ID', () async {
    await SourceGrantStore.grantSourceForApp('app-a', 'src-1', declaredDomains: {'audio'});
    await SourceGrantStore.grantSourceForApp('app-b', 'src-1', declaredDomains: {'audio'});

    await SourceGrantStore.revokeSourceForApp('app-a', 'src-1');
    final a = await SourceGrantStore.loadForApp('app-a');
    final b = await SourceGrantStore.loadForApp('app-b');
    expect(a.deniedSourceIds, contains('src-1'));
    expect(b.allowedSourceIds, contains('src-1'));

    await SourceGrantStore.onSourcesRemoved({'src-1'});
    final aAfter = await SourceGrantStore.loadForApp('app-a');
    final bAfter = await SourceGrantStore.loadForApp('app-b');
    expect(aAfter.deniedSourceIds, isEmpty);
    expect(bAfter.allowedSourceIds, isEmpty);
  });
}
