import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/core/sync/webdav_remote_probe_helper.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_service.dart';
import 'package:deepcloud_mobile/core/sync/webdav_sync_state.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Multi-device WebDAV sync hardening', () {
    test('selectPendingDeltaEntries tolerates >5min clock skew via appliedDeltaIds & compactedUntilTs', () {
      const entries = [
        (fileName: 'delta_devA_400000.json', timestamp: 400000, deviceId: 'devA'),
        (fileName: 'delta_devB_900000.json', timestamp: 900000, deviceId: 'devB'),
        (fileName: 'delta_devA_200000.json', timestamp: 200000, deviceId: 'devA'),
        (fileName: 'delta_devC_500000.json', timestamp: 500000, deviceId: 'devC'),
      ];

      final selected = WebDavRemoteProbeHelper.selectPendingDeltaEntries(
        entries: entries,
        myDeviceId: 'devB',
        appliedDeltaIds: {'delta_devC_500000.json'},
        compactedUntilTs: 350000,
      );

      expect(selected.map((e) => e.fileName).toList(), ['delta_devA_400000.json']);
    });

    test('WebDavSyncState persists compactedUntilTs, lastSnapshotEtag and 600-entry history cap', () {
      expect(WebDavSyncState.maxAppliedDeltaHistory, 600);
      const state = WebDavSyncState(
        hasSyncedBefore: true,
        compactedUntilTs: 1700000000000,
        lastSnapshotEtag: '"etag-v2"',
        appliedDeltaIds: ['delta_a_1.json'],
      );
      final roundTrip = WebDavSyncState.fromMap(state.toMap());
      expect(roundTrip.compactedUntilTs, 1700000000000);
      expect(roundTrip.lastSnapshotEtag, '"etag-v2"');
      expect(roundTrip.appliedDeltaIds, ['delta_a_1.json']);
    });

    test('pruneSupersededArtifacts deletes stale deltas and excess history backups', () async {
      final deletedPaths = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      server.listen((req) async {
        final path = req.uri.path;
        if (req.method == 'PROPFIND' && path.endsWith('/deepcloud/')) {
          req.response.statusCode = 207;
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/deepcloud/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
  <d:response><d:href>/deepcloud/deepcloud_backup_1.json</d:href><d:propstat><d:prop><d:getlastmodified>Mon, 01 Dec 2026 01:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
  <d:response><d:href>/deepcloud/deepcloud_backup_2.json</d:href><d:propstat><d:prop><d:getlastmodified>Mon, 01 Dec 2026 02:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
  <d:response><d:href>/deepcloud/deepcloud_backup_3.json</d:href><d:propstat><d:prop><d:getlastmodified>Mon, 01 Dec 2026 03:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
</d:multistatus>''');
        } else if (req.method == 'PROPFIND' && path.endsWith('/deepcloud/deltas/')) {
          req.response.statusCode = 207;
          req.response.write('''<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/deepcloud/deltas/delta_devA_100000.json</d:href></d:response>
  <d:response><d:href>/deepcloud/deltas/delta_devA_500000.json</d:href></d:response>
</d:multistatus>''');
        } else if (req.method == 'DELETE') {
          deletedPaths.add(path);
          req.response.statusCode = 204;
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final cfg = WebDavConfig(url: 'http://127.0.0.1:${server.port}', remoteDir: '/deepcloud');
      await WebDavRemoteProbeHelper.pruneSupersededArtifacts(
        Dio(BaseOptions(validateStatus: (_) => true)),
        cfg,
        300000,
        WebDavSyncService.instance.resolveUrl,
        keepHistoryBackups: 2,
      );

      expect(deletedPaths, contains('/deepcloud/deltas/delta_devA_100000.json'));
      expect(deletedPaths, isNot(contains('/deepcloud/deltas/delta_devA_500000.json')));
      expect(deletedPaths, contains('/deepcloud/deepcloud_backup_1.json'));
      expect(deletedPaths, isNot(contains('/deepcloud/deepcloud_backup_3.json')));
    });

    test('pushBackup sends If-Match ETag and surfaces HTTP 412 conflict safely', () async {
      final dbDir = await Directory.systemTemp.createTemp('dc_webdav_412_');
      final testDb = await databaseFactoryFfi.openDatabase(
        p.join(dbDir.path, 'hardening.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await testDb.close();
        await dbDir.delete(recursive: true);
      });
      await WebDavSyncState.save(const WebDavSyncState(
        hasSyncedBefore: true,
        remoteDir: '/deepcloud',
        lastSnapshotEtag: '"stale-etag"',
      ));

      String? capturedIfMatch;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
        } else if (req.method == 'PUT') {
          capturedIfMatch = req.headers.value('if-match');
          req.response.statusCode = 412;
        } else {
          req.response.statusCode = 200;
        }
        await req.response.close();
      });

      final res = await WebDavSyncService.instance.pushBackup(
        WebDavConfig(url: 'http://127.0.0.1:${server.port}', remoteDir: '/deepcloud'),
        createHistoryCopy: false,
        includeCompanionZip: false,
      );

      expect(capturedIfMatch, '"stale-etag"');
      expect(res.success, isFalse);
      expect(res.message, contains('412'));
    });

    test('pushBackup auto-merges and retries once when HTTP 412 resolves on retry', () async {
      final dbDir = await Directory.systemTemp.createTemp('dc_webdav_412_retry_');
      final testDb = await databaseFactoryFfi.openDatabase(
        p.join(dbDir.path, 'hardening_retry.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await testDb.close();
        await dbDir.delete(recursive: true);
      });
      await WebDavSyncState.save(const WebDavSyncState(
        hasSyncedBefore: true,
        remoteDir: '/deepcloud',
        lastSnapshotEtag: '"stale-etag"',
      ));

      var putCount = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.write('<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response><d:href>/deepcloud/deepcloud_sync_latest.json</d:href></d:response></d:multistatus>');
        } else if (req.method == 'GET' && req.uri.path.endsWith('deepcloud_sync_latest.json')) {
          req.response.statusCode = 200;
          req.response.write('{"exported_at":1700000000000,"rules":[{"id":"r1","title":"MergedRule","url":"https://example.com","find_rule":"js:setResult([])"}]}');
        } else if (req.method == 'PUT') {
          putCount++;
          if (putCount == 1) {
            req.response.statusCode = 412;
          } else {
            req.response.statusCode = 200;
            req.response.headers.set('etag', '"fresh-etag"');
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final res = await WebDavSyncService.instance.pushBackup(
        WebDavConfig(url: 'http://127.0.0.1:${server.port}', remoteDir: '/deepcloud'),
        createHistoryCopy: false,
        includeCompanionZip: false,
      );

      expect(putCount, 2);
      expect(res.success, isTrue);
      expect((await WebDavSyncState.load()).lastSnapshotEtag, '"fresh-etag"');
    });

    test('shouldAllowBadCertificate rejects public hosts by default and allows LAN/opt-in', () {
      expect(WebDavSyncService.shouldAllowBadCertificate('dav.jianguoyun.com'), isFalse);
      expect(WebDavSyncService.shouldAllowBadCertificate('cloud.example.com'), isFalse);
      expect(WebDavSyncService.shouldAllowBadCertificate('dav.jianguoyun.com', allowSelfSigned: true), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('127.0.0.1'), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('localhost'), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('192.168.1.25'), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('10.0.0.8'), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('172.16.5.4'), isTrue);
      expect(WebDavSyncService.shouldAllowBadCertificate('172.32.0.1'), isFalse);
      expect(WebDavSyncService.shouldAllowBadCertificate('nas.local'), isTrue);
    });

    test('SyncManager uses longer debounce for non-urgent updates and shortens on urgent', () {
      expect(SyncManager.instance.nonUrgentPushDebounce.inSeconds, 30);
      expect(SyncManager.instance.asyncPushDebounce.inSeconds, 3);
      const cfg = WebDavConfig(url: 'https://dav.jianguoyun.com/dav/', allowSelfSignedCert: true);
      expect(WebDavConfig.fromMap(cfg.toMap()).allowSelfSignedCert, isTrue);
      expect(const WebDavConfig().allowSelfSignedCert, isFalse);
    });
  });
}
