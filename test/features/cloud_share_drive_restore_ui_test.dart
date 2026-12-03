import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_service.dart';
import 'package:deepcloud_mobile/core/market/export/deepcloud_compact_backup_codec.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_drive_page.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_file_card.dart';

class _RestoreMockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _RestoreMockAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _okJson(Object? data) => ResponseBody.fromString(
      jsonEncode({'code': '200', 'message': 'success', 'data': data}),
      200,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );

String _jwtForTest() {
  String b64(Object obj) => base64Url.encode(utf8.encode(jsonEncode(obj))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({
        'sub': '10',
        'user_name': 'alice',
        'exp': DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      })}.sig';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('CloudShareDrivePage 分类筛选与点击「恢复本地」先拉取再弹窗确认覆盖本地', (tester) async {
    final backupPayload = jsonEncode({
      'format': 'deepcloud-compact-backup-v2',
      'rules': [
        {
          'title': '云端恢复影视',
          'url': 'https://vod.example.com',
          'find_rule': 'js:setResult([]);',
        },
      ],
    });
    final gzBase64 = base64Encode(gzip.encode(utf8.encode(backupPayload)));

    final dio = Dio();
    dio.httpClientAdapter = _RestoreMockAdapter((options) async {
      final path = options.uri.path;
      if (path.endsWith('/api/v1/user/webdav')) return _okJson(null);
      if (path.endsWith('/api/v1/market/cloud-shares/me')) {
        return _okJson({
          'usedBytes': 1024,
          'quotaBytes': 5242880,
          'remainingBytes': 5241856,
          'quotaEnabled': true,
          'files': [
            {
              'id': 11,
              'fileType': 'FULL_BACKUP',
              'title': '备份 2026-12-03',
              'summary': '规则 1 · 源 0',
              'initialShareCode': 'BKUP0001',
              'activeShareCode': 'BKUP0001',
              'shareUri': 'dccloud://BKUP0001',
              'passwordProtected': false,
              'expired': false,
              'rawSizeBytes': 1200,
              'billedSizeBytes': 320,
              'downloadCount': 0,
              'resetCount': 0,
            },
            {
              'id': 12,
              'fileType': 'NATIVE_RULE',
              'title': '单条规则示例',
              'initialShareCode': 'RULE0002',
              'activeShareCode': 'RULE0002',
              'shareUri': 'dccloud://RULE0002',
              'passwordProtected': false,
              'expired': false,
              'rawSizeBytes': 300,
              'billedSizeBytes': 220,
              'downloadCount': 0,
              'resetCount': 0,
            },
          ],
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/public/BKUP0001/meta')) {
        return _okJson({
          'fileType': 'FULL_BACKUP',
          'title': '备份 2026-12-03',
          'summary': '规则 1 · 源 0',
          'ownerUsername': 'alice',
          'shareCode': 'BKUP0001',
          'passwordProtected': false,
          'expired': false,
          'rawSizeBytes': 1200,
          'billedSizeBytes': 320,
          'downloadCount': 0,
        });
      }
      if (path.endsWith('/api/v1/market/cloud-shares/public/BKUP0001/pull')) {
        return _okJson({
          'fileId': 11,
          'fileType': 'FULL_BACKUP',
          'title': '备份 2026-12-03',
          'summary': '规则 1 · 源 0',
          'ownerUsername': 'alice',
          'shareCode': 'BKUP0001',
          'contentFormat': 'GZIP_BASE64',
          'contentBase64': gzBase64,
          'rawSizeBytes': 1200,
          'billedSizeBytes': 320,
          'downloadCount': 1,
        });
      }
      return _okJson(null);
    });

    final auth = CloudAuthService.instance;
    auth.dioForTesting = dio;
    late Database db;
    await tester.runAsync(() async {
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);
      await auth.applyLoginSession(
        token: _jwtForTest(),
        refresh: 'r',
        user: {'id': 10, 'username': 'alice'},
        fallbackUsername: 'alice',
      );
    });

    await tester.pumpWidget(const MaterialApp(home: CloudShareDrivePage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('全部 (2)'), findsOneWidget);
    expect(find.text('全量备份 (1)'), findsOneWidget);
    expect(find.text('单条规则 (1)'), findsOneWidget);
    expect(find.text('全量备份快照 (1)'), findsOneWidget);
    expect(find.text('单条分享规则 (1)'), findsOneWidget);

    await tester.ensureVisible(find.text('恢复本地'));
    await tester.tap(find.text('恢复本地'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();

    expect(find.text('已拉取云端全量备份，是否恢复并覆盖本地？'), findsOneWidget);
    await tester.tap(find.text('确认恢复覆盖本地'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();

    late List<HikerRule> restoredRules;
    await tester.runAsync(() async {
      restoredRules = await AppDatabase.instance.getAllRules();
      await auth.logout();
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });
    expect(restoredRules.map((r) => r.title), contains('云端恢复影视'));
  });

  testWidgets('CloudShareDriveFileList 大屏双列紧凑且主按钮不被拉满整行，窄屏单列无溢出', (tester) async {
    final items = [
      CloudShareFileEntry.fromJson({
        'id': 1,
        'fileType': 'NATIVE_RULE',
        'title': '影客',
        'initialShareCode': 'V8W93RGF',
        'activeShareCode': 'V8W93RGF',
        'shareUri': 'dccloud://V8W93RGF',
        'rawSizeBytes': 25800,
        'billedSizeBytes': 5400,
      }),
      CloudShareFileEntry.fromJson({
        'id': 2,
        'fileType': 'NATIVE_RULE',
        'title': '书签UI',
        'initialShareCode': 'R3KLTJ78',
        'activeShareCode': 'R3KLTJ78',
        'shareUri': 'dccloud://R3KLTJ78',
        'rawSizeBytes': 1760000,
        'billedSizeBytes': 496200,
      }),
    ];

    Widget buildHarness(double width) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: SizedBox(
                    width: width,
                    child: CloudShareDriveFileList(
                      allFiles: items,
                      filter: CloudDriveFileFilter.all,
                      onFilterChanged: (_) {},
                      busy: false,
                      onRestore: (_) {},
                      onCopy: (_) {},
                      onReplace: (_) {},
                      onSettings: (_) {},
                      onResetCode: (_) {},
                      onDelete: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    // 大屏模式：960px 内容区下双列并排，主按钮保持紧凑宽度
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpWidget(buildHarness(960));
    await tester.pumpAndSettle();

    final card1Rect = tester.getRect(find.widgetWithText(CloudShareFileCard, '影客'));
    final card2Rect = tester.getRect(find.widgetWithText(CloudShareFileCard, '书签UI'));
    expect(card1Rect.top, card2Rect.top);
    expect(card1Rect.left, lessThan(card2Rect.left));

    final importBtnRect = tester.getRect(find.text('导入本地').first);
    expect(importBtnRect.width, lessThan(180));

    // 窄屏模式：340px 下单列堆叠，无溢出
    await tester.binding.setSurfaceSize(const Size(364, 720));
    await tester.pumpWidget(buildHarness(340));
    await tester.pumpAndSettle();
    final narrow1 = tester.getRect(find.widgetWithText(CloudShareFileCard, '影客'));
    final narrow2 = tester.getRect(find.widgetWithText(CloudShareFileCard, '书签UI'));
    expect(narrow1.bottom, lessThan(narrow2.top));

    await tester.binding.setSurfaceSize(null);
  });

  test('hydrateDirectDownloadIfNeeded 自动拉取 DIRECT_URL 并防御空内容与异常前缀截断', () async {
    expect(
      CloudShareDriveService.formatError(const FormatException('Unexpected end of input')),
      'Unexpected end of input',
    );
    final emptyRestore = await DeepCloudCompactBackupCodec.restoreFromPull(
      contentFormat: 'BACKUP_JSON',
      contentText: '',
    );
    expect(emptyRestore.success, isFalse);
    expect(emptyRestore.message, contains('为空'));

    final rawPayload = utf8.encode(jsonEncode({'rules': [], 'histories': []}));
    final gzBytes = Uint8List.fromList(gzip.encode(rawPayload));
    final pulled = CloudSharePullResult.fromJson({
      'fileId': 10,
      'fileType': 'FULL_BACKUP',
      'title': '直链备份',
      'shareCode': '4L4J33VZ',
      'contentFormat': 'GZIP_BASE64',
      'deliveryMode': 'DIRECT_URL',
      'downloadUrl': 'https://example.invalid/presigned.gz',
      'compression': 'GZIP',
    });
    final hydrated = await CloudShareDriveService.hydrateDirectDownloadIfNeeded(
      pulled,
      downloader: (_) async => gzBytes,
    );
    expect(hydrated.contentFormat, 'GZIP_BASE64');
    expect(hydrated.contentBase64, base64Encode(gzBytes));
  });
}
