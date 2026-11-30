import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../sync/sync_storage_filter.dart';
import '../import/hiker_archive_extract_utils.dart';

/// 墨海云笈专属全量备份导出结果
class HikerBackupExportResult {
  final bool success;
  final String? filePath;
  final String? error;
  final int ruleCount;
  final int assetCount;
  final int historyCount;
  final int favoriteCount;
  final int prefCount;
  final int byteSize;
  final String format;

  const HikerBackupExportResult({
    required this.success,
    this.filePath,
    this.error,
    this.ruleCount = 0,
    this.assetCount = 0,
    this.historyCount = 0,
    this.favoriteCount = 0,
    this.prefCount = 0,
    this.byteSize = 0,
    this.format = 'deepcloud-full-backup-v2',
  });
}

/// 墨海云笈专属单向全量备份导出服务 (`.dcbackup`)
///
/// 采用专有 `deepcloud-full-backup-v2` 归档规范：
/// 1. 仅限墨海云笈移动端与桌面端之间无损互导；
/// 2. 彻底剥离原版海阔 `hiker_*.db` / `rules.zip` / `data.zip` / `shared_prefs.zip` 结构，
///    确保原版海阔无法导入或恢复墨海云笈的完整数据。
class HikerArchiveExportService {
  static final HikerArchiveExportService instance = HikerArchiveExportService._();
  HikerArchiveExportService._();

  static const String deepCloudBackupFormat = 'deepcloud-full-backup-v2';
  static const List<int> snapshotMagic = <int>[0x44, 0x43, 0x42, 0x4B, 0x56, 0x32, 0x30, 0x31]; // DCBKV201

  static const Set<String> _excludedPrefKeys = {
    'sysUa',
    'sync_device_id',
  };

  static const List<String> _excludedPrefPrefixes = [
    'danmaku_match_cache_v1:',
    'lyric_match_cache_v1:',
    '__rule_cache__',
    'play_pos:',
    'last_delta_sync_',
  ];

  /// 生成墨海云笈专属全量备份默认文件名 (`deepcloud_backup_YYYYMMDD.dcbackup`)
  static String buildDefaultBackupFileName([DateTime? now]) {
    final dt = now ?? DateTime.now();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return 'deepcloud_backup_$y$m$d.dcbackup';
  }

  /// 判断变量键是否应纳入备份（排除设备临时缓存与本机认证凭据）
  static bool shouldExportPrefKey(String rawKey) {
    final key = rawKey.trim();
    if (key.isEmpty ||
        _excludedPrefKeys.contains(key) ||
        SyncStorageFilter.isLocalOnlyStorageKey(key)) {
      return false;
    }
    for (final prefix in _excludedPrefPrefixes) {
      if (key.startsWith(prefix)) return false;
    }
    return true;
  }

  /// 导出墨海云笈专属全量备份 `.dcbackup` 至指定路径
  Future<HikerBackupExportResult> exportToFile(
    String targetBackupPath, {
    String? sandboxRootOverride,
  }) async {
    try {
      final rules = await AppDatabase.instance.getAllRules();
      final ruleTimestampMap = <String, Map<String, int>>{};
      try {
        final rawRows = await AppDatabase.instance.runWithDb(
          (db) => db.query('hk_rules', columns: ['id', 'title', 'updated_at', 'create_time']),
        );
        for (final row in rawRows) {
          final ts = {
            'updated_at': (row['updated_at'] as num?)?.toInt() ?? 0,
            'create_time': (row['create_time'] as num?)?.toInt() ?? 0,
          };
          final id = row['id']?.toString() ?? '';
          final title = row['title']?.toString() ?? '';
          if (id.isNotEmpty) ruleTimestampMap[id] = ts;
          if (title.isNotEmpty) ruleTimestampMap['title:$title'] = ts;
        }
      } catch (_) {}
      final ruleSources = await AppDatabase.instance.getRuleSources();
      final history = await AppDatabase.instance.getHistoryList(limit: 5000);
      final favorites = await AppDatabase.instance.getAllFavorites();
      final allVars = await AppDatabase.instance.getAllVars();
      final sandboxRoot = await HikerArchiveExtractUtils.resolveSandboxFilesRoot(
        override: sandboxRootOverride,
      );

      final prefsMap = <String, String>{};
      final bigTexts = <String, String>{};
      dynamic fastSearch;
      for (final entry in allVars.entries) {
        if (entry.key.startsWith('hiker_bigtext:')) {
          final btKey = entry.key.substring('hiker_bigtext:'.length);
          if (btKey.isNotEmpty) bigTexts[btKey] = entry.value;
          continue;
        }
        if (entry.key == 'hiker_fastsearch_items') {
          try {
            fastSearch = jsonDecode(entry.value);
          } catch (_) {}
        }
        if (!shouldExportPrefKey(entry.key)) continue;
        prefsMap[entry.key] = entry.value;
      }

      final tombstones = await AppDatabase.instance.exportAllTombstones();
      final archive = Archive();

      // 1. 打包压缩二进制快照 `payload.dcsnap`（magic + zlib JSON）
      final snapshotPayload = {
        'format': deepCloudBackupFormat,
        'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
        'rules': rules.map((r) {
          final m = _ruleToExportJson(r);
          final ts = ruleTimestampMap[r.id] ?? ruleTimestampMap['title:${r.title}'];
          if (ts != null) {
            m['updated_at'] = ts['updated_at'] ?? 0;
            m['create_time'] = ts['create_time'] ?? 0;
          }
          return m;
        }).toList(),
        'ruleSources': ruleSources.map((s) => s.toMap()).toList(),
        'history': history.map(_historyToExportJson).toList(),
        'collections': favorites.map(_favoriteToExportJson).toList(),
        'prefs': prefsMap,
        'bigTexts': bigTexts,
        'tombstones': tombstones,
        if (fastSearch != null) 'fastSearch': fastSearch,
      };
      final compressedPayload = zlib.encode(utf8.encode(jsonEncode(snapshotPayload)));
      final snapBytes = <int>[...snapshotMagic, ...compressedPayload];
      archive.addFile(ArchiveFile('payload.dcsnap', snapBytes.length, snapBytes));

      // 2. 打包专属沙箱目录至 `dc_vfs/{rules,data,data2,libs}/`（不生成原版海阔的 rules.zip/data.zip/libs.zip）
      int assetCount = 0;
      for (final subDir in const ['rules', 'data', 'data2', 'libs']) {
        assetCount += await _addDirectoryUnderVfs(
          archive,
          p.join(sandboxRoot, subDir),
          'dc_vfs/$subDir',
        );
      }

      // 3. 写入专属清单元数据 `deepcloud_manifest.json`
      final manifestBytes = utf8.encode(
        const JsonEncoder.withIndent('  ').convert({
          'format': deepCloudBackupFormat,
          'app': 'deepcloud',
          'brand': '墨海云笈',
          'version': 2,
          'platform': 'flutter',
          'hikerCompatibleRestore': false,
          'exportedAt': DateTime.now().toUtc().toIso8601String(),
          'counts': {
            'rules': rules.length,
            'ruleSources': ruleSources.length,
            'history': history.length,
            'favorites': favorites.length,
            'prefs': prefsMap.length,
            'bigTexts': bigTexts.length,
            'assets': assetCount,
          },
        }),
      );
      archive.addFile(ArchiveFile('deepcloud_manifest.json', manifestBytes.length, manifestBytes));

      final encoded = ZipEncoder().encode(archive);
      if (encoded == null) {
        return const HikerBackupExportResult(success: false, error: '墨海云笈备份归档编码失败');
      }

      final outFile = File(targetBackupPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(encoded, flush: true);

      return HikerBackupExportResult(
        success: true,
        filePath: outFile.path,
        format: deepCloudBackupFormat,
        ruleCount: rules.length,
        assetCount: assetCount,
        historyCount: history.length,
        favoriteCount: favorites.length,
        prefCount: prefsMap.length,
        byteSize: encoded.length,
      );
    } catch (e) {
      return HikerBackupExportResult(success: false, error: '$e');
    }
  }

  static Future<int> _addDirectoryUnderVfs(
    Archive archive,
    String dirPath,
    String vfsPrefix,
  ) async {
    int count = 0;
    final dir = Directory(dirPath);
    if (!await dir.exists()) return 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is Link || entity is! File) continue;
      final relNative = p.relative(entity.path, from: dir.path);
      final relPosix = p.posix.joinAll(p.split(relNative));
      if (relPosix.isEmpty || relPosix.startsWith('..')) continue;
      final bytes = await entity.readAsBytes();
      archive.addFile(ArchiveFile('$vfsPrefix/$relPosix', bytes.length, bytes));
      count++;
    }
    return count;
  }

  static Map<String, dynamic> _ruleToExportJson(HikerRule rule) {
    final verMatch = RegExp(r'\d+').firstMatch(rule.version);
    return {
      'id': rule.id,
      'title': rule.title,
      'author': rule.author,
      'version': verMatch != null ? int.tryParse(verMatch.group(0)!) ?? 0 : 0,
      'url': rule.url,
      'col_type': rule.colType,
      'type': rule.type ?? '',
      'class_name': rule.className ?? '',
      'class_url': rule.classUrl ?? '',
      'find_rule': rule.findRule ?? '',
      'search_url': rule.searchUrl ?? '',
      'searchFind': rule.searchFind ?? '',
      'detail_find_rule': rule.detailFindRule ?? '',
      'sdetail_find_rule': rule.sdetailFindRule ?? '',
      'preRule': rule.preRule ?? '',
      'pages': rule.pages ?? '',
      'icon': rule.icon ?? '',
      'group': rule.group ?? '默认',
      'ua': rule.ua ?? '',
      if (rule.sourceJson != null && rule.sourceJson!.isNotEmpty) 'source_json': rule.sourceJson,
    };
  }

  static Map<String, dynamic> _historyToExportJson(Map<String, dynamic> row) => {
        'rule_title': row['rule_title']?.toString() ?? '',
        'series_title': row['series_title']?.toString() ?? '',
        'video_title': row['series_title']?.toString() ?? '',
        'episode_title': row['episode_title']?.toString() ?? '',
        'detail_url': row['detail_url']?.toString() ?? '',
        'source_url': row['detail_url']?.toString() ?? '',
        'video_url': row['video_url']?.toString() ?? '',
        'pic_url': row['pic_url']?.toString() ?? '',
        'media_type': row['media_type']?.toString() ?? '',
        'play_position': (row['progress'] as num?)?.toInt() ?? 0,
        'duration': (row['duration'] as num?)?.toInt() ?? 0,
        'extra_json': row['extra_json']?.toString() ?? '',
        'update_time': (row['update_time'] as num?)?.toInt() ?? 0,
      };

  static Map<String, dynamic> _favoriteToExportJson(Map<String, dynamic> fav) => {
        'rule_title': fav['rule_title']?.toString() ?? '',
        'video_title': fav['title']?.toString() ?? '',
        'title': fav['title']?.toString() ?? '',
        'detail_url': fav['detail_url']?.toString() ?? '',
        'source_url': fav['detail_url']?.toString() ?? '',
        'video_url': fav['detail_url']?.toString() ?? '',
        'pic_url': fav['pic_url']?.toString() ?? '',
        'create_time': (fav['create_time'] as num?)?.toInt() ?? 0,
      };
}
