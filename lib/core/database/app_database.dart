import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show sqfliteFfiInit, databaseFactoryFfi;
import 'package:synchronized/synchronized.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_source.dart';
import '../sync/sync_models.dart';
import '../engine/isolate/isolate_assets_and_storage.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import 'cache_and_source_dao.dart';
import 'database_isolate_guard.dart';
import 'database_schema_migrator.dart';
import 'delta_sync_dao.dart';
import 'download_and_search_dao.dart';
import 'favorite_history_dao.dart';
import 'history_page.dart';
import 'history_page_loader.dart';
import '../history/history_dedupe_maintenance.dart';
import 'rule_dao.dart';
import 'sync_tombstone_helper.dart';
import 'user_db_scope_resolver.dart';
import 'variable_dao.dart';

/// 移动端本地核心 SQLite 数据库门面 (支持规则、隔离变量、历史记录、收藏夹、离线下载与多端增量同步)
class AppDatabase {
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;
  static bool _ffiInitialized = false;
  static String? lastInitError;
  static String _activeDbFileName = UserDbScopeResolver.legacyDbFileName;
  static int dbInstanceEpoch = 0;
  static String get activeDbFileName => _activeDbFileName;
  static int kvMutationEpoch = 0;

  /// 数据库实例是否已完成打开（避免无状态单测误触发 SQLite 初始化）
  static bool get isInitialized => _database != null;
  static void claimPrimaryIsolate() =>
      DatabaseIsolateGuard.claimPrimaryIsolate();
  static void markWorkerIsolate() => DatabaseIsolateGuard.markWorkerIsolate();
  @visibleForTesting
  static void releasePrimaryIsolateForTesting() =>
      DatabaseIsolateGuard.releasePrimaryIsolateForTesting();

  /// 全局数据库操作互斥锁 (解决 Windows FFI 环境下并发访问产生 SQLITE_MISUSE (21))
  final Lock _dbLock = Lock(reentrant: true);

  /// 供外部共享调用安全的数据库同步门禁
  Future<T> withLock<T>(Future<T> Function() action) =>
      _dbLock.synchronized(action);

  /// 用户历史/收藏变更回调（用于配置了 WebDAV 时异步防抖推送）
  void Function()? onUserDataChanged;
  void Function()? onUrgentUserDataChanged;
  int lastUrgentMutationAt = 0;
  int _lockDepth = 0;
  int _suppressChangeNotificationDepth = 0;
  bool _pendingUserDataChanged = false;
  bool _pendingUrgentUserDataChanged = false;

  /// 在导入快照 / 合流远端增量期间暂时屏蔽变更通知，防止拉取反弹触发重复上传
  Future<T> runWithoutChangeNotification<T>(Future<T> Function() action) async {
    _suppressChangeNotificationDepth++;
    try {
      return await action();
    } finally {
      _suppressChangeNotificationDepth--;
    }
  }

  void _emitUserDataChanged({bool urgent = false}) {
    if (_suppressChangeNotificationDepth > 0) return;
    if (_lockDepth > 0) {
      _pendingUserDataChanged = true;
      if (urgent) _pendingUrgentUserDataChanged = true;
      return;
    }
    if (urgent) lastUrgentMutationAt = DateTime.now().millisecondsSinceEpoch;
    if (urgent && onUrgentUserDataChanged != null) {
      onUrgentUserDataChanged!.call();
    } else {
      onUserDataChanged?.call();
    }
  }

  void _emitUrgentUserDataChanged() => _emitUserDataChanged(urgent: true);
  void notifyRuleAuthoringCommit() {
    kvMutationEpoch++;
    VariableDao.invalidateReadCache();
    RuleDao.clearMemoryRuleCache();
    _emitUrgentUserDataChanged();
  }

  Completer<Database>? _openCompleter;

  late final VariableDao _variableDao = VariableDao(
    () => database,
    onUserDataChanged: _emitUserDataChanged,
  );

  late final CacheAndSourceDao _cacheAndSourceDao = CacheAndSourceDao(
    () => database,
    isMisuseException: isMisuseException,
    getDeviceId: getDeviceId,
    recordTombstone: recordTombstone,
    onUserDataChanged: _emitUrgentUserDataChanged,
  );

  late final DownloadAndSearchDao _downloadAndSearchDao =
      DownloadAndSearchDao(() => database);

  late final DeltaSyncDao _deltaSyncDao = DeltaSyncDao(
    () => database,
    getVar: getVar,
    putVar: putVar,
  );

  late final RuleDao _ruleDao = RuleDao(
    () => database,
    ensureTableColumns: DatabaseSchemaMigrator.ensureTableColumns,
    putVar: putVar,
    getVar: getVar,
    getDeviceId: getDeviceId,
    clearRuleCache: clearRuleCache,
    cleanupRuleScopedState: _cleanupDeletedRuleScopedState,
    onUserDataChanged: _emitUrgentUserDataChanged,
  );

  /// 删除规则后清理该规则作用域变量、常驻内存缓存与暖 Isolate 槽位，
  /// 防止同名规则重新导入后继承旧搜索 url/page 等状态。
  Future<void> _cleanupDeletedRuleScopedState(String ruleTitle) async {
    final title = ruleTitle.trim();
    if (title.isEmpty) return;
    try {
      await IsolateAssetsAndStorage.waitForPendingWrites(
        timeout: const Duration(milliseconds: 500),
      );
    } catch (_) {}
    HikerIsolateWarmPool.instance.invalidateRule(title);
    await runWithDb((_) => _variableDao.clearRuleScopedVars(title));
  }

  late final FavoriteHistoryDao _favoriteHistoryDao = FavoriteHistoryDao(
    () => database,
    onUserDataChanged: _emitUserDataChanged,
    onUrgentUserDataChanged: _emitUrgentUserDataChanged,
    putVar: putVar,
    getVar: getVar,
    getDeviceId: getDeviceId,
  );

  late final HistoryDedupeMaintenance _historyDedupeMaintenance =
      HistoryDedupeMaintenance(runWithDb);

  AppDatabase._init();

  /// 当前 SQLite 句柄是否已就绪（供组件安全跳过测试态空库查询）
  bool get isDatabaseOpen => _database != null;

  /// 供单元测试注入隔离的内存数据库或 Mock
  void setDatabaseForTesting(Database? db) {
    _database = db;
    _pendingUserDataChanged = false;
    _pendingUrgentUserDataChanged = false;
    _suppressChangeNotificationDepth = 0;
    lastUrgentMutationAt = 0;
    DeltaSyncDao.clearCachedDeviceId();
    DatabaseSchemaMigrator.cachedRuleColumns = null;
    RuleDao.clearMemoryRuleCache();
    dbInstanceEpoch++;
    kvMutationEpoch++;
    VariableDao.syncCacheEpoch(dbInstanceEpoch);
  }

  /// 桌面平台 (Windows / Linux) 确保装配 FFI 数据库驱动引擎
  static void ensureFfiInitialized() {
    DatabaseIsolateGuard.assertAllowed();
    if (Platform.isWindows || Platform.isLinux) {
      if (!_ffiInitialized) {
        try {
          sqfliteFfiInit();
          databaseFactory = databaseFactoryFfi;
          _ffiInitialized = true;
        } catch (_) {}
      }
    }
  }

  /// 标记数据库句柄失效并强制重置，彻底重连底层 SQLite 原生句柄
  static Future<void> invalidateAndResetDatabase() async {
    final oldDb = _database; _database = null;
    dbInstanceEpoch++; kvMutationEpoch++; VariableDao.syncCacheEpoch(dbInstanceEpoch);
    DeltaSyncDao.clearCachedDeviceId(); DatabaseSchemaMigrator.cachedRuleColumns = null;
    RuleDao.clearMemoryRuleCache();
    if (oldDb != null && oldDb.isOpen) { try { await oldDb.close(); } catch (_) {} }
  }

  /// 统一的高阶自愈数据库执行器：全局互斥锁 + SQLITE_MISUSE (21) 自动重连重试（锁外派发变更通知，避免同步器继承锁 Zone）
  Future<T> runWithDb<T>(Future<T> Function(Database db) action) async {
    if (_database == null) DatabaseIsolateGuard.assertAllowed();
    final result = await _dbLock.synchronized(() async {
      _lockDepth++;
      try {
        try {
          final db = await database;
          return await action(db);
        } catch (e) {
          if (isMisuseException(e)) {
            debugPrint(
                '[AppDatabase] 检测到底层 SQLite 原生句柄失效 (SQLITE_MISUSE 21)，正在自愈重连并自动重试...');
            await invalidateAndResetDatabase();
            final freshDb = await database;
            return await action(freshDb);
          }
          rethrow;
        }
      } finally {
        _lockDepth--;
      }
    });
    if (_lockDepth == 0 && _pendingUserDataChanged) {
      final isUrgent = _pendingUrgentUserDataChanged;
      _pendingUserDataChanged = false;
      _pendingUrgentUserDataChanged = false;
      if (_suppressChangeNotificationDepth == 0) {
        if (isUrgent) {
          lastUrgentMutationAt = DateTime.now().millisecondsSinceEpoch;
        }
        if (isUrgent && onUrgentUserDataChanged != null) {
          onUrgentUserDataChanged!.call();
        } else {
          onUserDataChanged?.call();
        }
      }
    }
    return result;
  }

  static bool isMisuseException(dynamic e) {
    final s = e.toString();
    return s.contains('sqlite_error: 21') ||
        s.contains('SqliteException(21)') ||
        s.contains('bad parameter or other API misuse');
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    DatabaseIsolateGuard.assertAllowed();
    if (_openCompleter != null && !_openCompleter!.isCompleted) {
      return _openCompleter!.future;
    }

    final completer = Completer<Database>();
    _openCompleter = completer;

    try {
      _database = await _initDB(_activeDbFileName = await UserDbScopeResolver.instance.resolveForStartup());
      lastInitError = null; completer.complete(_database!); return _database!;
    } catch (e, st) { lastInitError = e.toString(); completer.completeError(e, st); rethrow; }
    finally { _openCompleter = null; }
  }

  Future<void> checkpointWal({bool truncate = true}) async {
    if (!isInitialized) return;
    await runWithDb((db) => DatabaseSchemaMigrator.checkpointWal(db, truncate: truncate));
  }

  /// 按当前登录用户切换本地 SQLite 库并清空全部内存缓存
  Future<bool> switchDatabaseForUser(String? userId, {bool openIfClosed = true}) async {
    final target = await UserDbScopeResolver.instance.resolveAndPersistForUser(userId);
    if (target == _activeDbFileName && _database != null && _database!.isOpen) return false;
    if (!openIfClosed && _database == null) { _activeDbFileName = target; return false; }
    return _dbLock.synchronized(() async {
      if (target == _activeDbFileName && _database != null && _database!.isOpen) return false;
      if (_database != null && _database!.isOpen) { try { await DatabaseSchemaMigrator.checkpointWal(_database!, truncate: true); } catch (_) {} }
      await invalidateAndResetDatabase(); _activeDbFileName = target;
      if (openIfClosed) { _database = await _initDB(target); lastInitError = null; }
      return true;
    });
  }

  Future<Database> _initDB(String filePath) async {
    ensureFfiInitialized();
    final path = await DatabaseSchemaMigrator.resolveDatabaseFilePath(filePath);
    return openDatabase(path, version: 9,
        onCreate: DatabaseSchemaMigrator.createDB, onUpgrade: DatabaseSchemaMigrator.onUpgrade, onOpen: DatabaseSchemaMigrator.onOpen);
  }

  // --- 1. 规则 CRUD 与分组管理 (委托 RuleDao) ---
  static HikerRule? getCachedRuleByTitle(String title) =>
      RuleDao.getCachedRuleByTitle(title);
  static Set<String>? get loadedRuleTitlesSnapshot =>
      RuleDao.loadedRuleTitlesSnapshot;
  static int get ruleCacheEpoch => RuleDao.ruleCacheEpoch;
  static String? get lastRuleLoadWarning => RuleDao.lastLoadWarning;
  static void clearMemoryRuleCache() => RuleDao.clearMemoryRuleCache();
  static const List<String> builtinStandardGroups =
      RuleDao.builtinStandardGroups;

  Future<List<HikerRule>> getAllRules() async =>
      RuleDao.fastAllRules(dbInstanceEpoch) ?? await runWithDb((_) => _ruleDao.getAllRules(dbEpoch: dbInstanceEpoch));
  Future<List<HikerRule>> getAllRuleMetadata() async =>
      RuleDao.fastAllMetadata(dbInstanceEpoch) ?? await runWithDb((_) => _ruleDao.getAllRuleMetadata(dbEpoch: dbInstanceEpoch));
  Future<List<HikerRule>> getRuleSourceProjectionMetadata() async =>
      RuleDao.fastProjectionMetadata(dbInstanceEpoch) ?? await runWithDb((_) => _ruleDao.getRuleSourceProjectionMetadata(dbEpoch: dbInstanceEpoch));
  Future<HikerRule?> getRuleByTitle(String title) async =>
      RuleDao.fastByTitle(title) ?? await runWithDb((_) => _ruleDao.getRuleByTitle(title));
  Future<HikerRule?> getRuleById(String id) async =>
      RuleDao.fastById(dbInstanceEpoch, id) ?? await runWithDb((_) => _ruleDao.getRuleById(id, dbEpoch: dbInstanceEpoch));
  Future<int> insertOrUpdateRule(HikerRule rule) =>
      runWithDb((_) => _ruleDao.insertOrUpdateRule(rule));
  Future<int> insertOrUpdateRulesBatch(List<HikerRule> rules) =>
      runWithDb((db) async {
        final count = await _ruleDao.insertOrUpdateRulesBatch(rules);
        if (count > 0) {
          await DatabaseSchemaMigrator.checkpointWal(db, truncate: false);
        }
        return count;
      });
  Future<int> deleteRule(String id) =>
      runWithDb((_) => _ruleDao.deleteRule(id));
  Future<int> deleteRules(Iterable<String> ids) =>
      runWithDb((_) => _ruleDao.deleteRules(ids));
  Future<void> setActiveRuleId(String ruleId) =>
      _ruleDao.setActiveRuleId(ruleId);
  Future<String?> getActiveRuleId() => _ruleDao.getActiveRuleId();
  Future<int> updateRuleGroup(String ruleId, String newGroup) =>
      runWithDb((_) => _ruleDao.updateRuleGroup(ruleId, newGroup));
  Future<List<String>> getCustomRuleGroups() =>
      runWithDb((_) => _ruleDao.getCustomRuleGroups());
  Future<bool> addCustomRuleGroup(String groupName) =>
      runWithDb((_) => _ruleDao.addCustomRuleGroup(groupName));
  Future<bool> deleteCustomRuleGroup(String groupName,
          {bool deleteRules = false}) =>
      runWithDb((_) =>
          _ruleDao.deleteCustomRuleGroup(groupName, deleteRules: deleteRules));
  Future<List<String>> getAllRuleGroups() =>
      runWithDb((_) => _ruleDao.getAllRuleGroups());

  // --- 2. 变量隔离存储 (委托 VariableDao) ---
  Future<void> putVar(String key, String value) {
    kvMutationEpoch++;
    return runWithDb((_) => _variableDao.putVar(key, value));
  }
  Future<String?> getVar(String key) {
    String? hit;
    return VariableDao.tryGetCachedVar(key, dbInstanceEpoch, (v) => hit = v)
        ? Future.value(hit)
        : runWithDb((_) => _variableDao.getVar(key));
  }
  Future<void> deleteVar(String key) => clearVar(key);
  Future<void> clearMyVar(String key) => clearVar(key);
  Future<Map<String, dynamic>> getRuleConfig(String ruleTitle) =>
      runWithDb((_) => _variableDao.getRuleConfig(ruleTitle));
  Future<void> saveRuleConfig(String ruleTitle, Map<String, dynamic> config) =>
      runWithDb((_) => _variableDao.saveRuleConfig(ruleTitle, config));
  Future<Map<String, String>> getVarsByPrefix(String prefix) =>
      runWithDb((_) => _variableDao.getVarsByPrefix(prefix));
  Future<Map<String, String>> getScopedVars(String ruleTitle,
          {int maxUnscopedBytes = 65536}) =>
      runWithDb((_) => _variableDao.getScopedVars(ruleTitle,
          maxUnscopedBytes: maxUnscopedBytes));
  Future<int> purgeLegacyFileMirrorVars() =>
      runWithDb((_) => _variableDao.purgeLegacyFileMirrorVars());
  Future<List<String>> findStorageValuesLike(String pattern, {int limit = 5}) =>
      runWithDb(
          (_) => _variableDao.findStorageValuesLike(pattern, limit: limit));
  Future<void> saveAudiobookProgress(
          String bookId, int chapterIndex, int positionMs) =>
      runWithDb((_) =>
          _variableDao.saveAudiobookProgress(bookId, chapterIndex, positionMs));
  Future<int> getAudiobookProgress(String bookId, int chapterIndex) =>
      runWithDb((_) => _variableDao.getAudiobookProgress(bookId, chapterIndex));
  Future<Map<String, dynamic>?> getLastPlayedAudiobookChapter(String bookId) =>
      runWithDb((_) => _variableDao.getLastPlayedAudiobookChapter(bookId));
  Future<Map<String, String>> getAllVars() =>
      runWithDb((_) => _variableDao.getAllVars());
  Future<void> clearVar(String key) {
    kvMutationEpoch++;
    return runWithDb((_) => _variableDao.clearVar(key));
  }
  Future<void> clearVarsByPrefix(String prefix) {
    kvMutationEpoch++;
    return runWithDb((_) => _variableDao.clearVarsByPrefix(prefix));
  }
  Future<int> clearTransientSearchVars([String? ruleTitle]) {
    kvMutationEpoch++;
    return runWithDb((_) => _variableDao.clearTransientSearchVars(ruleTitle));
  }
  Future<int> clearRulePlayCachesForUrl(
          String ruleTitle, Iterable<String> failedUrls) {
    kvMutationEpoch++;
    return runWithDb(
        (_) => _variableDao.clearRulePlayCachesForUrl(ruleTitle, failedUrls));
  }

  // --- 3. 播放足迹与收藏夹 (委托 FavoriteHistoryDao) ---
  Future<void> recordHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    String? mediaType,
    String? sourceUrl,
    String? extraJson,
    int progress = 0,
    int duration = 0,
    bool allowResetProgress = false,
  }) =>
      runWithDb(
        (_) => _favoriteHistoryDao.recordHistory(
          ruleTitle: ruleTitle,
          seriesTitle: seriesTitle,
          episodeTitle: episodeTitle,
          detailUrl: detailUrl,
          videoUrl: videoUrl,
          picUrl: picUrl,
          mediaType: mediaType,
          sourceUrl: sourceUrl,
          extraJson: extraJson,
          progress: progress,
          duration: duration,
          allowResetProgress: allowResetProgress,
        ),
      );

  Future<void> updateHistoryProgress({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required int progress,
    int duration = 0,
  }) =>
      runWithDb((_) => _favoriteHistoryDao.updateHistoryProgress(
            ruleTitle: ruleTitle,
            seriesTitle: seriesTitle,
            episodeTitle: episodeTitle,
            detailUrl: detailUrl,
            progress: progress,
            duration: duration,
          ));

  Future<Map<String, dynamic>?> getDetailHistory(
          String ruleTitle, String detailUrl,
          {String? seriesTitle}) =>
      runWithDb((_) => _favoriteHistoryDao.getDetailHistory(
          ruleTitle, detailUrl,
          seriesTitle: seriesTitle));
  Future<Map<String, Map<String, dynamic>>> loadLatestBySeries(
          List<Map<String, dynamic>> rows) =>
      runWithDb((_) => _favoriteHistoryDao.loadLatestBySeries(rows));

  Future<void> addHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    String? mediaType,
    String? sourceUrl,
    String? extraJson,
    int progress = 0,
    int duration = 0,
  }) =>
      recordHistory(
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUrl,
        videoUrl: videoUrl,
        picUrl: picUrl,
        mediaType: mediaType,
        sourceUrl: sourceUrl,
        extraJson: extraJson,
        progress: progress,
        duration: duration,
      );

  Future<List<Map<String, dynamic>>> getHistoryList({int limit = 50}) => _historyDedupeMaintenance.load(limit: limit);
  Future<HistoryPage> getHistoryPage({int limit = 50, HistoryCursor? before}) =>
      runWithDb((db) => HistoryPageLoader.load(db, limit: limit, before: before));
  Future<void> clearAllHistory() => runWithDb((_) => _favoriteHistoryDao.clearAllHistory());
  Future<void> deleteHistoryByRule(String ruleTitle) => runWithDb((_) => _favoriteHistoryDao.deleteHistoryByRule(ruleTitle));
  Future<void> removeHistoryEntry({int? rowId, String? detailUrl, String? title, String? seriesKey}) =>
      runWithDb((_) => _favoriteHistoryDao.removeHistoryEntry(rowId: rowId, detailUrl: detailUrl, title: title, seriesKey: seriesKey));
  Future<int> clearZeroProgressHistory() => runWithDb((_) => _favoriteHistoryDao.clearZeroProgressHistory());

  Future<void> addFavorite({required String id, required String ruleTitle, required String title, required String detailUrl, String? picUrl}) =>
      runWithDb((_) => _favoriteHistoryDao.addFavorite(id: id, ruleTitle: ruleTitle, title: title, detailUrl: detailUrl, picUrl: picUrl));

  Future<bool> isFavorite(String id) => runWithDb((_) => _favoriteHistoryDao.isFavorite(id));
  Future<void> removeFavorite(String id) => runWithDb((_) => _favoriteHistoryDao.removeFavorite(id));
  Future<void> clearAllFavorites() => runWithDb((_) => _favoriteHistoryDao.clearAllFavorites());
  Future<List<Map<String, dynamic>>> getAllFavorites() => runWithDb((_) => _favoriteHistoryDao.getAllFavorites());
  Future<int?> getPlaybackProgress(String videoUrl, {String? detailUrl, String? episodeTitle, String? seriesTitle}) =>
      runWithDb((_) => _favoriteHistoryDao.getPlaybackProgress(videoUrl, detailUrl: detailUrl, episodeTitle: episodeTitle, seriesTitle: seriesTitle));

  // --- 4. 全端快照与多端增量同步 (委托 DeltaSyncDao) ---
  Future<Map<String, dynamic>> exportSnapshot() => runWithDb((_) => _deltaSyncDao.exportSnapshot());
  Future<void> importSnapshot(Map<String, dynamic> snapshot, {bool respectTombstones = true}) =>
      runWithoutChangeNotification(() async {
        await runWithDb((db) async {
          await _deltaSyncDao.importSnapshot(snapshot, respectTombstones: respectTombstones);
          await DatabaseSchemaMigrator.checkpointWal(db, truncate: false);
        });
        dbInstanceEpoch++;
        kvMutationEpoch++;
        VariableDao.syncCacheEpoch(dbInstanceEpoch);
        RuleDao.clearMemoryRuleCache();
      });
  Future<String> getDeviceId() => _deltaSyncDao.getDeviceId();
  Future<void> recordTombstone(String tableName, String entityId, {String entityTitle = '', DatabaseExecutor? executor, String? deviceId}) =>
      _deltaSyncDao.recordTombstone(tableName, entityId, entityTitle: entityTitle, executor: executor, deviceId: deviceId);
  Future<DeltaChangeSet> exportDelta({required int sinceTimestamp}) => runWithDb((_) => _deltaSyncDao.exportDelta(sinceTimestamp: sinceTimestamp));
  Future<List<Map<String, dynamic>>> exportAllTombstones() =>
      runWithDb((db) => SyncTombstoneHelper.exportAllTombstones(db));
  Future<int> applySnapshotTombstones(List<dynamic> tombstones) =>
      runWithoutChangeNotification(() => runWithDb((db) async {
            final count = await db.transaction((txn) =>
                SyncTombstoneHelper.applySnapshotTombstones(txn, tombstones));
            if (count > 0) RuleDao.clearMemoryRuleCache();
            return count;
          }));
  Future<int> applyDelta(DeltaChangeSet delta) =>
      runWithoutChangeNotification(() async {
        final count = await runWithDb((db) async {
          final n = await _deltaSyncDao.applyDelta(delta);
          if (n > 0) {
            await DatabaseSchemaMigrator.checkpointWal(db, truncate: false);
          }
          return n;
        });
        if (count > 0) {
          kvMutationEpoch++;
          VariableDao.invalidateReadCache();
          RuleDao.clearMemoryRuleCache();
        }
        return count;
      });

  // --- 5. 离线下载与搜索历史 (委托 DownloadAndSearchDao) ---
  Future<void> insertDownload(Map<String, dynamic> download) =>
      runWithDb((_) => _downloadAndSearchDao.insertDownload(download));
  Future<void> updateDownloadProgress(String id, double progress, String status,
          {String? localPath, int? totalBytes, String? errorMessage}) =>
      runWithDb((_) => _downloadAndSearchDao.updateDownloadProgress(
          id, progress, status,
          localPath: localPath,
          totalBytes: totalBytes,
          errorMessage: errorMessage));
  Future<void> updateDownloadStatus(String id, String status,
          {String? errorMessage}) =>
      runWithDb((_) => _downloadAndSearchDao.updateDownloadStatus(id, status,
          errorMessage: errorMessage));
  Future<void> updateDownloadMetadata(String id,
          {String? mediaType,
          int? totalBytes,
          String? headersJson,
          String? metaJson,
          String? errorMessage,
          String? videoUrl}) =>
      runWithDb((_) => _downloadAndSearchDao.updateDownloadMetadata(id,
          mediaType: mediaType,
          totalBytes: totalBytes,
          headersJson: headersJson,
          metaJson: metaJson,
          errorMessage: errorMessage,
          videoUrl: videoUrl));
  Future<List<Map<String, dynamic>>> getAllDownloads() =>
      runWithDb((_) => _downloadAndSearchDao.getAllDownloads());
  Future<Map<String, dynamic>?> getDownloadById(String id) =>
      runWithDb((_) => _downloadAndSearchDao.getDownloadById(id));
  Future<List<Map<String, dynamic>>> getDownloadsBySeries(
          String ruleTitle, String seriesTitle) =>
      runWithDb((_) =>
          _downloadAndSearchDao.getDownloadsBySeries(ruleTitle, seriesTitle));
  Future<int> recoverStaleDownloadingTasks() =>
      runWithDb((_) => _downloadAndSearchDao.recoverStaleDownloadingTasks());
  Future<void> deleteDownload(String id) =>
      runWithDb((_) => _downloadAndSearchDao.deleteDownload(id));
  Future<void> deleteDownloadsByMediaType(String mediaType, {String? status}) =>
      runWithDb((_) => _downloadAndSearchDao
          .deleteDownloadsByMediaType(mediaType, status: status));
  Future<void> clearCompletedDownloads() =>
      runWithDb((_) => _downloadAndSearchDao.clearCompletedDownloads());

  Future<void> addSearchHistory(String keyword) =>
      runWithDb((_) => _downloadAndSearchDao.addSearchHistory(keyword));
  Future<List<String>> getSearchHistory({int limit = 25}) =>
      runWithDb((_) => _downloadAndSearchDao.getSearchHistory(limit: limit));
  Future<void> clearSearchHistory() =>
      runWithDb((_) => _downloadAndSearchDao.clearSearchHistory());
  Future<void> removeSearchHistory(String keyword) =>
      runWithDb((_) => _downloadAndSearchDao.removeSearchHistory(keyword));

  // --- 6. 规则 SWR 缓存与订阅源 (委托 CacheAndSourceDao) ---
  Future<void> saveRuleCache(
          String cacheKey, String ruleTitle, String itemsJson,
          {String? fingerprint}) =>
      runWithDb((_) => _cacheAndSourceDao.saveRuleCache(
          cacheKey, ruleTitle, itemsJson,
          fingerprint: fingerprint));
  Future<Map<String, dynamic>?> getRuleCache(
    String cacheKey, {
    String? expectedFingerprint,
    Duration maxAge = const Duration(hours: 4),
  }) =>
      runWithDb((_) => _cacheAndSourceDao.getRuleCache(cacheKey,
          expectedFingerprint: expectedFingerprint, maxAge: maxAge));
  Future<void> clearRuleCache(String keyOrTitleOrRuleId) =>
      runWithDb((_) => _cacheAndSourceDao.clearRuleCache(keyOrTitleOrRuleId));
  Future<int> getRuleCacheCount() =>
      runWithDb((_) => _cacheAndSourceDao.getRuleCacheCount());
  Future<void> clearAllRuleCaches() =>
      runWithDb((_) => _cacheAndSourceDao.clearAllRuleCaches());

  Future<List<RuleSource>> getRuleSources() =>
      runWithDb((_) => _cacheAndSourceDao.getRuleSources());
  Future<RuleSource?> getActiveRuleSource() =>
      runWithDb((_) => _cacheAndSourceDao.getActiveRuleSource());
  Future<void> addRuleSource(RuleSource source) =>
      runWithDb((_) => _cacheAndSourceDao.addRuleSource(source));
  Future<void> updateRuleSource(RuleSource source) =>
      runWithDb((_) => _cacheAndSourceDao.updateRuleSource(source));
  Future<void> deleteRuleSource(String id) =>
      runWithDb((_) => _cacheAndSourceDao.deleteRuleSource(id));
  Future<void> setActiveRuleSource(String id) =>
      runWithDb((_) => _cacheAndSourceDao.setActiveRuleSource(id));
  Future<void> clearAllRuleSources() =>
      runWithDb((_) => _cacheAndSourceDao.clearAllRuleSources());
}
