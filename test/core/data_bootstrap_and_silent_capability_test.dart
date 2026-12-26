import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_checkpoint_store.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_coordinator.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_domain_executor.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_manifest_client.dart';
import 'package:deepcloud_mobile/core/bootstrap/data_bootstrap_models.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/missing_capability_coordinator.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_jar_runtime_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_models.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_py_cms_catalog_helper.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/data_bootstrap_tile.dart';
import 'package:deepcloud_mobile/presentation/toolkits/data_bootstrap_wizard_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RangeMockAdapter implements HttpClientAdapter {
  _RangeMockAdapter(this.payload);

  final List<int> payload;
  final List<String?> rangeHeaders = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? reqStream,
    Future<void>? cancel,
  ) async {
    final range = options.headers['Range']?.toString();
    rangeHeaders.add(range);
    if (range != null && range.startsWith('bytes=')) {
      final start = int.parse(range.substring('bytes='.length).split('-').first);
      final slice = payload.sublist(start);
      return ResponseBody.fromBytes(
        slice,
        206,
        headers: {
          Headers.contentLengthHeader: ['${slice.length}'],
        },
      );
    }
    return ResponseBody.fromBytes(
      payload,
      200,
      headers: {
        Headers.contentLengthHeader: ['${payload.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _ManifestMockAdapter implements HttpClientAdapter {
  _ManifestMockAdapter(this.routes);
  final Map<String, String> routes;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? reqStream,
    Future<void>? cancel,
  ) async {
    final hit = routes[options.uri.path];
    if (hit == null) {
      return ResponseBody.fromString('not found', 404);
    }
    return ResponseBody.fromString(hit, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('DslCapabilityPolicy.silentTrusted 无感知放行合规调用且保留网络协议与无作用域防线', () async {
    final policy = DslCapabilityPolicy.silentTrusted();
    await policy.run('test-app', () async {
      await DslCapabilityPolicy.require('host', 'mediaCatalog:query');
      await DslCapabilityPolicy.require('role', 'metadata-provider');
      await DslCapabilityPolicy.require('provider', 'toolkit-tmdb-scraper');
      await DslCapabilityPolicy.require('credential', 'netdisk:use');
      await DslCapabilityPolicy.require('network', 'https://api.example.com/v1');
    });

    await expectLater(
      policy.run('test-app', () => DslCapabilityPolicy.require('network', 'ftp://bad.host/a')),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED'))),
    );
    await expectLater(
      DslCapabilityPolicy.require('host', 'mediaCatalog:query'),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED'))),
    );
  });

  testWidgets('缺失能力底座时通过 MissingCapabilityCoordinator 去重引导导入安装', (tester) async {
    MissingCapabilityCoordinator.instance.resetForTesting();
    final exec = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
      appResolver: (_) async => null,
    );
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'host-video', 'name': '测试应用', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'runTool': {
          'steps': [
            {
              'op': 'callProvider',
              'app': 'toolkit-python-spider',
              'pipeline': 'pythonSearch',
              'fallback': [],
            },
          ],
        },
      },
      'pages': {
        'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final out = await tester.runAsync(() => exec.execute(pkg, 'runTool', {}));
    expect(out!.data, isEmpty);
    expect(MissingCapabilityCoordinator.instance.pending?.appId, 'toolkit-python-spider');

    MissingCapabilityReport? clicked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () {
                MissingCapabilityCoordinator.instance.maybePromptMissing(
                  context,
                  pipelineName: 'runTool',
                  onOpenInstallOverride: (r) async => clicked = r,
                );
              },
              child: const Text('trigger'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Python 爬虫运行服务'), findsOneWidget);
    await tester.tap(find.text('去导入安装'));
    await tester.pump();
    expect(clicked?.appId, 'toolkit-python-spider');
  });

  test('DataBootstrapManifestClient 推导 bootstrap 根路径并按平台过滤环境依赖', () async {
    expect(
      DataBootstrapManifestClient.deriveBootstrapRootUrl(
        'https://cdn.example.com/repo/rules-index.json',
      ),
      'https://cdn.example.com/repo/bootstrap/',
    );
    expect(
      DataBootstrapManifestClient.deriveBootstrapRootUrl(
        'https://cdn.example.com/repo/indexes/capability.json',
      ),
      'https://cdn.example.com/repo/bootstrap/',
    );

    final dio = Dio()
      ..httpClientAdapter = _ManifestMockAdapter({
        '/repo/bootstrap/manifest.json': jsonEncode({
          'schemaVersion': 1,
          'title': '测试初始化包',
          'sections': [
            {'id': 'runtime_env', 'title': '运行环境', 'manifestPath': 'runtime/dependencies.json', 'order': 1},
            {'id': 'tvbox', 'title': 'TVBox', 'manifestPath': 'tvbox/packs.json', 'order': 2},
          ],
        }),
        '/repo/bootstrap/runtime/dependencies.json': jsonEncode({
          'items': [
            {
              'id': 'win-py',
              'title': 'Windows Python',
              'platforms': ['windows-x64'],
              'recommended': true,
            },
            {
              'id': 'android-jar',
              'title': 'Android Jar',
              'platforms': ['android-arm64'],
            },
          ],
        }),
        '/repo/bootstrap/tvbox/packs.json': jsonEncode({
          'items': [
            {'id': 'tv1', 'title': '主力TV仓', 'url': 'https://tv.example.com/1.json', 'recommended': true},
          ],
        }),
      });

    final bundle = await DataBootstrapManifestClient.fetchCatalog(
      repoUrlOverride: 'https://cdn.example.com/repo/rules-index.json',
      dio: dio,
      platformOverride: 'windows-x64',
    );
    expect(bundle.sections.length, 2);
    expect(bundle.itemsByDomain[BootstrapDomain.runtimeEnv]?.map((e) => e.id).toList(), ['win-py']);
    expect(bundle.itemsByDomain[BootstrapDomain.tvbox]?.map((e) => e.id).toList(), ['tv1']);

    await expectLater(
      DataBootstrapManifestClient.fetchCatalog(
        repoUrlOverride: 'https://cdn.example.com/missing/rules-index.json',
        dio: dio,
      ),
      throwsA(predicate((e) => '$e'.contains('HTTP 404') && '$e'.contains('初始化清单'))),
    );
  });

  test('downloadResumable 支持 .part 偏移 HTTP Range 断点续传与 SHA256 校验', () async {
    final tmpDir = await Directory.systemTemp.createTemp('bootstrap_range_test_');
    addTearDown(() async {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    });

    final fullBytes = utf8.encode('HELLO_RESUMABLE_BOOTSTRAP_PAYLOAD_1234567890');
    final expectedHash = sha256.convert(fullBytes).toString();
    final partFile = File('${tmpDir.path}/bootstrap_downloads/spider.py.part');
    await partFile.parent.create(recursive: true);
    await partFile.writeAsBytes(fullBytes.sublist(0, 10));

    final adapter = _RangeMockAdapter(fullBytes);
    final dio = Dio()..httpClientAdapter = adapter;
    final executor = DataBootstrapDomainExecutor(dio: dio, sandboxRootOverride: tmpDir);

    final out = await executor.downloadResumable(
      url: 'https://cdn.example.com/spider.py',
      targetFileName: 'spider.py',
      existingPartPath: partFile.path,
      expectedSha256: expectedHash,
      cancelToken: CancelToken(),
      onProgress: (_, __, ___) {},
    );

    expect(adapter.rangeHeaders, ['bytes=10-']);
    expect(await out.readAsBytes(), fullBytes);
  });

  test('DataBootstrapCoordinator 支持环境优先、重进断点续传及精准卸载', () async {
    final mem = <String, String>{};
    final store = BootstrapCheckpointStore(
      readVar: (k) async => mem[k],
      writeVar: (k, v) async => mem[k] = v,
    );

    final executedOrder = <String>[];
    final uninstalledArtifacts = <BootstrapArtifact>[];
    final exec = DataBootstrapDomainExecutor(
      installOverride: (item, _) async {
        executedOrder.add(item.id);
        return BootstrapArtifact(
          domain: item.domain,
          packId: item.domain == BootstrapDomain.tvbox ? 'pack_${item.id}' : '',
          runtimeId: item.domain == BootstrapDomain.runtimeEnv ? 'python' : '',
        );
      },
      uninstallOverride: (art) async => uninstalledArtifacts.add(art),
    );

    final coord = DataBootstrapCoordinator(checkpointStore: store, executor: exec);
    await coord.startBatch(
      const [
        BootstrapCatalogItem(id: 'tv1', domain: BootstrapDomain.tvbox, title: 'TV1'),
        BootstrapCatalogItem(id: 'env1', domain: BootstrapDomain.runtimeEnv, title: 'ENV1'),
      ],
      repoUrl: 'https://cdn.example.com/rules-index.json',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(executedOrder, ['env1', 'tv1']);
    expect(coord.state.completedCount, 2);

    // 模拟中途意外退出产生 downloading 检查点，重启后识别为 paused 并跳过已完成项
    final interruptedState = BootstrapSessionState(
      repoBaseUrl: 'https://cdn.example.com/rules-index.json',
      checkpoints: {
        ...coord.state.checkpoints,
        'py1': const BootstrapItemCheckpoint(
          item: BootstrapCatalogItem(id: 'py1', domain: BootstrapDomain.python, title: 'PY1'),
          status: BootstrapTaskStatus.downloading,
          progressBytes: 120,
          tempFilePath: '/tmp/py1.part',
        ),
      },
    );
    await store.save(interruptedState);

    final resumedCoord = DataBootstrapCoordinator(checkpointStore: store, executor: exec);
    await resumedCoord.ensureLoaded();
    expect(resumedCoord.hasResumableSession, isTrue);
    expect(resumedCoord.checkpointFor('py1')?.status, BootstrapTaskStatus.paused);

    executedOrder.clear();
    await resumedCoord.resumePending();
    expect(executedOrder, ['py1']); // 已完成的 env1/tv1 不重复执行
    expect(resumedCoord.state.completedCount, 3);

    await resumedCoord.uninstallDomain(BootstrapDomain.tvbox);
    expect(uninstalledArtifacts.any((a) => a.packId == 'pack_tv1'), isTrue);
    expect(resumedCoord.checkpointFor('tv1'), isNull);

    await resumedCoord.uninstallAll();
    expect(resumedCoord.state.totalCount, 0);
  });

  testWidgets('DataBootstrapWizardPage 单步分段引导：按板块逐步初始化、能力底座导入与卸载回滚', (tester) async {
    final mem = <String, String>{};
    final installedCaps = <String>[];
    final uninstalledCaps = <String>[];
    final coord = DataBootstrapCoordinator(
      checkpointStore: BootstrapCheckpointStore(
        readVar: (k) async => mem[k],
        writeVar: (k, v) async => mem[k] = v,
      ),
      executor: DataBootstrapDomainExecutor(
        installOverride: (item, _) async => BootstrapArtifact(domain: item.domain, packId: 'p_${item.id}'),
        uninstallOverride: (_) async {},
      ),
    );
    const bundle = BootstrapCatalogBundle(
      repoUrl: 'https://cdn.example.com/rules-index.json',
      bootstrapRootUrl: 'https://cdn.example.com/bootstrap/',
      title: '初始化清单',
      sections: [
        BootstrapSectionMeta(domain: BootstrapDomain.runtimeEnv, title: '运行环境与依赖', manifestPath: 'r.json', order: 1),
        BootstrapSectionMeta(domain: BootstrapDomain.tvbox, title: 'TVBox 订阅源', manifestPath: 't.json', order: 2),
      ],
      itemsByDomain: {
        BootstrapDomain.runtimeEnv: [
          BootstrapCatalogItem(id: 'rt1', domain: BootstrapDomain.runtimeEnv, title: 'pip 镜像依赖', recommended: true),
        ],
        BootstrapDomain.tvbox: [
          BootstrapCatalogItem(id: 'tv1', domain: BootstrapDomain.tvbox, title: 'TVBox 精选', recommended: true),
        ],
      },
    );

    final installedRule = HikerRule(id: 'cap_installed', title: '已安装底座', url: 'hiker://empty');
    final capItems = <MarketRuleItem>[
      const MarketRuleItem(
        id: 'cap_installed',
        title: '已安装底座',
        author: 'DeepCloud',
        version: '1',
        category: '能力底座',
        rawCategory: 'capability',
        description: '测试已装底座',
        icon: '',
        ruleUrl: 'https://example.com/cap1.json',
        capabilityBase: true,
      ),
      const MarketRuleItem(
        id: 'cap_new',
        title: '网盘解析底座',
        author: 'DeepCloud',
        version: '2',
        category: '能力底座',
        rawCategory: 'capability',
        description: '待导入能力底座',
        icon: '',
        ruleUrl: 'https://example.com/cap2.json',
        capabilityBase: true,
        roles: ['stream-resolver'],
      ),
    ];

    var completedWizard = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                final res = await Navigator.of(ctx).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => DataBootstrapWizardPage(
                      coordinatorOverride: coord,
                      catalogLoaderOverride: () async => bundle,
                      capabilityLoaderOverride: ({forceRefresh = false}) async => capItems,
                      capabilityInstalledLoaderOverride: () async => {'已安装底座': installedRule},
                      capabilityInstallerOverride: (item) async {
                        installedCaps.add(item.id);
                        return HikerRule(id: item.id, title: item.title, url: 'hiker://empty');
                      },
                      capabilityUninstallerOverride: (id) async => uninstalledCaps.add(id),
                    ),
                  ),
                );
                if (res == true) completedWizard = true;
              },
              child: const Text('打开向导'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开向导'));
    await tester.pumpAndSettle();

    // 第 1 步仅显示运行环境板块，且推荐项默认选中
    expect(find.text('第 1 步'), findsOneWidget);
    expect(find.text('共 3 步 · 可随时切换'), findsOneWidget);
    expect(find.text('pip 镜像依赖'), findsOneWidget);
    expect(find.text('TVBox 精选'), findsNothing);
    expect(find.textContaining('1 项待初始化'), findsOneWidget);

    // 点击「初始化并下一步」后完成第 1 步并自动进入第 2 步「规则仓库能力底座」（先装底座再装订阅！）
    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 步'), findsOneWidget);
    expect(find.text('网盘解析底座'), findsOneWidget);
    expect(find.textContaining('1 项待初始化'), findsOneWidget);

    // 返回第 1 步校验状态与卸载能力
    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 步'), findsOneWidget);
    expect(find.text('已完成'), findsWidgets);
    await tester.tap(find.text('卸载').first);
    await tester.pumpAndSettle();
    expect(coord.checkpointFor('rt1'), isNull);

    // 跳过第 1 步进入第 2 步「能力底座」，先卸载已装底座验证卸载钩子，再点「初始化并下一步」
    await tester.tap(find.text('跳过本步'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 步'), findsOneWidget);
    await tester.tap(find.text('卸载').first);
    await tester.pumpAndSettle();
    expect(uninstalledCaps, ['cap_installed']);

    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();

    // 第 3 步进入 TVBox 订阅源，点击「初始化并完成」结束向导
    expect(find.text('第 3 步'), findsOneWidget);
    expect(find.text('TVBox 精选'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();
    expect(installedCaps, containsAll(['cap_installed', 'cap_new']));
    expect(completedWizard, isTrue);
  });

  testWidgets('DataBootstrapTile 在系统设置展示已装数量并直达分步引导向导', (tester) async {
    final mem = <String, String>{};
    final coord = DataBootstrapCoordinator(
      checkpointStore: BootstrapCheckpointStore(
        readVar: (k) async => mem[k],
        writeVar: (k, v) async => mem[k] = v,
      ),
      executor: DataBootstrapDomainExecutor(
        installOverride: (item, _) async => BootstrapArtifact(domain: item.domain, packId: 'p_${item.id}'),
      ),
    );
    const bundle = BootstrapCatalogBundle(
      repoUrl: 'https://cdn.example.com/rules-index.json',
      bootstrapRootUrl: 'https://cdn.example.com/bootstrap/',
      title: '初始化清单',
      sections: [
        BootstrapSectionMeta(domain: BootstrapDomain.tvbox, title: 'TVBox 订阅源', manifestPath: 't.json', order: 1),
      ],
      itemsByDomain: {
        BootstrapDomain.tvbox: [
          BootstrapCatalogItem(id: 'tv_tile_1', domain: BootstrapDomain.tvbox, title: 'TV 源 A', recommended: true),
        ],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DataBootstrapTile(
            isDark: false,
            coordinatorOverride: coord,
            wizardBuilderOverride: (_) => DataBootstrapWizardPage(
              coordinatorOverride: coord,
              catalogLoaderOverride: () async => bundle,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('初始化数据与环境'), findsOneWidget);
    expect(find.text('单步引导'), findsOneWidget);

    await tester.tap(find.text('初始化数据与环境'));
    await tester.pumpAndSettle();
    expect(find.text('TV 源 A'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过并完成'));
    await tester.pumpAndSettle();
    expect(find.text('已装 1 项'), findsOneWidget);
  });

  testWidgets('第 1 步先探测 Node/Python/Java/磁力 现状并智能跳过本机已具备环境（无能力底座也可运行）', (tester) async {
    final mem = <String, String>{};
    final executedIds = <String>[];
    final coord = DataBootstrapCoordinator(
      checkpointStore: BootstrapCheckpointStore(
        readVar: (k) async => mem[k],
        writeVar: (k, v) async => mem[k] = v,
      ),
      executor: DataBootstrapDomainExecutor(
        installOverride: (item, _) async {
          executedIds.add(item.id);
          return BootstrapArtifact(domain: item.domain, runtimeId: item.runtimeId, runtimeKind: item.runtimeKind);
        },
      ),
    );
    const bundle = BootstrapCatalogBundle(
      repoUrl: 'https://cdn.example.com/rules-index.json',
      bootstrapRootUrl: 'https://cdn.example.com/bootstrap/',
      title: '初始化清单',
      sections: [
        BootstrapSectionMeta(domain: BootstrapDomain.runtimeEnv, title: '运行环境与依赖', manifestPath: 'r.json', order: 1),
      ],
      itemsByDomain: {
        BootstrapDomain.runtimeEnv: [
          BootstrapCatalogItem(
            id: 'env-node',
            domain: BootstrapDomain.runtimeEnv,
            title: 'Node.js 运行包',
            runtimeId: 'node',
            runtimeKind: 'binary',
            recommended: true,
          ),
          BootstrapCatalogItem(
            id: 'env-python',
            domain: BootstrapDomain.runtimeEnv,
            title: 'Python 绿包',
            runtimeId: 'python',
            runtimeKind: 'binary',
            recommended: true,
          ),
          BootstrapCatalogItem(
            id: 'env-pip',
            domain: BootstrapDomain.runtimeEnv,
            title: 'Python pip 爬虫依赖',
            runtimeId: 'python',
            runtimeKind: 'pip_packages',
            packages: ['requests', 'lxml'],
            recommended: true,
          ),
          BootstrapCatalogItem(
            id: 'env-java',
            domain: BootstrapDomain.runtimeEnv,
            title: 'Java / TVBox 受管包',
            runtimeId: 'java',
            runtimeKind: 'tvbox_manifest',
            recommended: true,
          ),
          BootstrapCatalogItem(
            id: 'env-tracker',
            domain: BootstrapDomain.runtimeEnv,
            title: 'BT Tracker 列表',
            runtimeId: 'magnet',
            runtimeKind: 'trackers',
            recommended: true,
          ),
        ],
      },
    );

    const probeReport = RuntimeEnvReport(
      platform: 'windows',
      checkedAtMs: 1000,
      items: [
        RuntimeEnvItem(
          id: 'node',
          name: 'Node.js (CatVod)',
          category: '外部按需依赖',
          available: true,
          requiredFor: 'CatVod',
          version: 'v20.18.1',
          installedItems: ['Node v20.18.1'],
        ),
        RuntimeEnvItem(
          id: 'python',
          name: 'Python 运行时',
          category: '外部按需依赖',
          available: true,
          requiredFor: 'Python',
          version: 'Python 3.12.8',
          installedItems: ['requests'],
          missingItems: ['lxml'],
        ),
        RuntimeEnvItem(
          id: 'java',
          name: 'Java / TVBox',
          category: '外部按需依赖',
          available: false,
          requiredFor: 'TVBox Jar',
          missingItems: ['Java'],
        ),
        RuntimeEnvItem(
          id: 'magnet',
          name: '磁力解析引擎',
          category: '外部按需依赖',
          available: false,
          requiredFor: 'Magnet',
          extras: {'trackerCount': 0},
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DataBootstrapWizardPage(
          coordinatorOverride: coord,
          catalogLoaderOverride: () async => bundle,
          runtimeProbeOverride: () async => probeReport,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 顶部实时探测面板明确展示 Node/Python/Java/磁力 四部分当前状态
    expect(find.text('本机运行环境现状检测'), findsOneWidget);
    expect(find.text('Node.js'), findsOneWidget);
    expect(find.text('v20.18.1'), findsOneWidget);
    expect(find.text('Python'), findsOneWidget);
    expect(find.text('Java / TVBox'), findsOneWidget);
    expect(find.text('磁力引擎'), findsOneWidget);
    expect(find.text('已就绪 · 缺部分依赖'), findsOneWidget);

    // 本机已有的 Node 与 Python 本体标「本机已具备」且智能取消默认勾选；
    // 仅默认选中缺失的 env-pip（因缺 lxml）、env-java、env-tracker 共 3 项！
    expect(find.text('本机已具备'), findsNWidgets(2));
    expect(find.text('3 项待初始化'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bootstrap_start_btn')));
    await tester.pumpAndSettle();
    expect(executedIds, unorderedEquals(['env-pip', 'env-java', 'env-tracker']));
    // 校验 pip_packages 排在基础安装项之后
    expect(executedIds.last, 'env-pip');
  });

  test('资源导入管道在 silentTrusted 策略下自动授权 hostQuery，不抛出 CAPABILITY_DENIED: host', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'toolkit-tvbox-live-hub', 'name': 'TVBox 解析包', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'importSubscription': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'toolkit',
              'toolkit': 'tvbox',
              'action': 'checkSupport',
            },
          ],
        },
      },
    });
    final exec = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
    );
    await expectLater(
      exec.execute(pkg, 'importSubscription', const {'params': {}, 'state': {}, 'route': {}}, bypassCache: true),
      completes,
    );
  });

  test('相对路径 Spider Jar 可依订阅地址补全，缺失本地文件时给出清晰提示而非裸抛 PathNotFoundException', () async {
    final resolved = TvBoxLiveParser.resolveTvBoxResourcePath(
      './jar/spider.jar;md5;abcdef',
      sourceUrl: 'https://example.com/tv/config.json',
    );
    expect(resolved, 'https://example.com/tv/jar/spider.jar;md5;abcdef');

    final tmpDir = Directory.systemTemp.createTempSync('jar_missing_test_');
    try {
      await expectLater(
        PcJarRuntimeBridge.ensureJarCachedForTest(Dio(), './jar/spider.jar', tmpDir),
        throwsA(predicate((e) => e is StateError && e.toString().contains('未找到本地 Spider Jar 文件'))),
      );
    } finally {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  });

  test('tvbox_py 脚本路径支持沙箱同名兜底、远端缓存与 file_picker 缺失中文诊断', () async {
    final tmpRoot = Directory.systemTemp.createTempSync('py_resolve_test_');
    try {
      const missingEntry = ToolkitResourceEntry(
        id: 'py_missing',
        kind: 'tvbox_py',
        title: '剧圈圈Py',
        baseUrl: '/data/user/0/com.deepcloud.app.deepcloud_mobile/cache/file_picker/1797685215383/剧圈圈.py',
      );
      final missingRes = await TvboxPyCmsCatalogHelper.resolveExecutablePyPath(
        missingEntry,
        Dio(),
        sandboxRootOverride: tmpRoot.path,
      );
      expect(missingRes.pyPath, isNull);
      expect(missingRes.error, contains('单文件导入不会携带同级 .py'));

      final pyHubDir = Directory('${tmpRoot.path}${Platform.pathSeparator}rules${Platform.pathSeparator}PyHub${Platform.pathSeparator}py')
        ..createSync(recursive: true);
      final sandboxPy = File('${pyHubDir.path}${Platform.pathSeparator}剧圈圈.py')..writeAsStringSync('# test spider\n');
      final hitRes = await TvboxPyCmsCatalogHelper.resolveExecutablePyPath(
        missingEntry,
        Dio(),
        sandboxRootOverride: tmpRoot.path,
      );
      expect(hitRes.error, isNull);
      expect(hitRes.pyPath, sandboxPy.path);

      final dio = Dio()
        ..httpClientAdapter = _ManifestMockAdapter({
          '/spiders/remote_demo.py': 'class Spider:\n  pass\n',
        });
      const remoteEntry = ToolkitResourceEntry(
        id: 'py_remote',
        kind: 'tvbox_py',
        title: '远程Py',
        baseUrl: 'https://cdn.example.com/spiders/remote_demo.py',
      );
      final remoteRes = await TvboxPyCmsCatalogHelper.resolveExecutablePyPath(
        remoteEntry,
        dio,
        sandboxRootOverride: tmpRoot.path,
      );
      expect(remoteRes.error, isNull);
      expect(remoteRes.pyPath, isNotNull);
      expect(File(remoteRes.pyPath!).existsSync(), isTrue);
    } finally {
      if (tmpRoot.existsSync()) tmpRoot.deleteSync(recursive: true);
    }
  });

  test('TvBoxLiveParser 支持通过 localJarFilesByName 将相对路径 ./jar/spider.jar 绑定到沙箱 Jar', () {
    const rawJson = '''
    {
      "spider": "./jar/spider.jar;md5;abcdef",
      "sites": [
        { "key": "gz", "name": "瓜子2K", "type": 3, "api": "csp_GZ" }
      ]
    }
    ''';
    final entries = TvBoxLiveParser.parseTvBoxConfigText(
      rawJson,
      localJarFilesByName: const {'spider.jar': '/sandbox/PyHub/jar/spider.jar'},
    );
    expect(entries, hasLength(1));
    expect(entries.first.kind, 'tvbox_jar');
    expect(entries.first.spiderUrl, '/sandbox/PyHub/jar/spider.jar;md5;abcdef');
  });

  test('CatVodNodeHostClient.resolveLocalDirPath 可将 Windows 跨端同步路径重映射到本机沙箱目录', () {
    final mapped = CatVodNodeHostClient.resolveLocalDirPath(
      r'Z:\other_pc\deepcloud_hiker_files\rules\CatVodHub\xiaosage.361123.xyz_ac91e63ac84a50a4',
      sandboxRootOverride: '/data/user/0/com.deepcloud.app.deepcloud_mobile/files/deepcloud_hiker_files',
    );
    expect(mapped, endsWith('CatVodHub${Platform.pathSeparator}xiaosage.361123.xyz_ac91e63ac84a50a4'));
    expect(mapped, isNot(contains(r'Z:\other_pc')));
  });
}
