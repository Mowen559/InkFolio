import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'hiker_webdav_ingest_helper.dart';
import 'sync_manager.dart';
import 'sync_models.dart';
import 'webdav_remote_probe_helper.dart';
import 'webdav_restore_helper.dart';
import 'webdav_sync_state.dart';

/// 跨端 WebDAV 同步中枢 (对齐 PC 端 HikerWebDavSyncManager)
///
/// 具备能力：
/// 1. 智能 URL 解析与防重复拼接 (防止 /hiker/hiker 双重目录)
/// 2. 独立纯净 Dio 通信客户端 (隔离 Cookie 污染，放宽证书)
/// 3. 先探测后建木 (PROPFIND Depth:0 优先探测，适配坚果云/AList/NAS 目录权限)
/// 4. 显式 Content-Length 与 UTF-8 编码，防止坚果云等前置网关报 411 Length Required
/// 5. 双重拉取容错 (直接拉取 + PROPFIND Depth:1 目录备份清单智能自愈)
/// 6. 跨端快照结构自适应 (兼容直接快照与 PC 端 data 嵌套结构)
class WebDavSyncService {
  static final WebDavSyncService instance = WebDavSyncService._init();

  WebDavSyncService._init();

  String _getAuthHeader(String user, String pass) {
    final credentials = '$user:$pass';
    return 'Basic ${base64Encode(utf8.encode(credentials))}';
  }

  /// 智能拼接 WebDAV 完整请求 URL，并自动消除重复目录片段与非法斜杠
  String resolveUrl(String baseUrl, String remoteDir, [String? file]) {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }

    var dir = remoteDir.trim();
    while (dir.endsWith('/')) {
      dir = dir.substring(0, dir.length - 1);
    }
    if (dir.isNotEmpty && !dir.startsWith('/')) {
      dir = '/$dir';
    }

    // 防重叠目录：若 baseUrl 自身路径已以 remoteDir 结尾，则避免重复拼接 (如 .../dav/hiker + /hiker)
    try {
      final uri = Uri.parse(base);
      final path = uri.path.replaceAll(RegExp(r'/+$'), '');
      final dirNorm = dir.replaceAll(RegExp(r'/+$'), '');
      if (dirNorm.isNotEmpty && (path.endsWith(dirNorm) || path == dirNorm)) {
        dir = '';
      }
    } catch (_) {}

    var full = '$base$dir';
    if (file != null && file.isNotEmpty) {
      if (!full.endsWith('/')) full = '$full/';
      full = '$full$file';
    }
    return full;
  }

  static const Duration defaultConnectTimeout = Duration(seconds: 20);
  static const Duration defaultTransferTimeout = Duration(seconds: 120);

  static bool shouldAllowBadCertificate(String host, {bool allowSelfSigned = false}) {
    if (allowSelfSigned) return true;
    final h = host.trim().toLowerCase();
    if (h == 'localhost' || h == '127.0.0.1' || h == '::1' || h.endsWith('.local')) return true;
    if (h.startsWith('10.') || h.startsWith('192.168.')) return true;
    final m172 = RegExp(r'^172\.(\d+)\.').firstMatch(h);
    if (m172 != null) {
      final second = int.tryParse(m172.group(1) ?? '') ?? -1;
      if (second >= 16 && second <= 31) return true;
    }
    return false;
  }

  /// 构造独立专用的 WebDAV Dio 客户端（连接超时与大文件收发超时解耦，适配坚果云限速通道）
  Dio _createDio(
    WebDavConfig config, {
    Duration connectTimeout = defaultConnectTimeout,
    Duration transferTimeout = defaultTransferTimeout,
  }) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: connectTimeout,
        receiveTimeout: transferTimeout,
        sendTimeout: transferTimeout,
        headers: {
          'Authorization': _getAuthHeader(config.username, config.password),
          'User-Agent': 'DeepCloud-Mobile-WebDAV/1.0',
          'Accept': '*/*',
        },
        validateStatus: (_) => true,
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
    if (dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) =>
            shouldAllowBadCertificate(host, allowSelfSigned: config.allowSelfSignedCert);
        return client;
      };
    }
    return dio;
  }

  Future<Response<dynamic>> _putBytes(Dio dio, String url, List<int> bytes, String contentType, {String? ifMatchEtag}) {
    final data = Uint8List.fromList(bytes);
    const chunkSize = 64 * 1024;
    final stream = Stream<List<int>>.fromIterable(() sync* {
      for (var offset = 0; offset < data.length; offset += chunkSize) {
        yield data.sublist(offset, (offset + chunkSize < data.length) ? offset + chunkSize : data.length);
      }
    }());
    return dio.put(
      url,
      data: stream,
      options: Options(headers: {
        'Content-Type': contentType,
        'Content-Length': '${data.length}',
        if (ifMatchEtag != null && ifMatchEtag.trim().isNotEmpty) 'If-Match': ifMatchEtag.trim(),
      }),
    );
  }

  Future<Response<dynamic>> _putJsonBytes(Dio dio, String url, List<int> bytes, {String? ifMatchEtag}) =>
      _putBytes(dio, url, bytes, 'application/json; charset=utf-8', ifMatchEtag: ifMatchEtag);

  Future<Response<dynamic>> _putBinaryBytes(Dio dio, String url, List<int> bytes) =>
      _putBytes(dio, url, bytes, 'application/octet-stream');

  String _formatTransferError(Object e, {int? byteLength}) {
    if (e is DioException) {
      final sizeHint = byteLength != null ? '（数据包约 ${(byteLength / 1024).toStringAsFixed(0)}KB）' : '';
      if (e.type == DioExceptionType.sendTimeout) {
        return '上传超时$sizeHint：请检查网络上行速度或坚果云是否触发限流';
      }
      if (e.type == DioExceptionType.receiveTimeout) {
        return '服务端响应超时$sizeHint：请稍后重试';
      }
      if (e.type == DioExceptionType.connectionTimeout) {
        return '连接 WebDAV 服务器超时，请检查服务器地址与网络状态';
      }
    }
    return e.toString();
  }

  /// 递归探测并确保远端目录存在 (委托 WebDavRemoteProbeHelper)
  Future<void> _ensureRemoteDir(Dio dio, WebDavConfig config) =>
      WebDavRemoteProbeHelper.ensureRemoteDir(dio, config, resolveUrl);

  /// 测试 WebDAV 连接 (保留原 bool 签名以便向后兼容)
  Future<bool> testConnection(WebDavConfig config) async {
    final res = await testConnectionDetailed(config);
    return res.success;
  }

  /// 详细测试 WebDAV 连通性、凭据有效性与目录写入权限
  Future<WebDavConnectionResult> testConnectionDetailed(WebDavConfig config) async {
    if (config.url.trim().isEmpty) {
      return const WebDavConnectionResult(
        success: false,
        message: 'WebDAV 服务器地址不能为空',
      );
    }

    final stopwatch = Stopwatch()..start();
    final dio = _createDio(
      config,
      connectTimeout: const Duration(seconds: 12),
      transferTimeout: const Duration(seconds: 15),
    );

    try {
      // 1. 探测 WebDAV 根路径连通性与认证
      final rootUrl = config.url.trim();
      var rootRes = await dio.request(
        rootUrl,
        options: Options(
          method: 'PROPFIND',
          headers: {'Depth': '0'},
        ),
      );

      // 部分服务器在根目录不支持 PROPFIND 时回退 GET
      if (rootRes.statusCode != 200 && rootRes.statusCode != 207 && rootRes.statusCode != 401 && rootRes.statusCode != 403) {
        final getRes = await dio.get(rootUrl);
        if (getRes.statusCode == 200 || getRes.statusCode == 401 || getRes.statusCode == 403) {
          rootRes = getRes;
        }
      }

      if (rootRes.statusCode == 401) {
        return const WebDavConnectionResult(
          success: false,
          statusCode: 401,
          message: 'WebDAV 认证失败：用户名或应用密码错误（坚果云请使用专门的第三方应用密码）',
        );
      }

      if (rootRes.statusCode == 403) {
        return const WebDavConnectionResult(
          success: false,
          statusCode: 403,
          message: 'WebDAV 拒绝访问 (HTTP 403)：请检查账号权限或坚果云流量配额',
        );
      }

      final isRootOk = rootRes.statusCode == 200 || rootRes.statusCode == 207;
      if (!isRootOk) {
        return WebDavConnectionResult(success: false, statusCode: rootRes.statusCode, message: 'WebDAV 响应异常 (HTTP ${rootRes.statusCode})，请确认输入的是有效的 WebDAV 服务地址');
      }

      // 2. 深度探测远端存储目录 (remoteDir)
      final dirUrl = resolveUrl(config.url, config.remoteDir);
      final testDirUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';
      final dirRes = await dio.request(testDirUrl, options: Options(method: 'PROPFIND', headers: {'Depth': '0'}));

      stopwatch.stop();
      final latency = stopwatch.elapsedMilliseconds;

      if (dirRes.statusCode == 200 || dirRes.statusCode == 207) {
        return WebDavConnectionResult(success: true, statusCode: dirRes.statusCode, latencyMs: latency, dirExists: true, message: 'WebDAV 连接成功！远端存储目录【${config.remoteDir}】已就绪 (耗时: ${latency}ms)');
      }

      // 目标目录不存在 (404)，尝试自动创建
      if (dirRes.statusCode == 404) {
        final mkRes = await dio.request(testDirUrl, options: Options(method: 'MKCOL'));
        if (mkRes.statusCode == 201 || mkRes.statusCode == 405) {
          return WebDavConnectionResult(success: true, statusCode: mkRes.statusCode, latencyMs: latency, dirExists: true, message: 'WebDAV 连接成功！已自动为您创建远端目录【${config.remoteDir}】');
        }
        if (mkRes.statusCode == 403) {
          return WebDavConnectionResult(success: false, statusCode: 403, latencyMs: latency, dirExists: false, message: 'WebDAV 凭证正确，但存储目录【${config.remoteDir}】不存在且服务端禁止自动创建。请登录坚果云/网盘网页端手动创建该文件夹后再同步！');
        }
      }

      return WebDavConnectionResult(success: true, statusCode: rootRes.statusCode, latencyMs: latency, dirExists: false, message: 'WebDAV 连接成功 (耗时: ${latency}ms)');
    } catch (e) {
      return WebDavConnectionResult(success: false, message: '无法连接到 WebDAV 服务器: $e');
    }
  }

  /// 上传全量快照至 WebDAV（遇 HTTP 412 乐观锁冲突时自动拉取合并并重试一次）
  Future<SyncResult> pushBackup(
    WebDavConfig config, {
    bool createHistoryCopy = true,
    bool includeCompanionZip = true,
    bool retryOnConflict = true,
  }) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      try {
        await _ensureRemoteDir(dio, config);
      } catch (dirError) {
        return SyncResult(
          success: false,
          message: dirError.toString().replaceFirst('Exception: ', ''),
        );
      }

      final snapshot = await AppDatabase.instance.exportSnapshot();
      final bytes = utf8.encode(jsonEncode(snapshot));

      final prevState = await WebDavSyncState.load();
      final targetUrl = resolveUrl(config.url, config.remoteDir, 'deepcloud_sync_latest.json');
      final response = await _putJsonBytes(dio, targetUrl, bytes, ifMatchEtag: prevState.lastSnapshotEtag);
      if (response.statusCode == 412) {
        if (retryOnConflict) {
          final merged = await pullBackup(config, replayDeltas: true);
          if (merged.success) {
            return await pushBackup(
              config,
              createHistoryCopy: createHistoryCopy,
              includeCompanionZip: includeCompanionZip,
              retryOnConflict: false,
            );
          }
        }
        return SyncResult(success: false, message: '远端快照已被其他设备更新 (HTTP 412)，请先拉取合并后再上传');
      }
      final success = response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204;

      if (success) {
        final now = DateTime.now();
        final exportedAt = (snapshot['exported_at'] as num?)?.toInt() ?? now.millisecondsSinceEpoch;
        final newEtag = response.headers.value('etag')?.trim() ?? prevState.lastSnapshotEtag;
        if (createHistoryCopy) {
          String pad(int n) => n.toString().padLeft(2, '0');
          final tsName = 'deepcloud_backup_${now.year}${pad(now.month)}${pad(now.day)}_${pad(now.hour)}${pad(now.minute)}${pad(now.second)}.json';
          final historyUrl = resolveUrl(config.url, config.remoteDir, tsName);
          unawaited(_putJsonBytes(dio, historyUrl, bytes).catchError((_) => response));
        }
        if (includeCompanionZip) {
          await HikerWebDavIngestHelper.pushFullDcBackupCompanion(dio, config, _putBinaryBytes, resolveUrl);
        }

        final normDir = WebDavSyncState.normalizeRemoteDir(config.remoteDir);
        await WebDavSyncState.savePushCursor(exportedAt);
        await WebDavSyncState.save(prevState.copyWith(
          hasSyncedBefore: true,
          remoteDir: normDir,
          hadSnapshotFile: true,
          lastSnapshotAt: exportedAt,
          compactedUntilTs: exportedAt,
          lastSnapshotEtag: newEtag,
          lastFullCompactionAt: now.millisecondsSinceEpoch,
          cloudDeletedDetectedAt: 0,
        ));
        unawaited(WebDavRemoteProbeHelper.pruneSupersededArtifacts(dio, config, exportedAt, resolveUrl));

        final kb = (bytes.length / 1024).toStringAsFixed(0);
        return SyncResult(
          success: true,
          message: '全量快照已推送到 WebDAV（${kb}KB，规则 ${(snapshot['rules'] as List?)?.length ?? 0} 条）',
          ruleCount: (snapshot['rules'] as List?)?.length ?? 0,
          historyCount: (snapshot['history'] as List?)?.length ?? 0,
          favoriteCount: (snapshot['favorites'] as List?)?.length ?? 0,
          bytesTransferred: bytes.length,
        );
      }

      if (response.statusCode == 401) return SyncResult(success: false, message: 'WebDAV 认证失败：用户名或密码错误');
      if (response.statusCode == 403) return SyncResult(success: false, message: '上传被拒绝 (HTTP 403)：坚果云当月上传流量可能已用尽，或该目录无写入权限');
      if (response.statusCode == 404) return SyncResult(success: false, message: '上传失败 (HTTP 404)：目标存储目录不存在。如使用坚果云，请先在坚果云网页端手动创建【${config.remoteDir}】文件夹！');
      return SyncResult(success: false, message: 'WebDAV 响应状态异常 (HTTP ${response.statusCode})');
    } catch (e) {
      return SyncResult(success: false, message: '上传备份失败: ${_formatTransferError(e)}');
    }
  }

  /// 从 WebDAV 拉取最新快照并合流至本地数据库（支持云端删除告警 + 增量补丁重放）
  Future<SyncResult> pullBackup(WebDavConfig config, {bool replayDeltas = true}) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);
    final state = await WebDavSyncState.load();
    final normDir = WebDavSyncState.normalizeRemoteDir(config.remoteDir);

    // 若此前已在配置目录成功同步过，先校验该目录与备份是否被服务端删除，避免误回退到无关目录或静默吞掉删除状态
    if (state.hasSyncedBefore && state.remoteDir == normDir) {
      final presence = await WebDavRemoteProbeHelper.inspectDirectory(dio, config, config.remoteDir, resolveUrl);
      if (WebDavRemoteProbeHelper.detectCloudDeleted(state: state, normalizedTargetDir: normDir, presence: presence)) {
        await WebDavSyncState.save(state.copyWith(cloudDeletedDetectedAt: DateTime.now().millisecondsSinceEpoch));
        return WebDavRemoteProbeHelper.buildCloudDeletedResult(normDir);
      }
      if (presence.backupFiles.isEmpty && presence.deltaEntries.isNotEmpty) {
        return await pullDelta(config, skipSnapshotFallback: true);
      }
    }

    final candidateDirs = <String>[
      if (config.remoteDir.trim().isNotEmpty) config.remoteDir.trim(),
      '/deepcloud',
      '/hiker',
      '/DeepCloud_Backups',
    ];
    final visited = <String>{};

    SyncResult? lastResult;
    for (final testDir in candidateDirs) {
      if (!visited.add(testDir)) continue;
      try {
        final res = await _pullFromDirectory(dio, config, testDir, replayDeltas: replayDeltas);
        if (res.success) {
          if (testDir != config.remoteDir) {
            unawaited(SyncManager.instance.saveWebDavConfig(config.copyWith(remoteDir: testDir), syncToCloud: false));
          }
          final freshState = await WebDavSyncState.load();
          final now = DateTime.now().millisecondsSinceEpoch;
          await WebDavSyncState.save(freshState.copyWith(
            hasSyncedBefore: true,
            remoteDir: WebDavSyncState.normalizeRemoteDir(testDir),
            hadSnapshotFile: true,
            lastSnapshotAt: freshState.lastSnapshotAt > 0 ? freshState.lastSnapshotAt : now,
            cloudDeletedDetectedAt: 0,
          ));
          return res;
        }
        lastResult = res;
      } catch (e) {
        lastResult = SyncResult(success: false, message: '从目录【$testDir】拉取失败: $e');
      }
    }

    return lastResult ?? SyncResult(success: false, message: '远端存储中未检索到任何可用备份文件');
  }

  /// 从特定远端目录尝试提取并恢复最新备份，并在恢复后重放增量补丁确保删改不丢失
  Future<SyncResult> _pullFromDirectory(Dio dio, WebDavConfig config, String targetDir, {bool replayDeltas = true}) async {
    try {
      SyncResult? result;
      int snapshotExportedAt = 0;
      final dcUrl = resolveUrl(config.url, targetDir, 'deepcloud_sync_latest.dcbackup');
      final dcRes = await dio.get<List<int>>(dcUrl, options: Options(responseType: ResponseType.bytes));
      if (dcRes.statusCode == 200 && dcRes.data != null && dcRes.data!.isNotEmpty) {
        result = await WebDavRestoreHelper.restoreFromZipBytes(dcRes.data!, 'deepcloud_sync_latest.dcbackup');
      } else {
        final targetUrl = resolveUrl(config.url, targetDir, 'deepcloud_sync_latest.json');
        final response = await dio.get<String>(targetUrl, options: Options(responseType: ResponseType.plain));
        if (response.statusCode == 200 && response.data != null && response.data!.isNotEmpty) {
          final parsed = HikerWebDavIngestHelper.normalizeIncomingSnapshot(jsonDecode(response.data!));
          if (parsed == null) return SyncResult(success: false, message: '快照数据格式不合法');
          snapshotExportedAt = (parsed['exported_at'] as num?)?.toInt() ?? 0;
          result = await _applySnapshotMap(parsed);
        } else if (response.statusCode == 401 || dcRes.statusCode == 401) {
          return SyncResult(success: false, message: 'WebDAV 认证失败：用户名或密码错误');
        } else {
          result = await _pullFromDirectoryListing(dio, config, targetDir);
        }
      }
      if (result.success && replayDeltas) {
        await pullDelta(
          config.copyWith(remoteDir: targetDir),
          sinceTimestamp: snapshotExportedAt > 0 ? (snapshotExportedAt - 60000).clamp(0, snapshotExportedAt) : 0,
          skipSnapshotFallback: true,
        );
      }
      return result;
    } catch (e) {
      return SyncResult(success: false, message: '探测目录【$targetDir】异常: $e');
    }
  }

  /// 扫描远端目录，寻找最新的可用备份文件下载并还原
  Future<SyncResult> _pullFromDirectoryListing(Dio dio, WebDavConfig config, String targetDir) async {
    final dirUrl = resolveUrl(config.url, targetDir);
    final testDirUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';

    final listRes = await dio.request(
      testDirUrl,
      options: Options(
        method: 'PROPFIND',
        headers: {'Depth': '1'},
      ),
    );

    if (listRes.statusCode == 404) {
      return SyncResult(
        success: false,
        message: '远端存储目录【$targetDir】不存在。',
      );
    }

    if (listRes.statusCode != 200 && listRes.statusCode != 207) {
      return SyncResult(
        success: false,
        message: '获取远端备份列表失败 (HTTP ${listRes.statusCode})',
      );
    }

    final xml = listRes.data?.toString() ?? '';
    final backupFiles = WebDavRestoreHelper.parsePropfindXml(xml, dirUrl);

    if (backupFiles.isEmpty) {
      return SyncResult(
        success: false,
        message: '远端目录【$targetDir】中暂无任何备份文件',
      );
    }

    final latestFile = backupFiles.first;
    debugPrint('[WebDavSyncService] 扫描到目录【$targetDir】最新备份文件: ${latestFile.fileName}');

    final downloadUrl = resolveUrl(config.url, targetDir, latestFile.fileName);

    final lowerFileName = latestFile.fileName.toLowerCase();
    if (lowerFileName.endsWith('.zip') || lowerFileName.endsWith('.dcbackup')) {
      final dlRes = await dio.get<List<int>>(downloadUrl, options: Options(responseType: ResponseType.bytes));
      if (dlRes.statusCode == 200 && dlRes.data != null && dlRes.data!.isNotEmpty) {
        return await WebDavRestoreHelper.restoreFromZipBytes(dlRes.data!, latestFile.fileName);
      }
    } else if (lowerFileName.endsWith('.gz')) {
      final dlRes = await dio.get<List<int>>(downloadUrl, options: Options(responseType: ResponseType.bytes));
      if (dlRes.statusCode == 200 && dlRes.data != null && dlRes.data!.isNotEmpty) {
        final decodedMap = HikerWebDavIngestHelper.decodeElectronGzOrJsonBytes(dlRes.data!);
        if (decodedMap != null) return await _applySnapshotMap(decodedMap);
      }
    } else {
      final dlRes = await dio.get<String>(downloadUrl, options: Options(responseType: ResponseType.plain));
      if (dlRes.statusCode == 200 && dlRes.data != null && dlRes.data!.isNotEmpty) {
        return await _applySnapshot(dlRes.data!);
      }
    }

    return SyncResult(
      success: false,
      message: '下载备份文件【${latestFile.fileName}】失败',
    );
  }


  /// 解析并合流应用备份快照到 SQLite（支持 Electron 嵌套超集与沙箱资产还原）
  Future<SyncResult> _applySnapshot(String rawJson) async {
    final snapshot = HikerWebDavIngestHelper.normalizeIncomingSnapshot(jsonDecode(rawJson));
    if (snapshot == null) return SyncResult(success: false, message: '快照数据格式不合法');
    return await _applySnapshotMap(snapshot);
  }

  Future<SyncResult> _applySnapshotMap(Map<String, dynamic> snapshot) async {
    final ruleCount = (snapshot['rules'] as List?)?.length ?? 0;
    final ruleSourceCount = ((snapshot['rule_sources'] ?? snapshot['ruleSources']) as List?)?.length ?? 0;
    final historyCount = (snapshot['history'] as List?)?.length ?? 0;
    final favoriteCount = (snapshot['favorites'] as List?)?.length ?? 0;
    final storageCount = (snapshot['storage'] as List?)?.length ?? 0;
    final tombstoneCount = (snapshot['tombstones'] as List?)?.length ?? 0;
    if (ruleCount == 0 && ruleSourceCount == 0 && historyCount == 0 && favoriteCount == 0 && storageCount == 0 && tombstoneCount == 0) {
      return SyncResult(success: false, message: '快照中未包含有效业务数据');
    }
    await AppDatabase.instance.runWithoutChangeNotification(() async {
      await HikerWebDavIngestHelper.restoreSupplementalAssets(snapshot);
      await AppDatabase.instance.importSnapshot(snapshot);
    });
    debugPrint('[WebDavSyncService] WebDAV 快照恢复成功: 规则 $ruleCount 条, 仓库 $ruleSourceCount 个, 历史 $historyCount 条, 收藏 $favoriteCount 条');
    return SyncResult(
      success: true,
      message: '已成功从 WebDAV 同步合流',
      ruleCount: ruleCount, ruleSourceCount: ruleSourceCount, historyCount: historyCount, favoriteCount: favoriteCount,
    );
  }

  /// 单向检查并迁入原海阔世界 `/hiker/*.zip` 备份
  Future<SyncResult?> ingestOriginalHikerFromWebDav(WebDavConfig config, {bool force = false}) async {
    if (config.url.trim().isEmpty) return null;
    return await HikerWebDavIngestHelper.ingestOriginalHikerFromWebDav(_createDio(config), config, resolveUrl, force: force);
  }

  /// 推送轻量增量变更集至 WebDAV (/deepcloud/deltas/delta_<device>_<timestamp>.json)
  Future<SyncResult> pushDelta(
    WebDavConfig config, {
    int? sinceTimestamp,
    bool? compactSnapshot,
  }) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      try {
        await _ensureRemoteDir(dio, config);
      } catch (dirError) {
        return SyncResult(success: false, message: dirError.toString().replaceFirst('Exception: ', ''));
      }

      final deltasDirUrl = resolveUrl(config.url, '${config.remoteDir}/deltas');
      try {
        final probe = await dio.request(
          deltasDirUrl.endsWith('/') ? deltasDirUrl : '$deltasDirUrl/',
          options: Options(method: 'PROPFIND', headers: {'Depth': '0'}),
        );
        if (probe.statusCode != 200 && probe.statusCode != 207) {
          await dio.request(deltasDirUrl, options: Options(method: 'MKCOL'));
        }
      } catch (_) {}

      final lastPushTime = sinceTimestamp ?? await WebDavSyncState.getPushCursor();
      final delta = await AppDatabase.instance.exportDelta(sinceTimestamp: lastPushTime);
      if (delta.isEmpty) {
        return SyncResult(success: true, skipped: true, message: '本地暂无新增或修改的数据变更，无需上传');
      }

      final deltaFileName = 'delta_${delta.deviceId}_${delta.timestamp}.json';
      final deltaUrl = resolveUrl(config.url, '${config.remoteDir}/deltas', deltaFileName);
      final jsonBytes = utf8.encode(jsonEncode(delta.toMap()));
      final response = await _putJsonBytes(dio, deltaUrl, jsonBytes);

      final isSuccess = response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204;
      if (!isSuccess) {
        return SyncResult(success: false, message: '增量补丁上传异常 (HTTP ${response.statusCode})');
      }

      await WebDavSyncState.savePushCursor(delta.timestamp);
      final state = await WebDavSyncState.load();
      final normDir = WebDavSyncState.normalizeRemoteDir(config.remoteDir);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final dueCompaction = compactSnapshot ??
          (config.snapshotIntervalHours > 0 &&
              state.lastFullCompactionAt > 0 &&
              (nowMs - state.lastFullCompactionAt) >= config.snapshotIntervalHours * 3600 * 1000);
      await WebDavSyncState.save(state.copyWith(
        hasSyncedBefore: true,
        remoteDir: normDir,
        hadDeltaFiles: true,
        lastAutoPushAt: nowMs,
        lastFullCompactionAt: state.lastFullCompactionAt == 0 ? nowMs : state.lastFullCompactionAt,
        cloudDeletedDetectedAt: 0,
      ));

      if (dueCompaction) {
        await pushBackup(config, createHistoryCopy: false, includeCompanionZip: true);
      }

      final totalCount = delta.rules.upserts.length + delta.rules.deletes.length + delta.ruleSources.upserts.length + delta.ruleSources.deletes.length + delta.history.upserts.length + delta.history.deletes.length + delta.favorites.upserts.length + delta.favorites.deletes.length;
      final kb = (jsonBytes.length / 1024).toStringAsFixed(1);
      return SyncResult(
        success: true,
        message: '增量变更已成功推送到 WebDAV（同步 $totalCount 项，${kb}KB）',
        ruleCount: delta.rules.upserts.length + delta.rules.deletes.length,
        ruleSourceCount: delta.ruleSources.upserts.length + delta.ruleSources.deletes.length,
        historyCount: delta.history.upserts.length + delta.history.deletes.length,
        favoriteCount: delta.favorites.upserts.length + delta.favorites.deletes.length,
        bytesTransferred: jsonBytes.length,
      );
    } catch (e) {
      return SyncResult(success: false, message: '增量推送失败: ${_formatTransferError(e)}');
    }
  }

  /// 从 WebDAV 拉取并应用新增增量补丁（支持云端删除检测与独立游标防漏同步）
  Future<SyncResult> pullDelta(WebDavConfig config, {int? sinceTimestamp, bool skipSnapshotFallback = false}) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      var state = await WebDavSyncState.load();
      final normDir = WebDavSyncState.normalizeRemoteDir(config.remoteDir);
      final lastPullTime = sinceTimestamp ?? await WebDavSyncState.getPullCursor();

      RemoteWebDavPresence? presence;
      if (sinceTimestamp == null) {
        presence = await WebDavRemoteProbeHelper.inspectDirectory(dio, config, config.remoteDir, resolveUrl);
        if (WebDavRemoteProbeHelper.detectCloudDeleted(state: state, normalizedTargetDir: normDir, presence: presence)) {
          await WebDavSyncState.save(state.copyWith(cloudDeletedDetectedAt: DateTime.now().millisecondsSinceEpoch));
          return WebDavRemoteProbeHelper.buildCloudDeletedResult(normDir);
        }
        if (!skipSnapshotFallback && lastPullTime == 0 && !state.hasSyncedBefore) {
          if (presence.backupFiles.isNotEmpty) {
            return await pullBackup(config);
          }
          if (presence.deltaEntries.isEmpty) {
            return SyncResult(success: true, skipped: true, message: '远端目录【${config.remoteDir}】中暂无备份或增量数据');
          }
        }
      }

      List<({String fileName, int timestamp, String deviceId})> rawEntries;
      if (presence != null) {
        rawEntries = presence.deltaEntries;
      } else {
        final deltasDirUrl = resolveUrl(config.url, '${config.remoteDir}/deltas');
        final testDirUrl = deltasDirUrl.endsWith('/') ? deltasDirUrl : '$deltasDirUrl/';
        final listRes = await dio.request(testDirUrl, options: Options(method: 'PROPFIND', headers: {'Depth': '1'}));
        if (listRes.statusCode != 200 && listRes.statusCode != 207) {
          return skipSnapshotFallback
              ? SyncResult(success: true, skipped: true, message: '远端暂无增量补丁')
              : await pullBackup(config);
        }
        rawEntries = WebDavRemoteProbeHelper.parseDeltaEntries(listRes.data?.toString() ?? '');
      }

      final myDeviceId = await AppDatabase.instance.getDeviceId();
      final deltaItems = WebDavRemoteProbeHelper.selectPendingDeltaEntries(
        entries: rawEntries,
        myDeviceId: myDeviceId,
        appliedDeltaIds: state.appliedDeltaIds.toSet(),
        compactedUntilTs: state.compactedUntilTs,
        sinceTimestamp: sinceTimestamp,
      );

      if (deltaItems.isEmpty) {
        return SyncResult(success: true, skipped: true, message: '多端已是对齐最新状态，无新增变更补丁');
      }

      int totalMerged = 0;
      int maxTs = lastPullTime;
      int bytesTotal = 0;
      final newlyApplied = <String>[];

      for (final item in deltaItems) {
        final fileUrl = resolveUrl(config.url, '${config.remoteDir}/deltas', item.fileName);
        final fileRes = await dio.get<String>(fileUrl, options: Options(responseType: ResponseType.plain));
        if (fileRes.statusCode == 200 && fileRes.data != null && fileRes.data!.isNotEmpty) {
          bytesTotal += utf8.encode(fileRes.data!).length;
          try {
            final json = jsonDecode(fileRes.data!) as Map<String, dynamic>;
            final delta = DeltaChangeSet.fromMap(json);
            final count = await AppDatabase.instance.applyDelta(delta);
            totalMerged += count;
            newlyApplied.add(item.fileName);
            if (delta.timestamp > maxTs) maxTs = delta.timestamp;
          } catch (_) {}
        }
      }

      if (maxTs > lastPullTime) await WebDavSyncState.savePullCursor(maxTs);
      if (newlyApplied.isNotEmpty) {
        state = await WebDavSyncState.load();
        await WebDavSyncState.save(state.copyWith(
          hasSyncedBefore: true,
          remoteDir: normDir,
          hadDeltaFiles: true,
          cloudDeletedDetectedAt: 0,
          appliedDeltaIds: WebDavSyncState.appendAppliedDeltaIds(state.appliedDeltaIds, newlyApplied),
        ));
      }

      return SyncResult(
        success: true,
        message: '增量合流完成：已融合 $totalMerged 项多端变更',
        ruleCount: totalMerged,
        bytesTransferred: bytesTotal,
      );
    } catch (e) {
      return SyncResult(success: false, message: '增量拉取失败: $e');
    }
  }
}
