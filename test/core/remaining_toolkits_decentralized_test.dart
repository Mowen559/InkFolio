import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/builtin_toolkit_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/clipboard_media_action_dialog.dart';

Map<String, dynamic> _readRuleJson(String slug) {
  final candidates = [
    p.join('..', 'deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
    p.join('deepcloud-rules', 'rules', 'tool', slug, 'rule.json'),
  ];
  final file = candidates.map(File.new).firstWhere((f) => f.existsSync());
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

Future<DeepAppPackage> _installRule(String slug) async {
  final json = _readRuleJson(slug);
  await DslAppRepository.saveRawPackageJson(json);
  return DeepAppPackage.fromJson(json);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('剩余工具包零内置去中心化与角色调度闭环', () {
    late Directory tempDir;
    late Database testDb;
    late DslIsolateExecutor executor;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_rem_toolkits_test_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      LocalCredentialVaultService.resetForTest();
      ContributionRegistry.instance.resetAllForTest();
      executor = DslIsolateExecutor(
        appResolver: DslAppRepository.resolveAppById,
        capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
    });

    tearDown(() async {
      ContributionRegistry.instance.resetAllForTest();
      LocalCredentialVaultService.resetForTest();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('客户端零预置：所有 7 个迁移工具包与影客未安装前均不内置于 BuiltinToolkitRegistry 或数据库', () async {
      const slugs = [
        'toolkit-media-server',
        'toolkit-tmdb-scraper',
        'toolkit-series-tracker',
        'toolkit-widget-hub',
        'toolkit-python-spider',
        'toolkit-video-enhancer',
        'toolkit-env-detector',
      ];
      for (final slug in slugs) {
        expect(BuiltinToolkitRegistry.findById(slug), isNull);
        expect(await DslAppRepository.resolveAppById(slug), isNull);
      }
      await DslAppRepository.syncContributions();
      expect(ContributionRegistry.instance.providers.listByRole('metadata-provider'), isEmpty);
      expect(ContributionRegistry.instance.providers.listByRole('tracker-provider'), isEmpty);
      expect(ContributionRegistry.instance.providers.listByRole('widget-provider'), isEmpty);
      expect(ContributionRegistry.instance.providers.listByRole('system-utility'), isEmpty);
    });

    test('安装 7 个 v2 工具包后按角色精准注册 ContributionRegistry', () async {
      const slugs = [
        'toolkit-media-server',
        'toolkit-tmdb-scraper',
        'toolkit-series-tracker',
        'toolkit-widget-hub',
        'toolkit-python-spider',
        'toolkit-video-enhancer',
        'toolkit-env-detector',
      ];
      for (final slug in slugs) {
        final pkg = await _installRule(slug);
        expect(pkg.version, greaterThanOrEqualTo(2), reason: '$slug should be >= v2');
      }
      await DslAppRepository.syncContributions();

      expect(
        ContributionRegistry.instance.providers.listByRole('metadata-provider').map((e) => e.providerId),
        contains('toolkit-tmdb-scraper'),
      );
      expect(
        ContributionRegistry.instance.providers.listByRole('tracker-provider').map((e) => e.providerId),
        contains('toolkit-series-tracker'),
      );
      expect(
        ContributionRegistry.instance.providers.listByRole('widget-provider').map((e) => e.providerId),
        contains('toolkit-widget-hub'),
      );
      expect(
        ContributionRegistry.instance.providers.listByRole('system-utility').map((e) => e.providerId),
        containsAll(['toolkit-video-enhancer', 'toolkit-env-detector']),
      );
      expect(
        ContributionRegistry.instance.providers.listByRole('searchable-source').map((e) => e.providerId),
        containsAll(['toolkit-media-server', 'toolkit-tmdb-scraper', 'toolkit-python-spider']),
      );
    });

    test('TMDB 与媒体服务器工具包支持本机配置持久化并双向同步 localVault', () async {
      final tmdbPkg = await _installRule('toolkit-tmdb-scraper');
      final mediaPkg = await _installRule('toolkit-media-server');

      await executor.execute(tmdbPkg, 'saveConfig', const {
        'params': {
          'apiKey': 'tmdb_test_key_9988',
          'apiProxy': 'https://tmdb-proxy.example',
          'imageProxy': 'https://img-proxy.example',
          'language': 'zh-CN',
        },
      });
      final tmdbCfg = await executor.execute(tmdbPkg, 'getConfig', const {});
      expect(tmdbCfg.data['configured'], isTrue);
      final vaultedTmdbRaw = (await LocalCredentialVaultService.loadNamespace('tmdb'))['config']?.secret ?? '';
      expect(jsonDecode(vaultedTmdbRaw)['apiKey'], 'tmdb_test_key_9988');
      expect((await TmdbToolkitService.loadConfig()).apiProxy, 'https://tmdb-proxy.example');

      final savedSources = await executor.execute(mediaPkg, 'saveServer', const {
        'params': {
          'kind': 'emby',
          'title': '客厅 NAS',
          'baseUrl': 'https://nas.example:8096',
          'token': 'emby_secret_123',
        },
      });
      final list = (savedSources.data as List).cast<Map>();
      expect(list.any((s) => s['title'] == '客厅 NAS' && s['badge'] == 'Emby'), isTrue);
      final entries = await DslResourceSourceStore.loadAll(kindFilter: 'emby');
      expect(entries, hasLength(1));
      expect((await LocalCredentialVaultService.loadNamespace('media_server'))[entries.first.id]?.secret, 'emby_secret_123');
    });

    test('画面均衡、环境检测与影客 v7 通过 callRole 解耦调度且零安装时安全降级', () async {
      final eqPkg = await _installRule('toolkit-video-enhancer');
      final envPkg = await _installRule('toolkit-env-detector');
      final yingkePkg = DeepAppPackage.fromJson(_readRuleJson('biecuile-shell-template'));
      expect(yingkePkg.version, greaterThanOrEqualTo(7));

      // 1) 未注册 tracker/metadata provider 时，影客 v7 callRole 走 fallback 不崩溃
      ContributionRegistry.instance.resetAllForTest();
      final emptyTrack = await executor.execute(yingkePkg, 'loadTracking', const {});
      expect(emptyTrack.data, isEmpty);
      final emptyCheck = await executor.execute(yingkePkg, 'checkTrack', const {
        'route': {'sourceId': 'demo', 'id': 'v1'},
      });
      expect(emptyCheck.data['tracked'], isFalse);
      final emptyTrending = await executor.execute(yingkePkg, 'loadTmdbTrending', const {});
      expect(emptyTrending.data, isEmpty);

      // 2) 安装对应工具包并同步贡献后，影客 v7 通过 tracker-provider / metadata-provider 完成全链路操作
      await _installRule('toolkit-series-tracker');
      final tmdbPkg = await _installRule('toolkit-tmdb-scraper');
      await DslAppRepository.syncContributions();

      final toggled = await executor.execute(yingkePkg, 'toggleTrack', const {
        'params': {'sourceId': 'demo', 'itemId': 'v1', 'title': '测试剧集', 'badge': '更新至02集'},
      });
      expect(toggled.data['tracked'], isTrue);

      final checked = await executor.execute(yingkePkg, 'checkTrack', const {
        'route': {'sourceId': 'demo', 'id': 'v1'},
      });
      expect(checked.data['tracked'], isTrue);

      final trackedList = await executor.execute(yingkePkg, 'loadTracking', const {});
      final rows = (trackedList.data as List).cast<Map>();
      final matched = rows.firstWhere((e) => e['title'] == '测试剧集');
      final trackedEntryId = '${matched['id'] ?? ''}';
      expect(trackedEntryId, isNotEmpty);

      final enriched = await executor.execute(tmdbPkg, 'enrichDetail', const {
        'params': {'detail': {'id': 'v1', 'title': '测试剧集', 'year': '2026', 'rating': '8.5', 'description': '简介'}},
      });
      expect(enriched.data['title'], '测试剧集');

      final afterRemove = await executor.execute(yingkePkg, 'removeTracking', {
        'params': {'entryId': trackedEntryId, 'itemId': 'v1'},
      });
      expect((afterRemove.data as List).any((e) => e['title'] == '测试剧集'), isFalse);

      // 3) 画面均衡 & 中立原语 (nodeWorker / androidJarBridge)
      final eqUpdated = await executor.execute(eqPkg, 'setConfig', const {
        'params': {'brightness': '12', 'contrast': '8'},
      });
      expect(eqUpdated.data['brightness'], 12);
      final eqReset = await executor.execute(eqPkg, 'resetConfig', const {});
      expect(eqReset.data['brightness'], 0);

      final nodeSupport = await executor.execute(envPkg, 'probeNode', const {});
      expect(nodeSupport.data, isA<Map>());
      final jarSupport = await executor.execute(envPkg, 'probeJar', const {});
      expect(jarSupport.data['supported'], isA<bool>());
    });

    test('ClipboardMediaActionDialog.findMatchingProviderApp 自动补齐首帧同步竞态后检出已装磁力云播', () async {
      await _installRule('toolkit-magnet-player');
      // 模拟启动首帧或口令刚导入时内存注册表尚未同步（清空 ContributionRegistry 但 DB 已持久化）
      ContributionRegistry.instance.resetAllForTest();
      expect(ContributionRegistry.instance.providers.listByRole('magnet-provider'), isEmpty);

      final found = await ClipboardMediaActionDialog.findMatchingProviderApp('magnet-provider', 'magnet');
      expect(found, isNotNull);
      expect(found!.id, 'toolkit-magnet-player');
      expect(found.name, '磁力云播');
    });
  });
}
