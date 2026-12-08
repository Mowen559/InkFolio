import 'dart:convert';
import 'dart:io';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/rule_authoring_dao.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_runtime.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

/// 真正的 Windows 原生执行器 + 内存库 + 本地 HTTP；不使用用户规则库。
class NativeAuthoringFixture {
  final Database db;
  final Directory directory;
  final HttpServer http;
  NativeAuthoringFixture(this.db, this.directory, this.http);
  String get origin => 'http://127.0.0.1:${http.port}';
  static Future<NativeAuthoringFixture> open() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final row = HikerRule(id: 'r', title: 'x', url: 'hiker://empty').toMap();
    final cols = row.keys
        .where((k) => !['create_time', 'updated_at', 'is_deleted'].contains(k))
        .map((k) => '"$k" TEXT${k == 'id' ? ' PRIMARY KEY' : ''}')
        .join(',');
    await db.execute('CREATE TABLE hk_rules ($cols,create_time INTEGER,updated_at INTEGER,is_deleted INTEGER)');
    await db.execute('CREATE TABLE hk_storage (storage_key TEXT PRIMARY KEY,storage_value TEXT,update_time INTEGER)');
    final dir = await Directory.systemTemp.createTemp('deepcloud-native-authoring-');
    EngineFileSystemBridge.setPersistentRootDirectory(dir.path);
    EngineFileSystemBridge.debugDesktopHomeOverride = dir.path;
    AppDatabase.instance.setDatabaseForTesting(db);
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'list': request.uri.path == '/list'
            ? [
                {'id': 'one', 'title': '原生执行成功', 'url': 'hiker://empty'}
              ]
            : []
      }));
      await request.response.close();
    });
    return NativeAuthoringFixture(db, dir, http);
  }

  AgentDataSource source() => AgentDataSource(
        loadRules: () async => (await db.query('hk_rules')).map(HikerRule.fromMap).toList(),
        loadHistory: ({int limit = 50}) async => [],
        loadFavorites: () async => [],
        executeHeadlessSearch: ({required rules, required keyword, required int limit}) async => [],
        ruleCommitRepository: RuleAuthoringDao(withDb: <T>(action) async => action(db), onRefresh: (_, __) async {}),
        queryAuthoringRuntime: AuthoringRuntime.probe,
        executeDraftRun: (
                {required rule,
                required entry,
                targetUrl,
                keyword = '',
                pagePath,
                int page = 1,
                Duration timeout = const Duration(seconds: 25)}) =>
            HikerRuleDraftRunner.runDraft(
                rule: rule,
                entry: entry,
                targetUrl: targetUrl,
                keyword: keyword,
                pagePath: pagePath,
                page: page,
                timeout: timeout,
                sandboxExecutor: _nativeHiker),
      );
  Future<List<RuleItem>> _nativeHiker(
      {required HikerRule rule,
      required HikerDraftEntry entry,
      required String currentUrl,
      required String codeToExecute,
      required int page,
      required String keyword,
      required Map<String, dynamic>? initialPageParams,
      required Duration timeout}) async {
    final engine =
        HikerIsolateRunner(rule: rule, timeout: timeout, poolable: false, ruleFilesDirectory: directory.path);
    try {
      await engine.initSandbox(
          currentUrl: currentUrl,
          page: page,
          keyword: keyword,
          input: currentUrl,
          myType: entry.name,
          initialPageParams: initialPageParams);
      return entry == HikerDraftEntry.home ? await engine.executeHome() : await engine.executeCode(codeToExecute);
    } finally {
      engine.dispose();
      await engine.closed;
    }
  }

  Future<void> close() async {
    await http.close(force: true);
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
    EngineFileSystemBridge.setPersistentRootDirectory(null);
    EngineFileSystemBridge.debugDesktopHomeOverride = null;
    final resolved = await directory.resolveSymbolicLinks();
    final root = await Directory.systemTemp.resolveSymbolicLinks();
    if (resolved.startsWith('$root${Platform.pathSeparator}deepcloud-native-authoring-')) {
      await Directory(resolved).delete(recursive: true);
    }
  }
}
