import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_role_dispatcher.dart';
import 'package:deepcloud_mobile/core/engine/neutral_source_injection_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/app_source_manifest_prober.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/host_source_provider_materializer.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_ingestor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_resource_manage_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Unified Source Slots & Rule-Registered Governance', () {
    late Directory tempDir;
    late Database db;

    setUp(() async {
      HttpOverrides.global = null;
      tempDir = await Directory.systemTemp.createTemp('dc_unified_slots_');
      db = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'slots_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      ContributionRegistry.instance.providers.clearAllForTest();
      DslRoleDispatcher.resetMissingRolePromptsForTest();
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('1. 枕音 contributes.sources 主动注册并保留墨海本体开关与优先级', () async {
      final zhenyinFile = File(p.join('..', 'deepcloud-rules', 'rules', 'audio', 'zhenyin-music', 'rule.json'));
      final rawJson = await zhenyinFile.readAsString();
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      expect(DeepAppPackage.isValidJson(decoded), isTrue);

      final rule = HikerRule(
        id: 'zhenyin-music',
        title: '枕音',
        url: 'deepapp://zhenyin-music',
        type: 'deep_app',
        sourceJson: rawJson,
      );

      final synced = await AppSourceManifestProber.syncRuleSourcesToStore(rule);
      expect(synced, greaterThanOrEqualTo(4));

      final kwId = AppSourceManifestProber.scopedId('zhenyin-music', 'kw');
      final mgId = AppSourceManifestProber.scopedId('zhenyin-music', 'mg');

      // 用户在墨海本体禁用 kw 并把 mg 调为更高优先级
      await DslResourceSourceStore.setEnabled(kwId, false);
      await DslResourceSourceStore.reorderIds([mgId, kwId]);

      // 升级或刷新枕音规则包时，不得覆盖用户已调整的启用开关与优先级
      await AppSourceManifestProber.syncRuleSourcesToStore(rule);
      final all = await DslResourceSourceStore.loadAll(domainFilter: UnifiedSourceDomain.audio);
      final kwEntry = all.firstWhere((e) => e.id == kwId);
      final mgEntry = all.firstWhere((e) => e.id == mgId);
      expect(kwEntry.enabled, isFalse);
      expect(kwEntry.originType, UnifiedSourceDomain.originRuleRegistered);
      expect(mgEntry.sortOrder, lessThan(kwEntry.sortOrder));

      final policy = await AppSourceManifestProber.resolveRuntimePolicy('zhenyin-music');
      expect(policy.disabledSubIds, contains('kw'));
      expect(policy.orderedSubIds.indexOf('mg'), lessThan(policy.orderedSubIds.indexOf('wy')));
    });

    test('2. 墨海主动探测未标注规则 federate.sources 并在运行时跳过已禁用源', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(server.close);
      final hitIds = <String>[];
      server.listen((req) async {
        final seg = req.uri.pathSegments.isNotEmpty ? req.uri.pathSegments.first : '';
        hitIds.add(seg);
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'items': [
            {'id': '${seg}_1', 'title': '夜曲-$seg'}
          ],
        }));
        await req.response.close();
      });

      final pkgJson = jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'probe-music', 'name': '待探测音乐包', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'searchMusic': {
            'steps': [
              {
                'op': 'federate',
                'mode': 'search',
                'keyword': r'${state.keyword}',
                'sources': [
                  {
                    'id': 's1',
                    'url': 'http://127.0.0.1:${server.port}/s1?q=\${state.keyword}',
                    'extract': {
                      'type': 'json',
                      'root': r'$.items[*]',
                      'fields': {'id': 'id', 'title': 'title'},
                    },
                  },
                  {
                    'id': 's2',
                    'url': 'http://127.0.0.1:${server.port}/s2?q=\${state.keyword}',
                    'extract': {
                      'type': 'json',
                      'root': r'$.items[*]',
                      'fields': {'id': 'id', 'title': 'title'},
                    },
                  },
                ],
              }
            ],
          }
        },
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'p', 'type': 'Page', 'children': []},
          }
        },
      });

      final rule = HikerRule(id: 'probe-music', title: '待探测音乐包', url: 'deepapp://probe-music', type: 'deep_app', sourceJson: pkgJson);
      await AppSourceManifestProber.syncRuleSourcesToStore(rule);

      final s1Id = AppSourceManifestProber.scopedId('probe-music', 's1');
      final probed = await DslResourceSourceStore.findById(s1Id);
      expect(probed?.originType, UnifiedSourceDomain.originRuleProbed);

      // 在墨海本体禁用 s1 后，运行时只请求 s2
      await DslResourceSourceStore.setEnabled(s1Id, false);
      final pkg = DeepAppPackage.fromJson(jsonDecode(pkgJson) as Map<String, dynamic>);
      final outcome = await DslIsolateExecutor().execute(
        pkg,
        'searchMusic',
        {'state': {'keyword': '夜曲'}, 'params': const {}, 'route': const {}},
      );
      expect(hitIds, equals(['s2']));
      expect((outcome.data as List).length, 1);
      expect((outcome.data as List).first['title'], '夜曲-s2');
    });

    test('3. 统一主入口导入 .js 音频脚本 + 沙箱执行 + 角色调度聚合与优先降级', () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(server.close);
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'playUrl': 'http://127.0.0.1:${server.port}/stream/flac/123.flac'}));
        await req.response.close();
      });

      final jsScript = '''
/**
 * @name 示例社区音频脚本
 * @version 1.2.0
 * @author TestAuthor
 */
lx.on(lx.EVENT_NAMES.request, ({ source, action, info }) => {
  return new Promise((resolve, reject) => {
    lx.request('http://127.0.0.1:${server.port}/resolve?id=' + encodeURIComponent(info.musicInfo.id), { method: 'GET' }, (err, resp, body) => {
      if (err) return reject(err);
      resolve({ url: body.playUrl, quality: info.type });
    });
  });
});
''';

      final entry = await UnifiedSourceIngestor.tryImportJsSource('sample_music.js', jsScript);
      expect(entry, isNotNull);
      expect(entry!.effectiveDomain, UnifiedSourceDomain.audio);
      expect(entry.kind, 'audio_custom_script');

      await HostSourceProviderMaterializer.refresh(dio: Dio());
      final outcome = await DslRoleDispatcher.executeCallRole(
        {
          'op': 'callRole',
          'role': 'audio-resolver',
          'pipeline': 'resolveSongUrl',
          'mode': 'first-success',
          'params': {'id': 'm100', 'title': '晴天', 'quality': 'flac'},
        },
        DslIsolateExecutor(),
      );
      expect(outcome, isA<Map>());
      expect(outcome['url'], 'http://127.0.0.1:${server.port}/stream/flac/123.flac');
    });

    test('4. 兼容规则源注入只读脱敏隔离与影视投影屏蔽音频源', () async {
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'vid_1',
          kind: 'tvbox_cms',
          title: '影视源1',
          baseUrl: 'https://v.example/api',
        ),
      );
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'aud_secret',
          kind: 'audio_custom_script',
          domain: UnifiedSourceDomain.audio,
          title: '隐秘脚本源',
          secret: 'TOP_SECRET_TOKEN',
          scriptCode: 'lx.on("request", ()=>{});',
        ),
      );

      final redacted = await NeutralSourceInjectionBridge.listRedactedSources(domain: UnifiedSourceDomain.audio);
      expect(redacted.length, 1);
      expect(redacted.first.containsKey('secret'), isFalse);
      expect(redacted.first.containsKey('scriptCode'), isFalse);
      expect(redacted.first['title'], '隐秘脚本源');

      final all = await DslResourceSourceStore.loadAll();
      final videoProjected = DslSourceProjectionService.projectSources(
        hostAppId: 'biecuile-shell-template',
        toolkitSources: all,
      );
      expect(videoProjected.any((m) => m['id'] == 'vid_1'), isTrue);
      expect(videoProjected.any((m) => m['id'] == 'aud_secret'), isFalse);
    });

    testWidgets('5. 墨海本体管理抽屉渲染媒介域筛选、来源徽章、启停与优先级控制零溢出', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.runAsync(() async {
        await DslResourceSourceStore.upsertAll([
          const ToolkitResourceEntry(
            id: 'app_zhenyin-music__kw',
            kind: 'app_contributed_source',
            domain: UnifiedSourceDomain.audio,
            originType: UnifiedSourceDomain.originRuleRegistered,
            ownerAppId: 'zhenyin-music',
            title: '枕音 · 酷我音乐通道',
          ),
          const ToolkitResourceEntry(
            id: 'user_cms_1',
            kind: 'tvbox_cms',
            title: '用户影视源',
            baseUrl: 'https://v.example',
          ),
        ]);
      });

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DslResourceManageSheet())));
      for (var i = 0; i < 25 && find.textContaining('全部域').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.textContaining('全部域'), findsOneWidget);
      expect(find.textContaining('音乐'), findsWidgets);
      expect(find.text('枕音 · 酷我音乐通道'), findsOneWidget);
      expect(find.textContaining('来自 · zhenyin-music'), findsOneWidget);
      expect(find.byType(Switch), findsWidgets);
    });

    test('6. 枕音歌单广场等无 kwRid 曲目执行 resolveSongUrl 时自动检索酷我换链并在空时平滑降级', () async {
      final zhenyinFile = File(p.join('..', 'deepcloud-rules', 'rules', 'audio', 'zhenyin-music', 'rule.json'));
      final raw = jsonDecode(await zhenyinFile.readAsString()) as Map<String, dynamic>;
      final pkg = DeepAppPackage.fromJson(raw);
      final requestedUrls = <String>[];

      final outcome = await DslIsolateExecutor().execute(
        pkg,
        'resolveSongUrl',
        {
          'params': {
            'directSource': 'auto',
            'id': '750328',
            'title': '海阔天空',
            'artist': 'Beyond',
            'quality': '320kmp3',
          },
        },
        bypassCache: true,
        customHttpAdapter: (req) async {
          final url = '${req['url'] ?? ''}';
          requestedUrls.add(url);
          if (url.contains('search.kuwo.cn/r.s')) {
            return (
              status: 200,
              body: jsonEncode({
                'abslist': [
                  {'MUSICRID': 'MUSIC_998877', 'SONGNAME': '海阔天空'},
                ],
              }),
              finalUrl: url,
            );
          }
          if (url.contains('nmobi.kuwo.cn/mobi.s') && url.contains('rid=998877')) {
            return (
              status: 200,
              body: jsonEncode({
                'code': 200,
                'data': {'url': 'https://cdn.example.com/beyond_320k.mp3'},
              }),
              finalUrl: url,
            );
          }
          return (status: 500, body: '{"code":-2}', finalUrl: url);
        },
      );

      expect(outcome.data, isA<Map>());
      expect(outcome.data['url'], 'https://cdn.example.com/beyond_320k.mp3');
      expect(requestedUrls.any((u) => u.contains('search.kuwo.cn/r.s')), isTrue);
      expect(requestedUrls.any((u) => u.contains('rid=998877')), isTrue);
      expect(requestedUrls.any((u) => u.contains('oiapi.net')), isFalse);
    });
  });
}
