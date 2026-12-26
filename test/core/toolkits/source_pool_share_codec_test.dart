import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/rule_cloud_paste_resolver.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_pack_sync_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/source_pool_share_codec.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/presentation/toolkits/source_pool_export_dialog.dart';
import 'package:deepcloud_mobile/presentation/toolkits/source_pool_panel.dart';

class _FakePasteAdapter implements HttpClientAdapter {
  final int statusCode;
  final Object body;
  _FakePasteAdapter({required this.statusCode, required this.body});

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  tearDown(() {
    RuleCloudPasteResolver.testFetcher = null;
    RuleCloudPasteResolver.clearCacheForTest();
  });

  group('SourcePoolShareCodec (Channel A)', () {
    test('批量导出自动脱敏 secret / username / remoteUserId 并保留关联 pack', () {
      const pack = DslResourcePack(id: 'pack_1', kind: 'tvbox', title: '测试包', subscriptionUrl: 'https://example.invalid/tv.json');
      const entry = ToolkitResourceEntry(
        id: 'src_1',
        kind: 'emby',
        title: 'Emby 测试',
        baseUrl: 'https://emby.example.invalid',
        username: 'alice',
        secret: 'super-secret-token',
        remoteUserId: 'u-99',
        packId: 'pack_1',
      );
      final encoded = SourcePoolShareCodec.encodeSourcePoolJson(const [entry], packs: const [pack]);
      final map = jsonDecode(encoded) as Map<String, dynamic>;
      expect(map['type'], 'deepcloud-source-pool');
      expect((map['packs'] as List).length, 1);
      final item = (map['items'] as List).single as Map<String, dynamic>;
      expect(item['secret'], isEmpty);
      expect(item['username'], isEmpty);
      expect(item['remoteUserId'], isEmpty);

      final offline = SourcePoolShareCodec.buildOfflineCommand('测试集', encoded);
      expect(offline, contains(SourcePoolShareCodec.tokenMarker));
      final decoded = SourcePoolShareCodec.decodeSourceShareText(offline);
      expect(decoded.kind, 'source-pool');
      expect(decoded.packs.single.id, 'pack_1');
      expect(decoded.entries.single.id, 'src_1');
    });

    test('兼容既有 deepcloud-resource-pack 导出载荷解析', () {
      const pack = DslResourcePack(id: 'pack_legacy', kind: 'catvod', title: '旧包');
      const entry = ToolkitResourceEntry(id: 'cat_1', kind: 'tvbox_cat', title: '猫源', packId: 'pack_legacy');
      final raw = DslResourcePackSyncService.buildSharePayload(pack, const [entry]);
      final decoded = SourcePoolShareCodec.decodeSourceShareText(raw);
      expect(decoded.kind, 'resource-pack');
      expect(decoded.packs.single.id, 'pack_legacy');
      expect(decoded.entries.single.id, 'cat_1');
    });

    test('通道 A 上传成功生成两行短口令，失败自动降级离线口令', () async {
      final okDio = Dio()
        ..httpClientAdapter = _FakePasteAdapter(
          statusCode: 200,
          body: {'result_code': 'SUCCESS', 'data': {'path': 'abc123'}},
        );
      final okRes = await SourcePoolShareCodec.generateShortCommand(
        title: '影视合集',
        itemCount: 3,
        jsonPayload: '{"type":"deepcloud-source-pool","version":1,"packs":[],"items":[]}',
        customDio: okDio,
      );
      expect(okRes.isCloudShort, isTrue);
      expect(okRes.cloudToken, '云6oooole/xxxxxx/abc123');
      expect(okRes.command, contains('源集合：影视合集（3 条）'));

      final failDio = Dio()..httpClientAdapter = _FakePasteAdapter(statusCode: 500, body: {'result_code': 'ERROR'});
      final fbRes = await SourcePoolShareCodec.generateShortCommand(
        title: '影视合集',
        itemCount: 3,
        jsonPayload: '{"type":"deepcloud-source-pool","version":1,"packs":[],"items":[]}',
        customDio: failDio,
      );
      expect(fbRes.isCloudShort, isFalse);
      expect(fbRes.command, contains(SourcePoolShareCodec.tokenMarker));
    });

    test('回导 云6oooole 短口令时自动保留本机已有非空凭据', () async {
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      try {
        await DslResourceSourceStore.upsert(const ToolkitResourceEntry(
          id: 'src_keep',
          kind: 'emby',
          title: '原名',
          baseUrl: 'https://old.example.invalid',
          username: 'bob',
          secret: 'local-secret',
        ));
        final sharedJson = SourcePoolShareCodec.encodeSourcePoolJson(const [
          ToolkitResourceEntry(
            id: 'src_keep',
            kind: 'emby',
            title: '新名',
            baseUrl: 'https://new.example.invalid',
            username: 'redacted',
            secret: 'should-be-redacted',
          ),
        ]);
        final offline = SourcePoolShareCodec.buildOfflineCommand('分享包', sharedJson);
        RuleCloudPasteResolver.testFetcher = (_) async => (
              body: jsonEncode({'result_code': 'SUCCESS', 'data': offline}),
              statusCode: 200,
              error: null,
            );
        final res = await SourcePoolShareCodec.importFromText('云6oooole/xxxxxx/demo99');
        expect(res.ok, isTrue);
        expect(res.importedEntries, 1);
        final merged = await DslResourceSourceStore.findById('src_keep');
        expect(merged?.title, '新名');
        expect(merged?.secret, 'local-secret');
        expect(merged?.username, 'bob');
      } finally {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      }
    });

    testWidgets('SourcePoolPanel 显示批量导出按钮', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SourcePoolPanel(
            allEntries: const [
              ToolkitResourceEntry(id: 'e1', kind: 'tvbox_cms', title: '测试源', baseUrl: 'https://a.invalid'),
            ],
            allPacks: const [],
            probeNotes: const {},
            probing: false,
            onProbe: (_) async {},
            onChanged: () async {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('导出'), findsOneWidget);
    });

    test('tryImportPlazaSourceShare 对普通海阔规则返回 null，对源分享包分流回源管理', () async {
      RuleCloudPasteResolver.testFetcher = (_) async => (
            body: jsonEncode({'result_code': 'SUCCESS', 'data': '海阔视界规则分享，当前分享的是：小程序【测试】￥home_rule_v2￥base64://@测试@e30='}),
            statusCode: 200,
            error: null,
          );
      final skipped = await SourcePoolShareCodec.tryImportPlazaSourceShare('云6oooole/xxxxxx/normal1');
      expect(skipped, isNull);

      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      try {
        final sharedJson = SourcePoolShareCodec.encodeSourcePoolJson(const [
          ToolkitResourceEntry(id: 'plaza_src_1', kind: 'audio_api', title: '洛雪测试源', baseUrl: 'https://lx.example.invalid'),
        ]);
        final offline = SourcePoolShareCodec.buildOfflineCommand('洛雪源', sharedJson);
        RuleCloudPasteResolver.testFetcher = (_) async => (
              body: jsonEncode({'result_code': 'SUCCESS', 'data': offline}),
              statusCode: 200,
              error: null,
            );
        final handled = await SourcePoolShareCodec.tryImportPlazaSourceShare('云6oooole/xxxxxx/srcshare1');
        expect(handled, isNotNull);
        expect(handled!.ok, isTrue);
        expect(handled.importedEntries, 1);
        expect((await DslResourceSourceStore.findById('plaza_src_1'))?.title, '洛雪测试源');
      } finally {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      }
    });

    testWidgets('SourcePoolExportDialog 显示发布到社区广场选项', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SourcePoolExportDialog(
            title: '测试合集',
            itemCount: 2,
            jsonPayload: '{"type":"deepcloud-source-pool","version":1,"packs":[],"items":[]}',
            suggestedFileName: 'test.json',
            plazaCategory: 'audio',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('发布到社区广场'), findsOneWidget);
      expect(find.text('生成短口令（云6oooole）'), findsOneWidget);
    });

    test('全局 RuleCommandClassifier 识别 源集合 短口令与离线口令并展示专属徽章', () {
      const shortCode = '云6oooole/xxxxxx/pool1\n源集合：影视合集（3 条）';
      expect(RuleCommandClassifier.isRuleCommand(shortCode), isTrue);
      expect(RuleCommandClassifier.canLocallyResolveClipboardCommand(shortCode), isTrue);
      expect(RuleCommandClassifier.getRuleKindBadge(shortCode), '源集合');
      expect(RuleCommandClassifier.extractRuleTitlePreview(shortCode), '影视合集（3 条）');

      final offline = SourcePoolShareCodec.buildOfflineCommand('我的洛雪源', '{"type":"deepcloud-source-pool","version":1,"packs":[],"items":[]}');
      expect(RuleCommandClassifier.isRuleCommand(offline), isTrue);
      expect(RuleCommandClassifier.canLocallyResolveClipboardCommand(offline), isTrue);
      expect(RuleCommandClassifier.getRuleKindBadge(offline), '源集合');
      expect(RuleCommandClassifier.extractRuleTitlePreview(offline), '我的洛雪源');
    });

    test('RuleImportService.parseAndImport 自动分流 云6oooole 源分享包至公共源池', () async {
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      try {
        final sharedJson = SourcePoolShareCodec.encodeSourcePoolJson(const [
          ToolkitResourceEntry(id: 'global_src_1', kind: 'tvbox_cms', title: '全局分流源', baseUrl: 'https://g.example.invalid'),
        ]);
        final offline = SourcePoolShareCodec.buildOfflineCommand('全局源包', sharedJson);
        RuleCloudPasteResolver.testFetcher = (_) async => (
              body: jsonEncode({'result_code': 'SUCCESS', 'data': offline}),
              statusCode: 200,
              error: null,
            );
        final res = await RuleImportService.instance.parseAndImport('云6oooole/xxxxxx/global1\n源集合：全局源包（1 条）');
        expect(res.success, isTrue);
        expect((await DslResourceSourceStore.findById('global_src_1'))?.title, '全局分流源');
      } finally {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      }
    });
  });
}
