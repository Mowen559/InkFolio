import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';
import 'package:sqflite/sqflite.dart';
import '../database/app_database.dart';
import '../market/import/hiker_archive_import_service.dart';
import 'sync_models.dart';
import 'sync_storage_filter.dart';

/// WebDAV 快照数据清洗、字段对齐与海阔原生归档还原助手
class WebDavRestoreHelper {
  WebDavRestoreHelper._();

  /// 查询指定 SQLite 数据表的实际物理列集合 (不区分大小写比较)
  static Future<Set<String>> getTableColumns(DatabaseExecutor db, String tableName) async {
    try {
      final rows = await db.rawQuery('PRAGMA table_info($tableName)');
      return rows
          .map((r) => r['name']?.toString() ?? '')
          .where((name) => name.isNotEmpty)
          .toSet();
    } catch (e) {
      debugPrint('[WebDavRestoreHelper] 获取表 $tableName 字段失败: $e');
      return const <String>{};
    }
  }

  /// 校验 DeepApp 规则的 `source_json` 是否包含完整 `kind == "DeepApp"` / `app` / `pages` 结构
  static bool isValidDeepAppSourceJson(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return false;
    try {
      dynamic decoded = jsonDecode(trimmed);
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is! Map) return false;
      return decoded['kind'] == 'DeepApp' &&
          decoded['app'] is Map &&
          decoded['pages'] is Map &&
          (decoded['pages'] as Map).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// 判断原始规则映射是否声明为 DeepApp（`type=deep_app` 或 `url=deepapp://...`）
  static bool isDeclaredDeepAppRule(Map raw) {
    final type = (raw['type'] ?? '').toString().trim().toLowerCase();
    final url = (raw['url'] ?? '').toString().trim().toLowerCase();
    return type == 'deep_app' || url.startsWith('deepapp://');
  }

  /// 规则字段别名映射与清洗过滤 (杜绝 no column named 导致事务崩溃，并拦截残缺 DeepApp 快照腐蚀本机规则)
  static Map<String, dynamic>? cleanRuleItem(Map raw, Set<String> validCols) {
    try {
      final map = Map<String, dynamic>.from(raw);
      if (isDeclaredDeepAppRule(map)) {
        final rawSource = (map['source_json'] ?? map['sourceJson'])?.toString();
        if (!isValidDeepAppSourceJson(rawSource)) {
          debugPrint('[WebDavRestoreHelper] 跳过残缺 DeepApp 规则快照: ${map['title'] ?? map['id']} (缺少完整 kind=DeepApp / app / pages 载荷)');
          return null;
        }
      }

      // 1. 字段别名对齐
      if (map.containsKey('pre_rule') && !map.containsKey('preRule')) {
        map['preRule'] = map['pre_rule'];
      }
      if (map.containsKey('prerule') && !map.containsKey('preRule')) {
        map['preRule'] = map['prerule'];
      }
      if ((map['rule_group'] ?? '').toString().isEmpty) {
        final g = map['group'] ?? map['group_name'] ?? map['group_lpcolumn'];
        if (g != null && g.toString().isNotEmpty) map['rule_group'] = g;
      }
      if (map.containsKey('findRule') && !map.containsKey('find_rule')) {
        map['find_rule'] = map['findRule'];
      }
      if (map.containsKey('searchUrl') && !map.containsKey('search_url')) {
        map['search_url'] = map['searchUrl'];
      }
      if ((map['search_find'] ?? '').toString().isEmpty) {
        final sf = map['searchFind'] ?? map['searchfind'];
        if (sf != null) map['search_find'] = sf;
      }
      if (map.containsKey('detailFindRule') && !map.containsKey('detail_find_rule')) {
        map['detail_find_rule'] = map['detailFindRule'];
      }
      if (map.containsKey('sourceJson') && !map.containsKey('source_json')) {
        map['source_json'] = map['sourceJson'];
      }

      // 2. 核心字段保底
      final title = (map['title'] ?? map['name'] ?? '').toString().trim();
      if (title.isEmpty) return null;
      map['title'] = title;

      if ((map['id'] ?? '').toString().trim().isEmpty) {
        map['id'] = 'rule_${title.hashCode.abs()}_${DateTime.now().millisecondsSinceEpoch}';
      }

      // 3. 严格剔除 SQLite 表中不存在的多余列
      if (validCols.isNotEmpty) {
        map.removeWhere((key, _) => !validCols.contains(key));
      }
      return map;
    } catch (e) {
      debugPrint('[WebDavRestoreHelper] 清洗规则异常: $e');
      return null;
    }
  }

  /// 历史记录清洗 (去除原主键 ID 避免自增冲突，过滤未定义列)
  static Map<String, dynamic>? cleanHistoryItem(Map raw, Set<String> validCols) {
    try {
      final map = Map<String, dynamic>.from(raw);
      // 移除原自增主键，防止与本地现有主键冲突
      map.remove('id');

      final ruleTitle = (map['rule_title'] ?? '').toString().trim();
      final detailUrl = (map['detail_url'] ?? '').toString().trim();
      final seriesTitle = (map['series_title'] ?? '').toString().trim();
      if (ruleTitle.isEmpty && detailUrl.isEmpty && seriesTitle.isEmpty) {
        return null;
      }

      if (validCols.isNotEmpty) {
        map.removeWhere((key, _) => !validCols.contains(key));
      }
      return map;
    } catch (e) {
      return null;
    }
  }

  /// 存储键值对清洗 (过滤本机认证/设备私有键并强制将 storage_value 序列化为 TEXT)
  static Map<String, dynamic>? cleanStorageItem(Map raw, Set<String> validCols) {
    try {
      final map = Map<String, dynamic>.from(raw);
      final key = (map['storage_key'] ?? '').toString().trim();
      if (key.isEmpty || SyncStorageFilter.isLocalOnlyStorageKey(key)) return null;

      final val = map['storage_value'];
      map['storage_value'] = val == null ? '' : (val is String ? val : jsonEncode(val));

      if (validCols.isNotEmpty) {
        map.removeWhere((k, _) => !validCols.contains(k));
      }
      return map;
    } catch (e) {
      return null;
    }
  }

  /// 规则订阅源清洗 (兼容驼峰与下划线字段并过滤未定义列)
  static Map<String, dynamic>? cleanRuleSourceItem(Map raw, Set<String> validCols) {
    try {
      final map = Map<String, dynamic>.from(raw);
      final url = (map['url'] ?? '').toString().trim();
      if (url.isEmpty) return null;
      final name = (map['name'] ?? '').toString().trim();
      map['url'] = url;
      map['name'] = name.isNotEmpty ? name : '未命名规则源';
      if ((map['id'] ?? '').toString().trim().isEmpty) {
        map['id'] = 'src_${url.hashCode.abs()}';
      }
      final rawActive = map['is_active'] ?? map['isActive'];
      map['is_active'] = (rawActive == 1 || rawActive == true) ? 1 : 0;
      if (map['created_at'] == null && map['createdAt'] != null) {
        map['created_at'] = map['createdAt'];
      }
      map['created_at'] ??= DateTime.now().millisecondsSinceEpoch;
      if (validCols.isNotEmpty) {
        map.removeWhere((k, _) => !validCols.contains(k));
      }
      return map;
    } catch (e) {
      return null;
    }
  }

  /// 收藏清洗 (校验必要 ID 与标题)
  static Map<String, dynamic>? cleanFavoriteItem(Map raw, Set<String> validCols) {
    try {
      final map = Map<String, dynamic>.from(raw);
      final title = (map['title'] ?? '').toString().trim();
      final detailUrl = (map['detail_url'] ?? '').toString().trim();
      if (title.isEmpty || detailUrl.isEmpty) return null;

      if ((map['id'] ?? '').toString().trim().isEmpty) {
        map['id'] = 'fav_${title.hashCode.abs()}_${detailUrl.hashCode.abs()}';
      }

      if (validCols.isNotEmpty) {
        map.removeWhere((key, _) => !validCols.contains(key));
      }
      return map;
    } catch (e) {
      return null;
    }
  }

  /// 从海阔原生 ZIP 备份数据流中直接恢复 (利用 HikerArchiveImportService)
  static Future<SyncResult> restoreFromZipBytes(
    List<int> bytes,
    String fileName, {
    String? sandboxRootOverride,
    bool respectTombstones = true,
  }) async {
    Directory? tempDir;
    try {
      Directory appCache;
      try {
        appCache = await AppDirectoryResolver.resolveCacheDirectory();
      } catch (_) {
        appCache = Directory.systemTemp;
      }
      tempDir = await appCache.createTemp('webdav_zip_restore_');
      final zipFile = File(p.join(tempDir.path, fileName));
      await zipFile.writeAsBytes(bytes, flush: true);

      final res = respectTombstones
          ? await AppDatabase.instance.runWithoutChangeNotification(
              () => HikerArchiveImportService.instance.importFile(
                zipFile.path,
                sandboxRootOverride: sandboxRootOverride,
                respectTombstones: true,
              ),
            )
          : await HikerArchiveImportService.instance.importFile(
              zipFile.path,
              sandboxRootOverride: sandboxRootOverride,
              respectTombstones: false,
            );
      if (res.success) {
        return SyncResult(
          success: true,
          message: '海阔原生归档【$fileName】已成功恢复合流',
          ruleCount: res.importedRules.length,
          historyCount: res.historyCount,
          favoriteCount: res.favoriteCount,
        );
      } else {
        return SyncResult(
          success: false,
          message: '解析海阔归档【$fileName】失败: ${res.message}',
        );
      }
    } catch (e) {
      return SyncResult(
        success: false,
        message: '处理海阔压缩备份【$fileName】异常: $e',
      );
    } finally {
      if (tempDir != null && await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 解析 PROPFIND 响应 XML，提取支持的备份包（.json 与 .zip）按修改时间倒序排列
  static List<WebDavFileEntry> parsePropfindXml(String xml, String targetDir) {
    final entries = <WebDavFileEntry>[];
    final responseRegex = RegExp(r'<([a-zA-Z0-9_-]+:)?response\b[^>]*>([\s\S]*?)<\/\1?response>', caseSensitive: false);
    final hrefRegex = RegExp(r'<([a-zA-Z0-9_-]+:)?href\b[^>]*>(.*?)<\/\1?href>', caseSensitive: false);
    final modRegex = RegExp(r'<([a-zA-Z0-9_-]+:)?getlastmodified\b[^>]*>(.*?)<\/\1?getlastmodified>', caseSensitive: false);

    for (final match in responseRegex.allMatches(xml)) {
      final block = match.group(2) ?? '';
      final hrefMatch = hrefRegex.firstMatch(block);
      if (hrefMatch == null) continue;

      var href = Uri.decodeFull(hrefMatch.group(2)?.trim() ?? '');
      href = href.replaceFirst(RegExp(r'^https?:\/\/[^\/]+', caseSensitive: false), '');

      final fileName = href.replaceAll(RegExp(r'/+$'), '').split('/').last;
      if (fileName.isEmpty || (href.endsWith('/') && href.contains(targetDir))) continue;

      final lower = fileName.toLowerCase();
      // 忽略清单描述文件与非快照格式
      if (lower == 'manifest.json' || lower.startsWith('manifest_') || lower.startsWith('manifest.')) continue;
      if (!lower.endsWith('.json') && !lower.endsWith('.gz') && !lower.endsWith('.zip') && !lower.endsWith('.dcbackup')) continue;

      DateTime lastModified = DateTime.fromMillisecondsSinceEpoch(0);
      final modMatch = modRegex.firstMatch(block);
      if (modMatch != null) {
        try {
          lastModified = HttpDate.parse(modMatch.group(2)!.trim());
        } catch (_) {}
      }
      entries.add(WebDavFileEntry(fileName: fileName, path: href, lastModified: lastModified));
    }

    entries.sort((a, b) => b.lastModified.compareTo(a.lastModified));
    return entries;
  }
}

class WebDavFileEntry {
  final String fileName;
  final String path;
  final DateTime lastModified;

  const WebDavFileEntry({
    required this.fileName,
    required this.path,
    required this.lastModified,
  });
}
