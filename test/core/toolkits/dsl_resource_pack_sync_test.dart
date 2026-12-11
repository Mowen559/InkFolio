import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_app_repository.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_app_capability_binding_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_importer_loader.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_sync_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;
  });

  setUp(() async {
    await AppDatabase.instance.clearVar(DslResourcePackStore.storageKey);
    await AppDatabase.instance.clearVar(DslResourceSourceStore.storageKey);
  });

  test('ToolkitResourceEntry 保持向后兼容并支持 packId / backupUrls / proxyEnabled', () {
    final legacy = ToolkitResourceEntry.fromJson({
      'id': 'legacy_1',
      'kind': 'tvbox_cms',
      'title': '旧站点',
      'baseUrl': 'https://example.com/api',
    });
    expect(legacy.packId, '');
    expect(legacy.backupUrls, isEmpty);
    expect(legacy.proxyEnabled, isFalse);

    final modern = legacy.copyWith(
      packId: 'pack_tvbox_1',
      backupUrls: ['https://b1.example.com', 'https://b2.example.com'],
      proxyEnabled: true,
    );
    final roundTrip = ToolkitResourceEntry.fromJson(modern.toJson());
    expect(roundTrip.packId, 'pack_tvbox_1');
    expect(roundTrip.backupUrls, ['https://b1.example.com', 'https://b2.example.com']);
    expect(roundTrip.proxyEnabled, isTrue);
  });

  test('DslResourcePack allCandidateUrls 去重并按主地址优先排列', () {
    const pack = DslResourcePack(
      id: 'p1',
      kind: 'tvbox',
      title: '测试仓',
      subscriptionUrl: 'https://main.example.com/box.json',
      backupUrls: [
        'https://main.example.com/box.json',
        'https://bak1.example.com/box.json',
        '  ',
        'https://bak2.example.com/box.json',
      ],
    );
    expect(pack.allCandidateUrls, [
      'https://main.example.com/box.json',
      'https://bak1.example.com/box.json',
      'https://bak2.example.com/box.json',
    ]);
  });

  test('recordBatchImport 自动建包，updatePackMetadataOnly 同步属性，deletePack 整包清理', () async {
    final saved = await DslResourcePackSyncService.recordBatchImport(
      appId: 'toolkit-tvbox-live-hub',
      params: {'url': 'https://9280.kstore.vip/newwex.json', 'customName': '9280.kstore.vip'},
      entries: const [
        ToolkitResourceEntry(id: 's1', kind: 'tvbox_jar', title: '站点A', baseUrl: 'csp_A'),
        ToolkitResourceEntry(id: 's2', kind: 'tvbox_js', title: '站点B', baseUrl: 'https://b.js'),
      ],
    );
    expect(saved.length, 2);
    final packId = saved.first.packId;
    expect(packId, isNotEmpty);
    expect(saved.every((e) => e.packId == packId), isTrue);

    final packs = await DslResourcePackStore.loadAll();
    expect(packs.length, 1);
    expect(packs.first.subscriptionUrl, 'https://9280.kstore.vip/newwex.json');

    // 添加独立单源，验证整包删除不会误删无关源
    await DslResourceSourceStore.upsert(
      const ToolkitResourceEntry(id: 'solo_1', kind: 'emby', title: '独立Emby', baseUrl: 'http://127.0.0.1:8096'),
    );

    await DslResourcePackSyncService.updatePackMetadataOnly(
      packs.first.copyWith(group: '主力仓', proxyEnabled: true, backupUrls: ['https://bak.example.com/newwex.json']),
    );
    final updatedAll = await DslResourceSourceStore.loadAll();
    final packMembers = updatedAll.where((e) => e.packId == packId).toList();
    expect(packMembers.every((e) => e.group == '主力仓' && e.proxyEnabled), isTrue);

    // _syncReplace 覆盖旧包成员
    await DslResourcePackSyncService.recordBatchImport(
      appId: 'toolkit-tvbox-live-hub',
      params: {'url': 'https://bak.example.com/newwex.json', '_packId': packId, '_syncReplace': true},
      entries: const [
        ToolkitResourceEntry(id: 's3', kind: 'tvbox_js', title: '新站点C', baseUrl: 'https://c.js'),
      ],
    );
    final afterReplace = (await DslResourceSourceStore.loadAll()).where((e) => e.packId == packId).toList();
    expect(afterReplace.map((e) => e.id).toList(), ['s3']);

    // 整包删除
    final removedCount = await DslResourcePackSyncService.deletePack(packId);
    expect(removedCount, 1);
    expect(await DslResourcePackStore.loadAll(), isEmpty);
    final remaining = await DslResourceSourceStore.loadAll();
    expect(remaining.map((e) => e.id).toList(), ['solo_1']);
  });

  test('ensurePackForLegacyEntry 与 adoptLegacyCatVodEntries 自动归拢存量资源包', () async {
    await DslResourceSourceStore.upsertAll(const [
      ToolkitResourceEntry(id: 'leg_1', kind: 'tvbox_jar', title: '站点1', baseUrl: 'csp_1', group: '11'),
      ToolkitResourceEntry(id: 'leg_2', kind: 'tvbox_js', title: '站点2', baseUrl: 'https://a.js', group: '11'),
      ToolkitResourceEntry(id: 'cat_1', kind: 'tvbox_cat', title: '猫源A', baseUrl: '/tmp/CatVodHub/a'),
    ]);

    final tvPack = await DslResourcePackSyncService.ensurePackForLegacyEntry(
      const ToolkitResourceEntry(id: 'leg_1', kind: 'tvbox_jar', title: '站点1', baseUrl: 'csp_1', group: '11'),
      groupTitle: '11',
      fallbackUrl: 'https://example.com/11.json',
    );
    expect(tvPack, isNotNull);
    expect(tvPack!.title, '11');
    expect(tvPack.subscriptionUrl, 'https://example.com/11.json');

    await DslResourcePackSyncService.adoptLegacyCatVodEntries();
    final packs = await DslResourcePackStore.loadAll();
    expect(packs.any((p) => p.kind == 'catvod'), isTrue);

    final all = await DslResourceSourceStore.loadAll();
    expect(all.where((e) => e.packId == tvPack.id).length, 2);
    expect(all.firstWhere((e) => e.id == 'cat_1').packId, isNotEmpty);
  });

  test('未安装/禁用 TVBox 与 CatVod 插件时，影客添加资源列表不包含对应导入入口', () async {
    await AppDatabase.instance.clearVar('sys_deep_dsl_apps_v1');
    await DslAppRepository.syncContributions();
    var importers = await DslContributedImporter.loadForHost('biecuile-shell-template');
    expect(importers, isEmpty);

    await DslAppRepository.saveRawPackageJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'toolkit-catvod-host', 'name': '猫源运行服务', 'version': 3, 'entryPage': 'home'},
      'contributes': {
        'resourceImporters': [
          {
            'id': 'catvod_subscription',
            'section': '影视源与网盘',
            'title': 'CatVod 猫源订阅',
            'pipeline': 'importSubscription',
          },
        ],
      },
      'pages': {'home': {'title': '猫源', 'body': []}},
    });
    await DslAppRepository.syncContributions();

    importers = await DslContributedImporter.loadForHost('biecuile-shell-template');
    expect(importers.map((e) => e.title).toList(), ['CatVod 猫源订阅']);

    await DslAppCapabilityBindingStore.setDependencyEnabled('biecuile-shell-template', 'toolkit-catvod-host', false);
    importers = await DslContributedImporter.loadForHost('biecuile-shell-template');
    expect(importers, isEmpty);

    await DslAppCapabilityBindingStore.setDependencyEnabled('biecuile-shell-template', 'toolkit-catvod-host', true);
    await AppDatabase.instance.clearVar('sys_deep_dsl_apps_v1');
    await DslAppRepository.syncContributions();
  });
}
