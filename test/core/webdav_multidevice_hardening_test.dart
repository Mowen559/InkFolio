import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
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
  });
}
