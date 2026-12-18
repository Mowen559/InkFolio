import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/sync_timestamp_helper.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_merger.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_sync_service.dart';
import 'package:deepcloud_mobile/core/toolkits/app_source_manifest_prober.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_editorial_theme_scope.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_capsule_shell.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/appearance_settings_sheet.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/app_wallpaper_backdrop.dart';
import 'package:deepcloud_mobile/presentation/theme/liquid_glass_style.dart';

Future<Database> _openTestDb(String path) => databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 9,
        singleInstance: false,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      ),
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('AppearanceSettingsTile layout & Liquid Glass visuals', () {
    final appearance = AppearanceConfigService.instance;

    setUp(() async {
      appearance.debugVarReaderOverride = (_) async => null;
      appearance.debugVarWriterOverride = (_, __) async {};
      await appearance.resetDefaults();
    });

    tearDown(() async {
      await appearance.resetDefaults();
      appearance.debugVarReaderOverride = null;
      appearance.debugVarWriterOverride = null;
    });

    testWidgets('窄屏开启液态玻璃长摘要时「外观与主题」标题与副标题不被挤压折成窄条', (tester) async {
      await appearance.setAccentColor(0xFFE11D48);
      await appearance.setLiquidGlassEnabled(true);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildLightTheme(appearance.accentColor, true),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 340,
                child: AppearanceSettingsTile(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final titleFinder = find.text('外观与主题');
      final subFinder = find.text('背景模式、强调色、自定义背景、液态玻璃');
      expect(titleFinder, findsOneWidget);
      expect(subFinder, findsOneWidget);
      expect(find.textContaining('液态玻璃'), findsWidgets);

      final titleBox = tester.renderObject<RenderBox>(titleFinder);
      final subBox = tester.renderObject<RenderBox>(subFinder);
      final columnBox = tester.renderObject<RenderBox>(
        find.ancestor(of: titleFinder, matching: find.byType(Column)).first,
      );
      // 标题列拥有充足水平宽度且保持单行高度，不会再被挤压成 80px 窄柱或 4 行折行
      expect(columnBox.size.width, greaterThan(180));
      expect(titleBox.size.height, lessThan(28));
      expect(subBox.size.width, greaterThan(180));
      expect(subBox.size.height, lessThan(42));
      // 卡片本身接入 BackdropFilter 液态玻璃模糊
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('宽屏视图保持单行摘要布局且液态玻璃容器在开启前后渲染可辨识差异', (tester) async {
      await appearance.setLiquidGlassEnabled(false);

      final solidLight = AppTheme.buildLightTheme(const Color(0xFFE11D48), false);
      final glassLight = AppTheme.buildLightTheme(const Color(0xFFE11D48), true);
      expect(solidLight.cardTheme.color!.opacity, 1.0);
      expect(glassLight.cardTheme.color!.opacity, lessThan(0.65));

      final pillOff = LiquidGlassStyle.chromeDecoration(
        brightness: Brightness.light,
        accent: const Color(0xFFE11D48),
        fallbackColor: Colors.white,
        liquidGlass: false,
      );
      final pillOn = LiquidGlassStyle.chromeDecoration(
        brightness: Brightness.light,
        accent: const Color(0xFFE11D48),
        fallbackColor: Colors.white,
        liquidGlass: true,
      );
      expect(pillOff.gradient, isNull);
      expect(pillOn.gradient, isNotNull);

      await appearance.setLiquidGlassEnabled(true);
      await tester.pumpWidget(
        MaterialApp(
          theme: glassLight,
          home: Scaffold(
            appBar: const DeepCloudTitleBar(title: '外观测试', showSearch: false),
            body: SizedBox(
              width: 600,
              child: Column(
                children: [
                  const AppearanceSettingsTile(),
                  Expanded(
                    child: DslEditorialThemeScope(
                      surfaceMode: 'light',
                      enabled: true,
                      child: DslFloatingCapsuleMobileShell(
                        items: const [
                          {'value': 'home', 'label': '首页', 'icon': 'home'},
                          {'value': 'search', 'label': '搜索', 'icon': 'search'},
                        ],
                        activeValue: 'home',
                        loading: false,
                        scrollController: null,
                        stageFocusNode: FocusNode(),
                        resolveIcon: (_) => Icons.home_rounded,
                        onSelect: (_, __) {},
                        child: const DslGlassSurface(child: Text('玻璃卡片正文')),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(BackdropFilter), findsWidgets);
    });
  });

  group('Rule & Storage KV update anti-reset protection', () {
    late Directory tempDir;
    late Database db;

    setUp(() async {
      HttpOverrides.global = null;
      tempDir = await Directory.systemTemp.createTemp('dc_rule_reset_');
      db = await _openTestDb(p.join(tempDir.path, 'local.db'));
      AppDatabase.instance.setDatabaseForTesting(db);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('SyncTimestampHelper 忽略 DEFAULT 0 并拦截零时间戳/低版本远端规则覆盖', () {
      expect(
        SyncTimestampHelper.maxTimestamp(
          {'updated_at': 0, 'create_time': 1700000005000},
          const ['updated_at', 'create_time'],
        ),
        1700000005000,
      );
      expect(
        SyncTimestampHelper.shouldRejectRemoteRule(
          localUpdated: 1700000010000,
          remoteUpdated: 0,
          localVersion: '2.0.0',
          remoteVersion: '1.0.0',
        ),
        isTrue,
      );
      expect(
        SyncTimestampHelper.shouldRejectRemoteRule(
          localUpdated: 1700000010000,
          remoteUpdated: 1700000010000,
          localVersion: '2.1.0',
          remoteVersion: '2.0.9',
        ),
        isTrue,
      );
    });

    test('importSnapshot 与 mergeStorageKv 不会在规则/KV 更新后用无时间戳或旧远端数据重置本地状态', () async {
      await AppDatabase.instance.insertOrUpdateRulesBatch([
        HikerRule(
          id: 'rule_yingke',
          title: '影客',
          version: '2.0.0',
          url: 'https://example.com/v2',
          findRule: 'js://v2',
        ),
      ]);
      await AppDatabase.instance.putVar('sys_deep_dsl_apps_v1', jsonEncode([
        {'app': {'id': 'yingke', 'version': '2.0.0'}},
      ]));

      // 验证 putVar 同步写入 updated_at > 0
      final kvRows = await db.query('hk_storage', where: 'storage_key = ?', whereArgs: ['sys_deep_dsl_apps_v1']);
      expect((kvRows.first['updated_at'] as num).toInt(), greaterThan(0));

      // 模拟旧库行 updated_at 为 0 但 update_time 为最新时间时的防覆写保护
      final futureSafeTs = DateTime.now().millisecondsSinceEpoch + 50000;
      await db.insert(
        'hk_storage',
        {
          'storage_key': 'market_installed_hashes_v1',
          'storage_value': '{"rule_yingke":"hash_v2"}',
          'update_time': futureSafeTs,
          'updated_at': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await WebDavDomainMerger.mergeStorageKv([
        {
          'key': 'market_installed_hashes_v1',
          'value': '{"rule_yingke":"hash_v1_stale"}',
          'updateTime': futureSafeTs - 10000,
        },
      ]);
      expect(await AppDatabase.instance.getVar('market_installed_hashes_v1'), '{"rule_yingke":"hash_v2"}');

      // 模拟远端无 updated_at（0）旧规则与旧 timestamps 尝试回写 hk_rules
      await AppDatabase.instance.importSnapshot({
        'rules': [
          {
            'id': 'rule_yingke',
            'title': '影客',
            'version': '1.0.0',
            'url': 'https://example.com/v1',
            'find_rule': 'js://v1_stale',
            'updated_at': 0,
          },
        ],
        'storage': [
          {
            'storage_key': 'sys_deep_dsl_apps_v1',
            'storage_value': '[{"app":{"id":"yingke","version":"1.0.0"}}]',
            'update_time': 0,
          },
        ],
      });

      final persisted = await AppDatabase.instance.getRuleById('rule_yingke');
      expect(persisted?.version, '2.0.0');
      expect(persisted?.findRule, 'js://v2');
      expect(
        await AppDatabase.instance.getVar('sys_deep_dsl_apps_v1'),
        contains('"2.0.0"'),
      );
    });

    test('WebDAV V2 同步在本地更新规则后触发时保留并上行新版本，不被远端旧规则覆写重置', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => server.close(force: true));
      final files = <String, List<int>>{};

      server.listen((req) async {
        final body = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        final pth = req.uri.path;
        if (req.method == 'MKCOL') {
          req.response.statusCode = 201;
        } else if (req.method == 'PUT') {
          files[pth] = body;
          req.response.statusCode = 201;
        } else if (req.method == 'GET') {
          final hit = files[pth];
          req.response.statusCode = hit == null ? 404 : 200;
          if (hit != null) req.response.add(hit);
        } else {
          req.response.statusCode = 405;
        }
        await req.response.close();
      });

      final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', remoteDir: '/deepcloud');

      // 1. 先初始化本地 v1 并同步到 WebDAV
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'rule_reset_guard', title: '测试剧场', version: '1.0.0', url: 'https://v1.test', findRule: 'v1'),
      );
      final first = await WebDavDomainSyncService.instance.sync(cfg);
      expect(first.success, isTrue);

      // 2. 模拟远端被旧端写成了无时间戳 v1_old（rules_index hash 变更）
      files['/dav/deepcloud/sync_v2/domains/rules/rule_reset_guard_${files.keys.firstWhere((k) => k.contains('rule_reset_guard')).split('rule_reset_guard_').last}'] =
          utf8.encode(jsonEncode({
        'id': 'rule_reset_guard',
        'title': '测试剧场',
        'version': '1.0.0',
        'url': 'https://v1_old.test',
        'find_rule': 'v1_old',
        'updated_at': 0,
      }));
      files['/dav/deepcloud/sync_v2/manifest.json'] = utf8.encode(jsonEncode({
        'schemaVersion': 2,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'deviceId': 'peer_old',
        'domains': {
          'rules_index': {
            'file': 'domains/rules_index.json',
            'hash': 'stale_remote_idx_hash',
            'updatedAt': 0,
            'count': 1,
          },
        },
      }));
      files['/dav/deepcloud/sync_v2/domains/rules_index.json'] = utf8.encode(jsonEncode({
        'items': [
          {
            'id': 'rule_reset_guard',
            'title': '测试剧场',
            'file': files.keys.firstWhere((k) => k.contains('rule_reset_guard')).split('/domains/').last,
            'hash': 'stale_rule_hash',
            'updatedAt': 0,
          },
        ],
      }));

      // 3. 本地完成规则升级 v2.0.0，随后触发自动同步（等价于 SyncManager 3s 后回调 syncDomainWebDav）
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'rule_reset_guard', title: '测试剧场', version: '2.0.0', url: 'https://v2.test', findRule: 'v2_new'),
      );
      final second = await WebDavDomainSyncService.instance.sync(cfg);
      expect(second.success, isTrue);

      final afterSync = await AppDatabase.instance.getRuleById('rule_reset_guard');
      expect(afterSync?.version, '2.0.0');
      expect(afterSync?.findRule, 'v2_new');

      // 远端文件也被本地 v2.0.0 刷新
      final remoteRuleKey = files.keys.firstWhere((k) => k.contains('rule_reset_guard'));
      expect(utf8.decode(files[remoteRuleKey]!), contains('v2_new'));
    });

    test('重导入曾删除的媒体源会清理旧墓碑且用户导入源不被规则探测误清', () async {
      const target = ToolkitResourceEntry(
        id: 'src_reimport_guard',
        kind: 'tvbox_py',
        title: '重导入爬虫源',
        baseUrl: '/tmp/demo.py',
        originType: UnifiedSourceDomain.originUserImported,
        ownerAppId: 'rule_owner_x',
      );
      await DslResourceSourceStore.upsert(target);
      await DslResourceSourceStore.remove(target.id);
      expect(await DslResourceSourceStore.findById(target.id), isNull);

      // 重新导入同 ID 源并立即触发 WebDAV 域合流 + 规则贡献扫描
      await DslResourceSourceStore.upsertAll([target]);
      await WebDavDomainMerger.mergeSources([
        {'id': 'src_peer_kept', 'kind': 'cms', 'title': '对端源', 'updatedAtMs': 1700000000000},
      ]);
      await AppSourceManifestProber.syncRuleSourcesBatch([
        HikerRule(id: 'rule_owner_x', title: '宿主壳', url: 'https://host.test'),
      ]);

      final restored = await DslResourceSourceStore.findById(target.id);
      expect(restored, isNotNull);
      expect(restored!.title, '重导入爬虫源');
      expect(await DslResourceSourceStore.findById('src_peer_kept'), isNotNull);
    });

    testWidgets('自定义背景壁纸持久化渲染且远端偏好同步不覆写本机壁纸', (tester) async {
      final appearance = AppearanceConfigService.instance;
      final wpFile = File(p.join(tempDir.path, 'custom_bg.png'));
      // 合法 1x1 透明 PNG（文件 I/O 与数据库/同步调用必须在 runAsync 中执行，避免 FakeAsync 挂起）
      await tester.runAsync(() async {
        wpFile.writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
        ));
        await appearance.init(force: true);
        await appearance.setCustomBackgroundPath(wpFile.path);
        await appearance.setCustomBackgroundBlur(true);
        await appearance.setLiquidGlassEnabled(true);
      });
      expect(appearance.hasCustomBackground, isTrue);
      expect(appearance.summaryLabel, contains('自定义背景'));

      // 远端同步不含本地路径时不得清空本地壁纸
      await tester.runAsync(() async {
        await WebDavDomainMerger.applyPreferencesMap({
          'updatedAt': DateTime.now().millisecondsSinceEpoch + 60000,
          'appearance': {
            'themeMode': 'light',
            'accentColor': 0xFFE11D48,
            'liquidGlass': true,
            'customBackgroundPath': '',
          },
        });
      });
      expect(appearance.customBackgroundPath, wpFile.path);
      expect(appearance.hasCustomBackground, isTrue);

      final themeWithWp = AppTheme.buildLightTheme(appearance.accentColor, true, true);
      expect(themeWithWp.scaffoldBackgroundColor, Colors.transparent);

      await tester.pumpWidget(
        MaterialApp(
          theme: themeWithWp,
          home: const AppWallpaperBackdrop(
            child: Scaffold(
              body: DslEditorialThemeScope(
                surfaceMode: 'light',
                enabled: true,
                child: DslGlassSurface(child: Text('自定义壁纸正文')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsWidgets);
      await tester.runAsync(() => appearance.resetDefaults());
    });
  });
}
