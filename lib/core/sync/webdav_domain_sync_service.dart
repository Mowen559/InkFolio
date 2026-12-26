import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../database/sync_timestamp_helper.dart';
import 'cloud_sync_doc_service.dart';
import 'sync_models.dart';
import 'webdav_domain_merger.dart';
import 'webdav_domain_snapshot_builder.dart';
import 'webdav_domain_sync_models.dart';
import 'webdav_domain_transfer_helper.dart';
import 'webdav_sync_service.dart';
import 'webdav_sync_state.dart';

/// WebDAV V2 分域文件树双向增量同步引擎（对标「我的听书 / Legado」按域分片清单模式）
///
/// 特点：
/// 1. 仅依赖标准 `GET` / `PUT` / `MKCOL` 与显式 `Content-Length`，摆脱脆弱的 `PROPFIND Depth: 1` 与 `ETag` 强锁；
/// 2. 通过 `sync_v2/manifest.json` 对比各域哈希，只拉取/上传真正改变的分域与单条规则；
/// 3. 媒体源、资源包、能力底座、收藏、历史与断点进度全部逐条三路无损合并，互不覆写。
class WebDavDomainSyncService {
  WebDavDomainSyncService._();
  static final WebDavDomainSyncService instance = WebDavDomainSyncService._();

  String _v2Url(WebDavConfig cfg, String relPath) =>
      WebDavSyncService.instance.resolveUrl(cfg.url, '${cfg.remoteDir}/${WebDavDomainCodec.baseSubDir}', relPath);

  Dio _dioFor(WebDavConfig cfg) {
    final authHeader = 'Basic ${base64Encode(utf8.encode('${cfg.username}:${cfg.password}'))}';
    final dio = Dio(
      BaseOptions(
        connectTimeout: WebDavSyncService.defaultConnectTimeout,
        receiveTimeout: WebDavSyncService.defaultTransferTimeout,
        sendTimeout: WebDavSyncService.defaultTransferTimeout,
        headers: {
          'Authorization': authHeader,
          'User-Agent': 'DeepCloud-Mobile-WebDAV/2.0',
          'Accept': '*/*',
        },
        validateStatus: (s) => s != null && s < 600,
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
    if (dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) =>
            WebDavSyncService.shouldAllowBadCertificate(host, allowSelfSigned: cfg.allowSelfSignedCert);
        return client;
      };
    }
    return dio;
  }

  Future<Response<dynamic>> _putBytes(Dio dio, String url, List<int> bytes, {String contentType = 'application/json; charset=utf-8'}) {
    final data = Uint8List.fromList(bytes);
    return dio.put(
      url,
      data: Stream<List<int>>.fromIterable([data]),
      options: Options(headers: {
        'Content-Type': contentType,
        'Content-Length': '${data.length}',
      }),
    );
  }

  Future<Map<String, dynamic>?> _getJson(Dio dio, String url) async {
    final res = await dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes));
    if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
      return WebDavDomainTransferHelper.decodeJsonBytes(res.data!);
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw StateError('HTTP_${res.statusCode}');
    }
    return null;
  }

  Future<void> _ensureV2Dirs(Dio dio, WebDavConfig cfg) async {
    for (final sub in ['', '/domains', '/domains/rules', '/snapshots']) {
      final dirUrl = WebDavSyncService.instance.resolveUrl(
        cfg.url,
        '${cfg.remoteDir}/${WebDavDomainCodec.baseSubDir}$sub',
      );
      final normalized = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';
      final res = await dio.request(normalized, options: Options(method: 'MKCOL'));
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw StateError('HTTP_${res.statusCode}');
      }
    }
  }

  Future<int> _putJson(Dio dio, WebDavConfig cfg, String relPath, Object payload, {bool compressGzip = false}) async {
    final bytes = compressGzip
        ? WebDavDomainTransferHelper.encodeGzipJson(payload)
        : utf8.encode(jsonEncode(payload));
    final contentType = compressGzip ? 'application/octet-stream' : 'application/json; charset=utf-8';
    final url = _v2Url(cfg, relPath);
    var res = await _putBytes(dio, url, bytes, contentType: contentType);
    if (res.statusCode == 404 || res.statusCode == 409) {
      await _ensureV2Dirs(dio, cfg);
      res = await _putBytes(dio, url, bytes, contentType: contentType);
    }
    if (res.statusCode != 200 && res.statusCode != 201 && res.statusCode != 204) {
      throw StateError('PUT $relPath failed (HTTP ${res.statusCode})');
    }
    return bytes.length;
  }

  /// 执行一次完整的 WebDAV V2 分域双向同步（支持首次从 V1 备份平滑迁移）
  Future<SyncResult> sync(WebDavConfig config, {bool migrateLegacyIfAbsent = true}) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _dioFor(config);
    final state = await WebDavSyncState.load();
    final normDir = WebDavSyncState.normalizeRemoteDir(config.remoteDir);

    try {
      final manifestRaw = await _getJson(dio, _v2Url(config, WebDavDomainCodec.manifestRelPath));
      if (manifestRaw == null && migrateLegacyIfAbsent && state.lastV2SyncedAt == 0) {
        // 远端尚无 V2 清单：若存在 V1 快照先平稳迁入合流
        await WebDavSyncService.instance.pullBackup(config, replayDeltas: true);
      } else if (manifestRaw == null && state.hasSyncedBefore && state.lastV2SyncedAt > 0 && state.remoteDir == normDir) {
        return SyncResult(
          success: false,
          cloudDeleted: true,
          message: 'WebDAV 远端目录 [$normDir] 下的同步清单已被删除，本地数据完整保留；请确认重新上传或重置状态',
        );
      }

      final remoteManifest = manifestRaw != null ? WebDavSyncManifestV2.fromJson(manifestRaw) : null;
      var pulledCount = 0;
      var pushedCount = 0;
      var bytesTransferred = 0;
      final mergedRuleHashes = <String, String>{...state.syncV2RuleHashes};
      Map<String, String>? remoteRuleHashes;

      await AppDatabase.instance.runWithoutChangeNotification(() async {
        if (remoteManifest != null) {
          // 1. 先应用远端墓碑，避免后续规则/源/收藏复活
          final tombMeta = remoteManifest.domains['tombstones'];
          if (tombMeta != null && tombMeta.hash != state.syncV2Hashes['tombstones']) {
            final tombData = await _getJson(dio, _v2Url(config, tombMeta.file));
            if (tombData != null && tombData['items'] is List) {
              await AppDatabase.instance.applySnapshotTombstones(tombData['items'] as List);
              pulledCount++;
            }
          }

          final domainErrors = <String>[];
          Future<void> pullDomain(String name, Future<void> Function(Map<String, dynamic>) applier) async {
            final meta = remoteManifest.domains[name];
            if (meta == null || meta.hash == state.syncV2Hashes[name]) return;
            try {
              final data = await _getJson(dio, _v2Url(config, meta.file));
              if (data != null) {
                await applier(data);
                pulledCount++;
              }
            } catch (e) {
              if (e is StateError && (e.message == 'HTTP_401' || e.message == 'HTTP_403')) rethrow;
              domainErrors.add(name);
              debugPrint('[WebDavDomainSyncService] domain $name pull skipped: $e');
            }
          }

          await pullDomain('preferences', WebDavDomainMerger.applyPreferencesMap);
          await pullDomain('sources', (d) => WebDavDomainMerger.mergeSources(d['items'] as List? ?? const []));
          await pullDomain('packs', (d) => WebDavDomainMerger.mergePacks(d['items'] as List? ?? const []));
          await pullDomain('capabilities', (d) => WebDavDomainMerger.mergeCapabilities(d['items'] as List? ?? const []));
          await pullDomain('play_progress', (d) => WebDavDomainMerger.mergePlayProgress(d['items'] as List? ?? const []));
          await pullDomain('storage_kv', (d) => WebDavDomainMerger.mergeStorageKv(d['items'] as List? ?? const []));
          await pullDomain('history', (d) => AppDatabase.instance.importSnapshot({'history': d['items'] ?? const []}));
          await pullDomain('favorites', (d) => AppDatabase.instance.importSnapshot({'favorites': d['items'] ?? const []}));

          // 按单条规则差量拉取（先比对本地较新时间戳与版本号，防止误将本地更新降级或标记错位哈希）
          final rulesIdxMeta = remoteManifest.domains['rules_index'];
          if (rulesIdxMeta != null && rulesIdxMeta.hash != state.syncV2Hashes['rules_index']) {
            final idxData = await _getJson(dio, _v2Url(config, rulesIdxMeta.file));
            final items = (idxData?['items'] as List? ?? const [])
                .whereType<Map>()
                .map((e) => WebDavRuleIndexItem.fromJson(Map<String, dynamic>.from(e)))
                .toList();
            remoteRuleHashes = {
              for (final item in items)
                if (item.id.isNotEmpty) item.id: item.hash,
            };
            final localRulesMeta = await AppDatabase.instance.runWithDb(
              (sqlite) => sqlite.query('hk_rules', columns: ['id', 'title', 'updated_at', 'create_time', 'version']),
            );
            final localById = <String, Map<String, Object?>>{
              for (final row in localRulesMeta)
                if ('${row['id'] ?? ''}'.isNotEmpty) '${row['id']}': row,
            };
            final localByTitle = <String, Map<String, Object?>>{
              for (final row in localRulesMeta)
                if ('${row['title'] ?? ''}'.isNotEmpty) '${row['title']}': row,
            };
            final changedRules = <Map<String, dynamic>>[];
            final rulesToPull = <WebDavRuleIndexItem>[];
            for (final item in items) {
              if (item.id.isEmpty || item.file.isEmpty) continue;
              if (item.hash == state.syncV2RuleHashes[item.id]) continue;
              final localRow = localById[item.id] ?? (item.title.isNotEmpty ? localByTitle[item.title] : null);
              if (localRow != null) {
                final localTs = SyncTimestampHelper.pickTimestamp(localRow, const ['updated_at', 'create_time']);
                if (SyncTimestampHelper.shouldRejectRemoteRule(
                  localUpdated: localTs,
                  remoteUpdated: item.updatedAt,
                )) {
                  continue;
                }
              }
              rulesToPull.add(item);
            }
            final conc = WebDavDomainTransferHelper.recommendedConcurrency(config.url);
            await WebDavDomainTransferHelper.runBounded<WebDavRuleIndexItem>(
              rulesToPull,
              concurrency: conc,
              task: (item) async {
                final ruleJson = await _getJson(dio, _v2Url(config, 'domains/${item.file}'));
                if (ruleJson != null) {
                  changedRules.add(ruleJson);
                  mergedRuleHashes[item.id] = item.hash;
                }
              },
            );
            if (changedRules.isNotEmpty) {
              await AppDatabase.instance.importSnapshot({'rules': changedRules});
              pulledCount += changedRules.length;
            }
          }
          if (domainErrors.isNotEmpty) {
            debugPrint('[WebDavDomainSyncService] isolated domain errors: ${domainErrors.join(",")}');
          }
        }
      });

      // 2. 重新导出合并后的本地分域状态，仅上传与远端存在差异的域及单条规则
      final localBundle = await WebDavDomainSnapshotBuilder.buildAll();
      final remoteIdxMatch = remoteManifest?.domains['rules_index']?.hash ==
          localBundle.manifest.domains['rules_index']?.hash;
      final conc = WebDavDomainTransferHelper.recommendedConcurrency(config.url);
      final rulesToPush = <WebDavRuleIndexItem>[];
      for (final item in localBundle.ruleIndexItems) {
        if (remoteIdxMatch) break;
        final syncedHash = remoteRuleHashes != null
            ? remoteRuleHashes![item.id]
            : state.syncV2RuleHashes[item.id];
        if (syncedHash == item.hash && remoteManifest != null) continue;
        if (localBundle.rulePayloadsById.containsKey(item.id)) {
          rulesToPush.add(item);
        }
      }
      await WebDavDomainTransferHelper.runBounded<WebDavRuleIndexItem>(
        rulesToPush,
        concurrency: conc,
        task: (item) async {
          final rulePayload = localBundle.rulePayloadsById[item.id]!;
          bytesTransferred += await _putJson(dio, config, 'domains/${item.file}', rulePayload, compressGzip: true);
          mergedRuleHashes[item.id] = item.hash;
          pushedCount++;
        },
      );

      for (final entry in localBundle.domainPayloads.entries) {
        final k = entry.key;
        final localMeta = localBundle.manifest.domains[k]!;
        final remoteMeta = remoteManifest?.domains[k];
        if (remoteMeta != null && remoteMeta.hash == localMeta.hash) continue;
        bytesTransferred += await _putJson(dio, config, localMeta.file, entry.value, compressGzip: true);
        pushedCount++;
      }

      var nextSnapshots = state.snapshotFiles;
      if (pushedCount > 0 || remoteManifest == null) {
        // 写入 manifest 前二次校验远端版本，防多端并发提交互相覆盖清单哈希
        if (remoteManifest != null) {
          final latestRaw = await _getJson(dio, _v2Url(config, WebDavDomainCodec.manifestRelPath));
          if (latestRaw != null) {
            final latestManifest = WebDavSyncManifestV2.fromJson(latestRaw);
            if (latestManifest.updatedAt != remoteManifest.updatedAt ||
                latestManifest.deviceId != remoteManifest.deviceId) {
              return SyncResult(
                success: false,
                message: '检测到另一台设备刚完成同步，已中止覆盖远端清单，请重试同步以合并最新变更',
              );
            }
          }
        }
        // Archive previous remote manifest into snapshots/ (latest 5) before committing the new manifest.
        if (remoteManifest != null && manifestRaw != null) {
          try {
            final snapPath = 'snapshots/manifest-${DateTime.now().millisecondsSinceEpoch}.json';
            await _putJson(dio, config, snapPath, manifestRaw);
            final prevSet = state.snapshotFiles;
            nextSnapshots = WebDavDomainTransferHelper.appendSnapshotEntry(prevSet, snapPath);
            final keepSet = nextSnapshots.toSet();
            for (final stale in prevSet.where((p) => !keepSet.contains(p))) {
              try {
                await dio.delete(_v2Url(config, stale));
              } catch (_) {}
            }
          } catch (_) {}
        }
        bytesTransferred += await _putJson(dio, config, WebDavDomainCodec.manifestRelPath, localBundle.manifest.toJson());
      }

      final nextHashes = localBundle.manifest.domains.map((k, v) => MapEntry(k, v.hash));
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await WebDavSyncState.save(
        state.copyWith(
          hasSyncedBefore: true,
          remoteDir: normDir,
          lastV2SyncedAt: nowMs,
          syncV2Hashes: nextHashes,
          syncV2RuleHashes: mergedRuleHashes,
          lastV2Stats: localBundle.stats,
          snapshotFiles: nextSnapshots,
          cloudDeletedDetectedAt: 0,
        ),
      );
      try {
        await CloudSyncDocService.instance.markOversizedWebDavBackedUp();
      } catch (_) {}

      final s = localBundle.stats;
      final kb = (bytesTransferred / 1024).toStringAsFixed(1);
      final msg = pushedCount == 0 && pulledCount == 0
          ? 'WebDAV 分域同步已对齐最新状态（源 ${s['sources']} / 收藏 ${s['favorites']} / 历史 ${s['history']}）'
          : 'WebDAV 分域同步完成（合入 $pulledCount 项，推送 $pushedCount 项，${kb}KB · 源 ${s['sources']} / 历史 ${s['history']} / 收藏 ${s['favorites']}）';
      return SyncResult(
        success: true,
        skipped: pushedCount == 0 && pulledCount == 0,
        message: msg,
        ruleCount: s['rules'] ?? 0,
        ruleSourceCount: s['sources'] ?? 0,
        historyCount: s['history'] ?? 0,
        favoriteCount: s['favorites'] ?? 0,
        bytesTransferred: bytesTransferred,
      );
    } on StateError catch (e) {
      if (e.message == 'HTTP_401') return SyncResult(success: false, message: 'WebDAV 认证失败：用户名或密码错误');
      if (e.message == 'HTTP_403') return SyncResult(success: false, message: 'WebDAV 拒绝写入 (HTTP 403)：请检查目录权限或网盘配额');
      return SyncResult(success: false, message: 'WebDAV 分域同步失败: ${e.message}');
    } catch (e) {
      debugPrint('[WebDavDomainSyncService] sync error: $e');
      return SyncResult(success: false, message: 'WebDAV 分域同步异常: $e');
    }
  }
}
