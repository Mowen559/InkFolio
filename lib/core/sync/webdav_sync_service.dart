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
import 'webdav_restore_helper.dart';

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
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      };
    }
    return dio;
  }

  /// 64KB 分块流式上传字节流并显式携带 Content-Length（防大快照卡死与 411）
  Future<Response<dynamic>> _putBytes(Dio dio, String url, List<int> bytes, String contentType) {
    final data = Uint8List.fromList(bytes);
    const chunkSize = 64 * 1024;
    final stream = Stream<List<int>>.fromIterable(() sync* {
      for (var offset = 0; offset < data.length; offset += chunkSize) {
        final end = (offset + chunkSize < data.length) ? offset + chunkSize : data.length;
        yield data.sublist(offset, end);
      }
    }());
    return dio.put(
      url,
      data: stream,
      options: Options(headers: {'Content-Type': contentType, 'Content-Length': '${data.length}'}),
    );
  }

  Future<Response<dynamic>> _putJsonBytes(Dio dio, String url, List<int> bytes) =>
      _putBytes(dio, url, bytes, 'application/json; charset=utf-8');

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

  /// 递归探测并确保远端目录存在 (先 PROPFIND 探测，不存在时才执行 MKCOL)
  Future<void> _ensureRemoteDir(Dio dio, WebDavConfig config) async {
    final dirUrl = resolveUrl(config.url, config.remoteDir);
    // 若目标目录即为 WebDAV 根，直接视为存在
    final rootUrl = config.url.trim().replaceAll(RegExp(r'/+$'), '');
    if (dirUrl.replaceAll(RegExp(r'/+$'), '') == rootUrl) {
      return;
    }

    final testDirUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';

    // 1. 先用 PROPFIND 检查目录是否已存在
    final checkRes = await dio.request(
      testDirUrl,
      options: Options(
        method: 'PROPFIND',
        headers: {'Depth': '0'},
      ),
    );

    if (checkRes.statusCode == 200 || checkRes.statusCode == 207) {
      return; // 目录已存在，直接返回
    }

    // 2. 目录不存在，尝试 MKCOL 创建
    final mkRes = await dio.request(
      testDirUrl,
      options: Options(method: 'MKCOL'),
    );

    if (mkRes.statusCode == 201 || mkRes.statusCode == 405) {
      return; // 创建成功或已存在
    }

    if (mkRes.statusCode == 403) {
      throw Exception(
        '远端目录【${config.remoteDir}】不存在，且 WebDAV 服务端（如坚果云）禁止通过客户端自动创建根目录。请先在坚果云/网盘网页端手动创建该文件夹后再同步！',
      );
    }

    // 若返回 409 Conflict，说明父级存在多层缺失，尝试拆解各级目录
    if (mkRes.statusCode == 409) {
      await _ensureMultiLevelDir(dio, config);
    }
  }

  /// 逐级递归创建多层目录
  Future<void> _ensureMultiLevelDir(Dio dio, WebDavConfig config) async {
    final cleanDir = config.remoteDir.replaceAll(RegExp(r'^/+|/+$'), '');
    final segments = cleanDir.split('/').where((s) => s.isNotEmpty).toList();
    var currentSub = '';

    for (final seg in segments) {
      currentSub += '/$seg';
      final currentUrl = resolveUrl(config.url, currentSub);
      final testUrl = currentUrl.endsWith('/') ? currentUrl : '$currentUrl/';

      final check = await dio.request(
        testUrl,
        options: Options(
          method: 'PROPFIND',
          headers: {'Depth': '0'},
        ),
      );

      if (check.statusCode == 200 || check.statusCode == 207) {
        continue;
      }

      final mk = await dio.request(
        testUrl,
        options: Options(method: 'MKCOL'),
      );

      if (mk.statusCode == 403) {
        throw Exception(
          '创建目录【$currentSub】被服务端拒绝 (HTTP 403)。如使用坚果云，请先在坚果云网页端手动创建顶层文件夹！',
        );
      }
    }
  }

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
        return WebDavConnectionResult(
          success: false,
          statusCode: rootRes.statusCode,
          message: 'WebDAV 响应异常 (HTTP ${rootRes.statusCode})，请确认输入的是有效的 WebDAV 服务地址',
        );
      }

      // 2. 深度探测远端存储目录 (remoteDir)
      final dirUrl = resolveUrl(config.url, config.remoteDir);
      final testDirUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';

      final dirRes = await dio.request(
        testDirUrl,
        options: Options(
          method: 'PROPFIND',
          headers: {'Depth': '0'},
        ),
      );

      stopwatch.stop();
      final latency = stopwatch.elapsedMilliseconds;

      if (dirRes.statusCode == 200 || dirRes.statusCode == 207) {
        return WebDavConnectionResult(
          success: true,
          statusCode: dirRes.statusCode,
          latencyMs: latency,
          dirExists: true,
          message: 'WebDAV 连接成功！远端存储目录【${config.remoteDir}】已就绪 (耗时: ${latency}ms)',
        );
      }

      // 目标目录不存在 (404)，尝试自动创建
      if (dirRes.statusCode == 404) {
        final mkRes = await dio.request(
          testDirUrl,
          options: Options(method: 'MKCOL'),
        );

        if (mkRes.statusCode == 201 || mkRes.statusCode == 405) {
          return WebDavConnectionResult(
            success: true,
            statusCode: mkRes.statusCode,
            latencyMs: latency,
            dirExists: true,
            message: 'WebDAV 连接成功！已自动为您创建远端目录【${config.remoteDir}】',
          );
        }

        if (mkRes.statusCode == 403) {
          return WebDavConnectionResult(
            success: false,
            statusCode: 403,
            latencyMs: latency,
            dirExists: false,
            message: 'WebDAV 凭证正确，但存储目录【${config.remoteDir}】不存在且服务端禁止自动创建。请登录坚果云/网盘网页端手动创建该文件夹后再同步！',
          );
        }
      }

      return WebDavConnectionResult(
        success: true,
        statusCode: rootRes.statusCode,
        latencyMs: latency,
        dirExists: false,
        message: 'WebDAV 连接成功 (耗时: ${latency}ms)',
      );
    } catch (e) {
      return WebDavConnectionResult(
        success: false,
        message: '无法连接到 WebDAV 服务器: $e',
      );
    }
  }

  /// 上传全量快照至 WebDAV
  Future<SyncResult> pushBackup(WebDavConfig config) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      // 1. 确保远端同步目录存在
      try {
        await _ensureRemoteDir(dio, config);
      } catch (dirError) {
        return SyncResult(
          success: false,
          message: dirError.toString().replaceFirst('Exception: ', ''),
        );
      }

      // 2. 提取本地 SQLite 全量数据
      final snapshot = await AppDatabase.instance.exportSnapshot();
      final bytes = utf8.encode(jsonEncode(snapshot));

      // 3. 构造上传目标文件地址 (包含 latest 主指针与带时间戳历史备份)
      final targetUrl = resolveUrl(config.url, config.remoteDir, 'deepcloud_sync_latest.json');
      final response = await _putJsonBytes(dio, targetUrl, bytes);

      final success = response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204;

      if (success) {
        final now = DateTime.now();
        String pad(int n) => n.toString().padLeft(2, '0');
        final tsName = 'deepcloud_backup_${now.year}${pad(now.month)}${pad(now.day)}_${pad(now.hour)}${pad(now.minute)}${pad(now.second)}.json';
        final historyUrl = resolveUrl(config.url, config.remoteDir, tsName);
        unawaited(_putJsonBytes(dio, historyUrl, bytes).catchError((_) => response));
        // 同步上传包含完整沙箱文件 (rules/data/libs) 与 tombstones 的 .dcbackup 伴侣全量归档
        await HikerWebDavIngestHelper.pushFullDcBackupCompanion(dio, config, _putBinaryBytes, resolveUrl);

        final kb = (bytes.length / 1024).toStringAsFixed(0);
        return SyncResult(
          success: true,
          message: '全量快照已推送到 WebDAV（${kb}KB，规则 ${(snapshot['rules'] as List?)?.length ?? 0} 条）',
          ruleCount: (snapshot['rules'] as List?)?.length ?? 0,
          historyCount: (snapshot['history'] as List?)?.length ?? 0,
          favoriteCount: (snapshot['favorites'] as List?)?.length ?? 0,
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

  /// 从 WebDAV 拉取最新快照并合流至本地数据库 (具备多目录自愈探测与海阔归档跨格式兼容)
  Future<SyncResult> pullBackup(WebDavConfig config) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    // 候选探测目录：优先探测真实数据存放目录 /deepcloud 与 /hiker，再探测配置目录与其它备选
    final candidateDirs = <String>[];
    for (final dir in const ['/deepcloud', '/hiker']) {
      if (!candidateDirs.contains(dir)) candidateDirs.add(dir);
    }
    if (config.remoteDir.trim().isNotEmpty && !candidateDirs.contains(config.remoteDir.trim())) {
      candidateDirs.add(config.remoteDir.trim());
    }
    if (!candidateDirs.contains('/DeepCloud_Backups')) {
      candidateDirs.add('/DeepCloud_Backups');
    }

    SyncResult? lastResult;
    for (final testDir in candidateDirs) {
      try {
        final res = await _pullFromDirectory(dio, config, testDir);
        if (res.success) {
          if (testDir != config.remoteDir) {
            unawaited(SyncManager.instance.saveWebDavConfig(config.copyWith(remoteDir: testDir)));
          }
          return res;
        }
        lastResult = res;
      } catch (e) {
        lastResult = SyncResult(success: false, message: '从目录【$testDir】拉取失败: $e');
      }
    }

    return lastResult ?? SyncResult(success: false, message: '远端存储中未检索到任何可用备份文件');
  }

  /// 从特定远端目录尝试提取并恢复最新备份
  Future<SyncResult> _pullFromDirectory(Dio dio, WebDavConfig config, String targetDir) async {
    try {
      // 1. 优先尝试拉取包含完整沙箱资产的 deepcloud_sync_latest.dcbackup
      final dcUrl = resolveUrl(config.url, targetDir, 'deepcloud_sync_latest.dcbackup');
      final dcRes = await dio.get<List<int>>(dcUrl, options: Options(responseType: ResponseType.bytes));
      if (dcRes.statusCode == 200 && dcRes.data != null && dcRes.data!.isNotEmpty) {
        return await WebDavRestoreHelper.restoreFromZipBytes(dcRes.data!, 'deepcloud_sync_latest.dcbackup');
      }

      // 2. 其次尝试直接读取 deepcloud_sync_latest.json
      final targetUrl = resolveUrl(config.url, targetDir, 'deepcloud_sync_latest.json');
      final response = await dio.get<String>(targetUrl, options: Options(responseType: ResponseType.plain));
      if (response.statusCode == 200 && response.data != null && response.data!.isNotEmpty) {
        return await _applySnapshot(response.data!);
      }
      if (response.statusCode == 401 || dcRes.statusCode == 401) {
        return SyncResult(success: false, message: 'WebDAV 认证失败：用户名或密码错误');
      }

      // 3. 启动远端目录扫描 (PROPFIND Depth: 1)
      return await _pullFromDirectoryListing(dio, config, targetDir);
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
    await HikerWebDavIngestHelper.restoreSupplementalAssets(snapshot);
    await AppDatabase.instance.importSnapshot(snapshot);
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

  /// 推送增量变更集至 WebDAV (/deepcloud/deltas/delta_<device>_<timestamp>.json)
  Future<SyncResult> pushDelta(WebDavConfig config, {int? sinceTimestamp}) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      // 1. 确保远端主目录存在
      try {
        await _ensureRemoteDir(dio, config);
      } catch (dirError) {
        return SyncResult(
          success: false,
          message: dirError.toString().replaceFirst('Exception: ', ''),
        );
      }

      // 2. 确保 /deepcloud/deltas/ 目录存在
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

      // 3. 提取本地增量
      final lastSyncTime = sinceTimestamp ??
          (int.tryParse(await AppDatabase.instance.getVar('sys_last_sync_timestamp') ?? '0') ?? 0);
      final delta = await AppDatabase.instance.exportDelta(sinceTimestamp: lastSyncTime);

      if (delta.isEmpty) {
        return SyncResult(
          success: true,
          message: '本地暂无新增或修改的数据变更，无需上传',
        );
      }

      // 4. 分块流式上传增量文件
      final deltaFileName = 'delta_${delta.deviceId}_${delta.timestamp}.json';
      final deltaUrl = resolveUrl(config.url, '${config.remoteDir}/deltas', deltaFileName);
      final jsonBytes = utf8.encode(jsonEncode(delta.toMap()));
      final response = await _putJsonBytes(dio, deltaUrl, jsonBytes);

      final isSuccess = response.statusCode == 200 || response.statusCode == 201 || response.statusCode == 204;
      if (!isSuccess) {
        return SyncResult(success: false, message: '增量补丁上传异常 (HTTP ${response.statusCode})');
      }

      await AppDatabase.instance.putVar('sys_last_sync_timestamp', delta.timestamp.toString());
      await pushBackup(config);

      final totalCount = delta.rules.upserts.length + delta.rules.deletes.length + delta.ruleSources.upserts.length + delta.ruleSources.deletes.length + delta.history.upserts.length + delta.history.deletes.length + delta.favorites.upserts.length + delta.favorites.deletes.length;
      return SyncResult(
        success: true,
        message: '增量变更已成功推送到 WebDAV (同步 $totalCount 项变更)',
        ruleCount: delta.rules.upserts.length,
        historyCount: delta.history.upserts.length,
        favoriteCount: delta.favorites.upserts.length,
      );
    } catch (e) {
      return SyncResult(success: false, message: '增量推送失败: ${_formatTransferError(e)}');
    }
  }

  /// 从 WebDAV 拉取并应用所有新增的增量补丁 (自愈拉取多端变更)
  Future<SyncResult> pullDelta(WebDavConfig config, {int? sinceTimestamp, bool skipSnapshotFallback = false}) async {
    if (config.url.trim().isEmpty) {
      return SyncResult(success: false, message: '未配置 WebDAV 服务器地址');
    }

    final dio = _createDio(config);

    try {
      final lastSyncTime = sinceTimestamp ??
          (int.tryParse(await AppDatabase.instance.getVar('sys_last_sync_timestamp') ?? '0') ?? 0);

      // 若从未同步过 (lastSyncTime == 0)，优先执行一次全量快照拉取恢复
      if (!skipSnapshotFallback && lastSyncTime == 0) {
        final fullRes = await pullBackup(config);
        await AppDatabase.instance.putVar(
          'sys_last_sync_timestamp',
          DateTime.now().millisecondsSinceEpoch.toString(),
        );
        return fullRes;
      }

      // 扫描 /deepcloud/deltas/
      final deltasDirUrl = resolveUrl(config.url, '${config.remoteDir}/deltas');
      final testDirUrl = deltasDirUrl.endsWith('/') ? deltasDirUrl : '$deltasDirUrl/';

      final listRes = await dio.request(
        testDirUrl,
        options: Options(
          method: 'PROPFIND',
          headers: {'Depth': '1'},
        ),
      );

      // 若 deltas 目录不存在，回退到全量快照拉取
      if (listRes.statusCode != 200 && listRes.statusCode != 207) {
        return await pullBackup(config);
      }

      // 解析 deltas 列表
      final body = listRes.data?.toString() ?? '';
      final myDeviceId = await AppDatabase.instance.getDeviceId();
      final matches = RegExp(r'delta_(.+)_(\d+)\.json', caseSensitive: false).allMatches(body);

      final deltaItems = <Map<String, dynamic>>[];
      for (final m in matches) {
        final devId = m.group(1) ?? '';
        final ts = int.tryParse(m.group(2) ?? '0') ?? 0;
        final fileName = m.group(0)!;
        // 忽略本设备生成的增量，且只拉取大于本地 lastSyncTime 的增量
        if (devId != myDeviceId && ts > lastSyncTime) {
          deltaItems.add({
            'fileName': fileName,
            'timestamp': ts,
            'deviceId': devId,
          });
        }
      }

      if (deltaItems.isEmpty) {
        return SyncResult(
          success: true,
          message: '多端已是对齐最新状态，无新增变更补丁',
        );
      }

      // 按时间戳升序排序逐个应用
      deltaItems.sort((a, b) => (a['timestamp'] as int).compareTo(b['timestamp'] as int));

      int totalMerged = 0;
      int maxTs = lastSyncTime;

      for (final item in deltaItems) {
        final fName = item['fileName'] as String;
        final fileUrl = resolveUrl(config.url, '${config.remoteDir}/deltas', fName);
        final fileRes = await dio.get<String>(
          fileUrl,
          options: Options(responseType: ResponseType.plain),
        );
        if (fileRes.statusCode == 200 && fileRes.data != null && fileRes.data!.isNotEmpty) {
          try {
            final json = jsonDecode(fileRes.data!) as Map<String, dynamic>;
            final delta = DeltaChangeSet.fromMap(json);
            final count = await AppDatabase.instance.applyDelta(delta);
            totalMerged += count;
            if (delta.timestamp > maxTs) {
              maxTs = delta.timestamp;
            }
          } catch (_) {}
        }
      }

      // 更新本地最新同步时间戳
      if (maxTs > lastSyncTime) {
        await AppDatabase.instance.putVar('sys_last_sync_timestamp', maxTs.toString());
      }

      return SyncResult(
        success: true,
        message: '增量合流完成：已融合 $totalMerged 项多端变更',
        ruleCount: totalMerged,
      );
    } catch (e) {
      return SyncResult(success: false, message: '增量拉取失败: $e');
    }
  }
}
