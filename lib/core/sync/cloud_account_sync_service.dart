import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import '../database/sync_timestamp_helper.dart';
import 'sync_models.dart';
import 'webdav_domain_merger.dart';
import 'webdav_domain_snapshot_builder.dart';
import 'webdav_domain_sync_models.dart';

typedef CloudAuthorizedRequestFn = Future<Response<dynamic>?> Function(
  String method,
  String path, {
  dynamic data,
});

/// 云端账号超轻漫游同步服务（严格仅同步：核心能力底座、收藏、偏好设置；不向云端上传历史记录/重型源/规则正文）
class CloudAccountSyncService {
  CloudAccountSyncService._();
  static final CloudAccountSyncService instance = CloudAccountSyncService._();

  static const String _prefNamespace = 'client_settings_v1';
  static const int _maxPushBatch = 150;

  bool _isSyncing = false;
  SyncResult? _lastResult;

  bool get isSyncing => _isSyncing;
  SyncResult? get lastResult => _lastResult;

  static String cursorKeyForUser(String userId) =>
      'cloud_sync_cursor_${userId.trim()}';
  static String hashesKeyForUser(String userId) =>
      'cloud_sync_hashes_${userId.trim()}';

  dynamic _unwrapData(dynamic raw) {
    if (raw is Map && raw.containsKey('data')) return raw['data'];
    return raw;
  }

  int _intOr(dynamic value, int fallback) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}'.trim()) ?? fallback;
  }

  /// 执行一次与当前登录账号绑定的双向轻量同步（严格隔离 userId 游标）
  Future<SyncResult> syncForCurrentUser({
    String? userIdOverride,
    bool? loggedInOverride,
    CloudAuthorizedRequestFn? requestOverride,
  }) async {
    final auth = CloudAuthService.instance;
    final loggedIn = loggedInOverride ??
        (auth.isLoggedIn && (auth.token?.isNotEmpty ?? false));
    final uid = (userIdOverride ?? auth.userId ?? '').trim();
    if (!loggedIn || uid.isEmpty) {
      return SyncResult(
          success: false, skipped: true, message: '未登录云端账号，跳过云端轻量漫游');
    }
    if (_isSyncing) {
      return SyncResult(success: true, skipped: true, message: '云端同步正在执行中');
    }
    _isSyncing = true;
    final req = requestOverride ??
        (method, path, {data}) =>
            auth.executeAuthorizedRequest(method, path, data: data);

    try {
      var pulledItems = 0;
      var pushedItems = 0;

      // 1. 拉取并合流用户偏好设置 (iam-service LWW)
      final prefGet = await req(
          'GET', '/api/v1/user/preferences?namespace=$_prefNamespace');
      final prefData = _unwrapData(prefGet?.data);
      if (prefData is Map && prefData['value'] != null) {
        try {
          final decoded = jsonDecode(prefData['value'].toString());
          if (decoded is Map) {
            await AppDatabase.instance.runWithoutChangeNotification(
              () => WebDavDomainMerger.applyPreferencesMap(
                  Map<String, dynamic>.from(decoded)),
            );
            pulledItems++;
          }
        } catch (_) {}
      }

      // 2. 按 userId 独立游标增量拉取核心能力底座与收藏
      var cursor = int.tryParse(
              await AppDatabase.instance.getVar(cursorKeyForUser(uid)) ??
                  '0') ??
          0;
      final incomingCaps = <Map<String, dynamic>>[];
      final incomingFavs = <Map<String, dynamic>>[];
      final deletedFavIds = <String>[];

      while (true) {
        final pullRes = await req(
            'GET', '/api/v1/media/sync/pull?cursor=$cursor&limit=200');
        final pullMap = _unwrapData(pullRes?.data);
        if (pullMap is! Map) break;
        final changes = pullMap['changes'];
        if (changes is List) {
          for (final item in changes) {
            if (item is! Map) continue;
            final entity = '${item['entity'] ?? ''}'.trim();
            final id = '${item['id'] ?? ''}'.trim();
            final deleted = item['deleted'] == true;
            final updatedAt = _intOr(item['updatedAt'], 0);
            final payload = item['payload'] is Map
                ? Map<String, dynamic>.from(item['payload'] as Map)
                : <String, dynamic>{};

            if (entity == 'capability_base' && !deleted && id.isNotEmpty) {
              incomingCaps.add({'key': id, ...payload});
            } else if (entity == 'media_favorite' ||
                entity == 'hiker_favorite') {
              if (deleted && id.isNotEmpty) {
                deletedFavIds.add(id);
              } else if (!deleted && id.isNotEmpty) {
                incomingFavs.add({
                  'id': id,
                  'rule_title': payload['ruleTitle'] ?? '',
                  'title': payload['title'] ?? '',
                  'detail_url':
                      payload['detailUrl'] ?? payload['videoUrl'] ?? '',
                  'pic_url': payload['picUrl'] ?? '',
                  'create_time': payload['createTime'] ?? updatedAt,
                  'updated_at': updatedAt,
                });
              }
            }
          }
        }
        final nextCursor = _intOr(pullMap['nextCursor'], cursor);
        if (nextCursor > cursor) cursor = nextCursor;
        if (pullMap['hasMore'] != true) break;
      }

      if (incomingCaps.isNotEmpty ||
          incomingFavs.isNotEmpty ||
          deletedFavIds.isNotEmpty) {
        await AppDatabase.instance.runWithoutChangeNotification(() async {
          if (incomingCaps.isNotEmpty) {
            await WebDavDomainMerger.mergeCapabilities(incomingCaps);
            pulledItems += incomingCaps.length;
          }
          if (deletedFavIds.isNotEmpty) {
            for (final favId in deletedFavIds) {
              await AppDatabase.instance.removeFavorite(favId);
            }
            pulledItems += deletedFavIds.length;
          }
          if (incomingFavs.isNotEmpty) {
            await AppDatabase.instance
                .importSnapshot({'favorites': incomingFavs});
            pulledItems += incomingFavs.length;
          }
        });
      }
      await AppDatabase.instance.runWithoutChangeNotification(
        () => AppDatabase.instance.putVar(cursorKeyForUser(uid), '$cursor'),
      );

      // 3. 仅增量推送变更的：偏好设置 + 核心能力底座 + 收藏（绝不推送历史、媒体源、资源包、规则正文）
      final prevHashesRaw =
          await AppDatabase.instance.getVar(hashesKeyForUser(uid));
      final prevHashes = <String, String>{};
      if (prevHashesRaw != null && prevHashesRaw.trim().isNotEmpty) {
        try {
          final dec = jsonDecode(prevHashesRaw);
          if (dec is Map) {
            dec.forEach((k, v) => prevHashes['$k'] = '$v');
          }
        } catch (_) {}
      }
      final nextHashes = <String, String>{...prevHashes};

      final localPref =
          await WebDavDomainSnapshotBuilder.exportPreferencesMap();
      final prefHash = WebDavDomainCodec.sha256Json(localPref);
      if (prefHash != prevHashes['__pref__']) {
        final prefRes = await req(
          'PUT',
          '/api/v1/user/preferences',
          data: {
            'namespace': _prefNamespace,
            'value': jsonEncode(localPref),
            'updatedAt':
                localPref['updatedAt'] ?? DateTime.now().millisecondsSinceEpoch,
          },
        );
        if (prefRes != null &&
            (prefRes.statusCode ?? 0) >= 200 &&
            (prefRes.statusCode ?? 0) < 300) {
          nextHashes['__pref__'] = prefHash;
          pushedItems++;
        }
      }

      final outgoingRecords = <Map<String, dynamic>>[];
      final now = DateTime.now().millisecondsSinceEpoch;

      final caps = await WebDavDomainSnapshotBuilder.exportCapabilitiesList();
      for (final cap in caps) {
        final key = '${cap['key'] ?? ''}'.trim();
        if (key.isEmpty) continue;
        final recKey = 'capability_base:$key';
        final hash = WebDavDomainCodec.sha256Json(cap);
        if (hash == prevHashes[recKey]) continue;
        outgoingRecords.add({
          'id': key,
          'entity': 'capability_base',
          'payload': cap,
          'updatedAt': _intOr(cap['registeredAtMs'], now),
          'deleted': false,
        });
        nextHashes[recKey] = hash;
      }

      final favs = await AppDatabase.instance.getAllFavorites();
      for (final f in favs) {
        final id = '${f['id'] ?? ''}'.trim();
        if (id.isEmpty) continue;
        final payload = {
          'id': id,
          'ruleTitle': '${f['rule_title'] ?? ''}',
          'title': '${f['title'] ?? ''}',
          'detailUrl': '${f['detail_url'] ?? ''}',
          'picUrl': '${f['pic_url'] ?? ''}',
          'createTime': _intOr(f['create_time'], now),
        };
        final recKey = 'media_favorite:$id';
        final hash = WebDavDomainCodec.sha256Json(payload);
        if (hash == prevHashes[recKey]) continue;
        outgoingRecords.add({
          'id': id,
          'entity': 'media_favorite',
          'payload': payload,
          'updatedAt': SyncTimestampHelper.maxTimestamp(
                      f, const ['updated_at', 'create_time']) >
                  0
              ? SyncTimestampHelper.maxTimestamp(
                  f, const ['updated_at', 'create_time'])
              : now,
          'deleted': false,
        });
        nextHashes[recKey] = hash;
      }

      // 收藏删除墓碑上行
      final tombstones = await AppDatabase.instance.exportAllTombstones();
      for (final t in tombstones) {
        if (t['table_name']?.toString() != 'hk_favorites') continue;
        final id = '${t['entity_id'] ?? ''}'.trim();
        if (id.isEmpty) continue;
        final recKey = 'media_favorite:$id';
        if (prevHashes[recKey] == 'DELETED') continue;
        outgoingRecords.add({
          'id': id,
          'entity': 'media_favorite',
          'payload': const <String, dynamic>{},
          'updatedAt': _intOr(t['deleted_at'], now),
          'deleted': true,
        });
        nextHashes[recKey] = 'DELETED';
      }

      for (var i = 0; i < outgoingRecords.length; i += _maxPushBatch) {
        final end = (i + _maxPushBatch < outgoingRecords.length)
            ? i + _maxPushBatch
            : outgoingRecords.length;
        final batch = outgoingRecords.sublist(i, end);
        final pushRes = await req('POST', '/api/v1/media/sync/push',
            data: {'records': batch});
        final pushMap = _unwrapData(pushRes?.data);
        if (pushMap is Map) {
          final seq = _intOr(pushMap['serverSeq'], 0);
          if (seq > cursor) cursor = seq;
        }
        pushedItems += batch.length;
      }

      await AppDatabase.instance.runWithoutChangeNotification(() async {
        await AppDatabase.instance.putVar(cursorKeyForUser(uid), '$cursor');
        await AppDatabase.instance
            .putVar(hashesKeyForUser(uid), jsonEncode(nextHashes));
      });

      final res = SyncResult(
        success: true,
        skipped: pulledItems == 0 && pushedItems == 0,
        favoriteCount: favs.length,
        message: pulledItems == 0 && pushedItems == 0
            ? '云端账号轻量状态已最新（核心能力 ${caps.length} / 收藏 ${favs.length}）'
            : '云端同步完成：合入 $pulledItems 项，上传 $pushedItems 项（核心能力 ${caps.length} / 收藏 ${favs.length}）',
      );
      _lastResult = res;
      return res;
    } catch (e) {
      debugPrint('[CloudAccountSyncService] sync error: $e');
      final res = SyncResult(success: false, message: '云端账号同步异常: $e');
      _lastResult = res;
      return res;
    } finally {
      _isSyncing = false;
    }
  }
}
