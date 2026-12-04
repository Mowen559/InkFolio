import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_embedded_script.dart';
import 'package:deepcloud_mobile/core/engine/python/python_daemon_client.dart';
import 'package:deepcloud_mobile/core/engine/python/python_executable_resolver.dart';
import 'package:deepcloud_mobile/core/engine/python/python_runtime_loader.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_add_resource_sheet.dart';

class _TestPathProvider extends PathProviderPlatform {
  final String dirPath;
  _TestPathProvider(this.dirPath);

  @override
  Future<String?> getApplicationSupportPath() async => dirPath;

  @override
  Future<String?> getTemporaryPath() async => dirPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('BieCuiLe 添加资源分组弹窗 UI 与动作映射', () {
    testWidgets('展示全部 4 个分组 11 个入口并在点击后返回目标 target', (tester) async {
      String? pickedTarget;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  pickedTarget = await DslAddResourceSheet.show(ctx);
                },
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();

      expect(find.text('添加资源'), findsOneWidget);
      for (final sec in kDslAddResourceSections) {
        expect(find.text(sec.title), findsOneWidget);
        for (final item in sec.items) {
          expect(find.text(item.title), findsOneWidget);
        }
      }

      await tester.ensureVisible(find.text('导入文件'));
      await tester.tap(find.text('导入文件'));
      await tester.pumpAndSettle();
      expect(pickedTarget, 'toolkitImportFiles');
    });

    testWidgets('支持 TV 遥控器 D-Pad 上下跨分组寻焦并按 Enter 选中最后一项与 Escape 关闭', (tester) async {
      String? pickedTarget;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  pickedTarget = await DslAddResourceSheet.show(ctx);
                },
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();

      // 初始焦点应在首行 Emby 服务器，连续 10 次下方向键应直达最后一项「从 ZIP 本地包导入」
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pickedTarget, 'toolkitImportZip');

      // 再次打开后按上方向键聚焦关闭按钮，按 Escape 关闭并返回 null
      pickedTarget = 'sentinel';
      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(pickedTarget, isNull);
    });

    testWidgets('SidebarShell ⇄ FloatingBar ⇄ SourceCard 全链路 TV 遥控器 D-Pad 双向可达', (tester) async {
      final prevTv = DeviceProfile.forceTvMode;
      DeviceProfile.forceTvMode = true;
      await tester.binding.setSurfaceSize(const Size(1200, 760));
      addTearDown(() {
        DeviceProfile.forceTvMode = prevTv;
        tester.binding.setSurfaceSize(null);
      });

      final clickedActions = <String>[];
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'yingke-demo', 'name': '影客', 'version': 1, 'entryPage': 'home'},
        'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell'},
        'pages': {
          'home': {
            'title': '影客',
            'targets': ['desktop', 'mobile'],
            'state': {
              'activeView': 'sources',
              'sources': [
                {'id': 's_1', 'title': '瓜子影视', 'badge': 'TVBox/Py', 'statusText': '可用', 'active': false, 'url': 'a.py', 'metricLeft': 'Py', 'metricRight': '3.14'},
              ],
            },
            'root': {
              'id': 'root',
              'type': 'SidebarShell',
              'props': {
                'brandTitle': '影客',
                'activeValue': 'sources',
                'sections': [
                  {
                    'title': '来源',
                    'items': [
                      {'label': '资源', 'value': 'sources', 'icon': 'source'},
                    ],
                  },
                ],
              },
              'children': [
                {
                  'id': 'v_src',
                  'type': 'Column',
                  'props': {'gap': 20},
                  'children': [
                    {
                      'id': 'hdr',
                      'type': 'Row',
                      'props': {'justify': 'between'},
                      'children': [
                        {'id': 'ttl', 'type': 'Text', 'props': {'text': '资源', 'size': '2xl', 'weight': 'bold'}},
                        {
                          'id': 'tb',
                          'type': 'FloatingBar',
                          'children': [
                            {'id': 'b0', 'type': 'IconButton', 'variant': 'ghost', 'props': {'icon': 'tune', 'label': '规则管理', 'iconOnly': true}, 'onClick': [{'type': 'toast', 'message': 'tune'}]},
                            {'id': 'b1', 'type': 'IconButton', 'variant': 'ghost', 'props': {'icon': 'search', 'label': '搜索源', 'iconOnly': true}, 'onClick': [{'type': 'toast', 'message': 'search'}]},
                            {'id': 'b2', 'type': 'IconButton', 'variant': 'ghost', 'props': {'icon': 'add', 'label': '添加资源', 'iconOnly': true}, 'onClick': [{'type': 'toast', 'message': 'add'}]},
                          ],
                        },
                      ],
                    },
                    {
                      'id': 'grid',
                      'type': 'Grid',
                      'props': {'columns': {'desktop': 4}, 'gap': 14},
                      'bind': '\${state.sources}',
                      'itemTemplate': {
                        'id': 'card',
                        'type': 'SourceCard',
                        'onClick': [{'type': 'toast', 'message': 'card'}],
                      },
                    },
                  ],
                },
              ],
            },
          },
        },
      });

      final pageDef = pkg.mobilePages['home']!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: pageDef.root,
              state: pageDef.state,
              onTriggerActions: (acts, {item, index, event}) {
                for (final a in acts) {
                  clickedActions.add('${a['message']}');
                }
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 侧边栏按右键进入 FloatingBar，连续两次右移命中「添加资源(+)」并按 Enter 触发
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(clickedActions, contains('add'));

      // 下方向键进入下方 SourceCard 卡片并触发，上方向键应直接回到 FloatingBar（恢复先前的 '+' 按钮），再左移两步命中 tune
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(clickedActions, contains('card'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(clickedActions.last, 'add');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(clickedActions.last, 'tune');
    });
  });

  group('PythonExecutableResolver 与非 ASCII 路径/stdout 隔离', () {
    test('parseWhereOrPyOutput 过滤 WindowsApps 后置并解析 py -0p', () {
      const sample = '''
 -V:3.14 *        C:\\Users\\demo\\AppData\\Local\\Python\\pythoncore-3.14-64\\python.exe
 -V:3.12          D:\\_python\\install\\python.exe
C:\\Users\\demo\\AppData\\Local\\Microsoft\\WindowsApps\\python.exe
''';
      final parsed = PythonExecutableResolver.parseWhereOrPyOutput(sample, isWindows: true);
      expect(parsed.first, isNot(contains('WindowsApps')));
      expect(parsed.any((e) => e.contains('pythoncore-3.14-64')), isTrue);
      expect(parsed.last.toLowerCase(), contains('windowsapps'));
    });

    test('cleanProcessEnv 清理 PYTHONHOME/PYTHONPATH 并保留 UTF-8 设置', () {
      final env = PythonExecutableResolver.cleanProcessEnv();
      expect(env.containsKey('PYTHONHOME'), isFalse);
      expect(env.containsKey('PYTHONPATH'), isFalse);
      expect(env['PYTHONUTF8'], '1');
      expect(env['PYTHONIOENCODING'], 'utf-8');
    });
  });

  group('TVBox Py 空首页双级兜底、playerContent 播放解析与测速探活', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      PythonExecutableResolver.resetCacheForTest();
      await PythonDaemonClient.instance.dispose();
      tempDir = await Directory.systemTemp.createTemp('墨海_py_align_');
      PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'unit.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      await PythonDaemonClient.instance.dispose();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('homeContent 空列表回落 categoryContent，detail 带 flag 且 play 调用 playerContent 拼接头', () async {
      final candidates = await PythonExecutableResolver.resolveOrderedCandidates();
      final hasPy = candidates.any((b) {
        try {
          return Process.runSync(b, ['--version'], runInShell: PythonExecutableResolver.shouldRunInShell(b)).exitCode == 0;
        } catch (_) {
          return false;
        }
      });
      if (!hasPy) return;

      final pyPath = p.join(tempDir.path, '中文源_瓜子测试.py');
      File(pyPath).writeAsStringSync('''# -*- coding: utf-8 -*-
print("=== spider module stdout noise ===")
from base.spider import Spider

class Spider(Spider):
    def homeContent(self, filter):
        print("noisy print in homeContent")
        return {"class": [{"type_id": "10", "type_name": "热门剧"}], "filters": {}}

    def homeVideoContent(self):
        return {"list": []}

    def categoryContent(self, tid, pg, filter, extend):
        return {
            "list": [{"vod_id": f"vod_{tid}_1", "vod_name": " fallback首类影片", "vod_pic": "https://img.example/p.jpg", "vod_remarks": "更新至1集"}],
            "page": 1,
        }

    def detailContent(self, ids):
        return {
            "list": [{
                "vod_id": ids[0],
                "vod_name": "fallback首类影片",
                "vod_play_from": "主线路\$\$\$备用线路",
                "vod_play_url": "第1集\$ep_token_001#第2集\$ep_token_002\$\$\$HD\$ep_token_b1",
            }]
        }

    def playerContent(self, flag, id, vipFlags):
        return {
            "parse": 0,
            "url": f"https://cdn.example/{flag}/{id}.m3u8",
            "header": json.dumps({"User-Agent": "TestPlayer/1.0", "Referer": "https://ref.example/"}) if "json" in globals() else '{"User-Agent": "TestPlayer/1.0", "Referer": "https://ref.example/"}',
        }
''');

      // 1) 验证 CLI 模式下 print 不破坏 pyspider_entry.py 的单行 JSON 协议输出
      final rtDir = await PythonRuntimeLoader.getRuntimePath();
      final cliRes = Process.runSync(
        candidates.first,
        [p.join(rtDir, 'pyspider_entry.py'), jsonEncode({'pyPath': pyPath, 'method': 'homeContent', 'args': [true]})],
        workingDirectory: rtDir,
        runInShell: PythonExecutableResolver.shouldRunInShell(candidates.first),
        environment: PythonExecutableResolver.cleanProcessEnv(),
      );
      expect(cliRes.exitCode, 0);
      final parsedStdout = jsonDecode(cliRes.stdout.toString().trim()) as Map;
      expect(parsedStdout['code'], '200');
      expect(PySpiderEmbeddedScript.baseSpiderSource, contains('def postJson('));

      // 2) 写入资源仓库，验证首屏 list 自动回落首分类、detail 携带 flag、play 调用 playerContent
      final savedEntry = ToolkitResourceEntry(
        id: 'tvbox_py_guazi_demo',
        kind: 'tvbox_py',
        title: '瓜子测试',
        baseUrl: pyPath,
        group: '本地 Python 源',
      );
      await DslResourceSourceStore.upsert(savedEntry);

      final dio = Dio();
      final listRes = await DslToolkitCatalogRouter.handleCatalogStage(
        savedEntry,
        stage: 'list',
        step: const {'stage': 'list', 'category': '', 'page': 1},
        dio: dio,
      ) as List;
      expect(listRes, isNotEmpty);
      expect(listRes.first['title'], 'fallback首类影片');

      final detailRes = await DslToolkitCatalogRouter.handleCatalogStage(
        savedEntry,
        stage: 'detail',
        step: const {'stage': 'detail', 'id': 'vod_10_1', 'title': 'fallback首类影片'},
        dio: dio,
      ) as Map;
      final playlists = detailRes['playlists'] as List;
      expect(playlists.first['episodes'].first['flag'], '主线路');

      final playRes = await DslToolkitCatalogRouter.handleCatalogStage(
        savedEntry,
        stage: 'play',
        step: const {'stage': 'play', 'flag': '主线路', 'id': 'ep_token_001', 'url': 'ep_token_001'},
        dio: dio,
      ) as Map;
      expect(playRes['url'], contains('https://cdn.example/主线路/ep_token_001.m3u8'));
      expect(playRes['url'], contains('@User-Agent=TestPlayer/1.0'));
      expect(playRes['url'], contains('@Referer=https://ref.example/'));

      // 3) 验证 DslHostBridge installedRules 高亮 activeSourceId，且 probeUrl 对 .py 执行真实探活
      final sources = await DslHostBridge.executeHostQuery(
        const {'target': 'installedRules', 'activeSourceId': 'tvbox_py_guazi_demo'},
        const {},
        appId: 'biecuile-shell-template',
        dio: dio,
      ) as List;
      expect(sources.first['active'], isTrue);

      final probed = await DslHostBridge.executeHostQuery(
        {'target': 'probeUrl', 'urls': sources},
        const {},
        appId: 'biecuile-shell-template',
        dio: dio,
      ) as List;
      expect(probed.first['statusText'], contains('ms ·'));
      expect(probed.first['statusText'], isNot(equals('未配置网络地址')));
    });
  });

  group('runParsePlaylists 保留线路 flag 标识', () {
    test('每集携带所属线路 sourceName', () {
      final parsed = DslExpressionAndExtractors.runParsePlaylists(
        const {'playFrom': '主线A\$\$\$备线B', 'playUrl': '第1集\$id1#第2集\$id2\$\$\$HD\$id3'},
        const {},
      );
      final pls = parsed['playlists'] as List;
      expect(pls[0]['episodes'][0]['flag'], '主线A');
      expect(pls[1]['episodes'][0]['flag'], '备线B');
    });
  });
}
