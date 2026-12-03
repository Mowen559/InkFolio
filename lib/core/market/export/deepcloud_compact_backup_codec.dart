import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../sync/sync_storage_filter.dart';
import '../import/deepcloud_backup_bundle_reader.dart';
import '../import/hiker_archive_import_service.dart';
import '../import/hiker_archive_models.dart';

class CompactBackupEncodeResult {
  final Uint8List gzipBytes;
  final int rawJsonBytes;
  final int ruleCount;
  final int ruleSourceCount;
  final int historyCount;
  final int favoriteCount;
  final int varCount;

  const CompactBackupEncodeResult({
    required this.gzipBytes,
    required this.rawJsonBytes,
    required this.ruleCount,
    required this.ruleSourceCount,
    required this.historyCount,
    required this.favoriteCount,
    required this.varCount,
  });
}

/// 墨海紧凑空间最大化备份编解码器：
/// 去重冗余别名、裁剪空字段、过滤运行态临时缓存并使用单层 GZIP Lv.9 最高压缩比打包
class DeepCloudCompactBackupCodec {
  DeepCloudCompactBackupCodec._();

  static const Set<String> _excludedPrefKeys = {
    'cloud_token',
    'cloud_refresh_token',
    'cloud_user_info',
    'webdav_config',
    'hiker_fastsearch_items',
  };

  static const List<String> _excludedPrefPrefixes = [
    '__system_',
    'hiker_bigtext:',
    'hiker_file_cache:',
    'webview_',
  ];

  static bool _shouldIncludeVar(String key) {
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

  /// 构建极限去重裁剪 + GZIP Lv.9 单层高压缩全量备份载荷（适配 5MB 规则云空间）
  static Future<CompactBackupEncodeResult> encodeCurrentDatabaseGzip() async {
    final rules = await AppDatabase.instance.getAllRules();
    final ruleSources = await AppDatabase.instance.getRuleSources();
    final history = await AppDatabase.instance.getHistoryList(limit: 3000);
    final favorites = await AppDatabase.instance.getAllFavorites();
    final allVars = await AppDatabase.instance.getAllVars();

    final compactRules = rules.map(_compactRule).toList();
    final compactSources = ruleSources.map((s) {
      return <String, dynamic>{
        'id': s.id,
        'name': s.name,
        'url': s.url,
        if (s.description != null && s.description!.trim().isNotEmpty) 'description': s.description!.trim(),
        if (s.isActive) 'is_active': 1,
        'created_at': s.createdAt,
      };
    }).toList();

    final compactHistory = <Map<String, dynamic>>[];
    for (final row in history) {
      final detailUrl = row['detail_url']?.toString().trim() ?? '';
      final videoUrl = row['video_url']?.toString().trim() ?? '';
      if (detailUrl.isEmpty && videoUrl.isEmpty) continue;
      final item = <String, dynamic>{
        if ((row['rule_title']?.toString() ?? '').isNotEmpty) 'rule_title': row['rule_title'],
        if ((row['series_title']?.toString() ?? '').isNotEmpty) 'series_title': row['series_title'],
        if ((row['episode_title']?.toString() ?? '').isNotEmpty) 'episode_title': row['episode_title'],
        if (detailUrl.isNotEmpty) 'detail_url': detailUrl,
        if (videoUrl.isNotEmpty && videoUrl != detailUrl) 'video_url': videoUrl,
        if ((row['pic_url']?.toString() ?? '').isNotEmpty) 'pic_url': row['pic_url'],
        if ((row['media_type']?.toString() ?? '').isNotEmpty) 'media_type': row['media_type'],
        if ((row['progress'] as num?)?.toInt() != null && (row['progress'] as num).toInt() > 0)
          'progress': (row['progress'] as num).toInt(),
        if ((row['duration'] as num?)?.toInt() != null && (row['duration'] as num).toInt() > 0)
          'duration': (row['duration'] as num).toInt(),
        if (row['update_time'] != null) 'update_time': row['update_time'],
      };
      compactHistory.add(item);
    }

    final compactFavs = <Map<String, dynamic>>[];
    for (final row in favorites) {
      final detailUrl = row['detail_url']?.toString().trim() ?? '';
      final title = row['title']?.toString().trim() ?? '';
      if (detailUrl.isEmpty && title.isEmpty) continue;
      compactFavs.add({
        if ((row['rule_title']?.toString() ?? '').isNotEmpty) 'rule_title': row['rule_title'],
        if (title.isNotEmpty) 'title': title,
        if (detailUrl.isNotEmpty) 'detail_url': detailUrl,
        if ((row['pic_url']?.toString() ?? '').isNotEmpty) 'pic_url': row['pic_url'],
        if (row['create_time'] != null) 'create_time': row['create_time'],
      });
    }

    final prefs = <String, String>{};
    allVars.forEach((k, v) {
      if (_shouldIncludeVar(k) && v.isNotEmpty) {
        prefs[k] = v;
      }
    });

    final snapshot = <String, dynamic>{
      'format': 'deepcloud-compact-backup-v2',
      'exportedAt': DateTime.now().toIso8601String(),
      'rules': compactRules,
      if (compactSources.isNotEmpty) 'ruleSources': compactSources,
      if (compactHistory.isNotEmpty) 'history': compactHistory,
      if (compactFavs.isNotEmpty) 'collections': compactFavs,
      if (prefs.isNotEmpty) 'prefs': prefs,
    };

    final rawBytes = utf8.encode(jsonEncode(snapshot));
    final gzipBytes = Uint8List.fromList(GZipCodec(level: 9).encode(rawBytes));
    debugPrint(
      '[CompactBackupCodec] 原始 JSON=${rawBytes.length} B -> GZIP Lv.9=${gzipBytes.length} B '
      '(节省 ${rawBytes.isEmpty ? 0 : ((1 - gzipBytes.length / rawBytes.length) * 100).toStringAsFixed(1)}%)',
    );
    return CompactBackupEncodeResult(
      gzipBytes: gzipBytes,
      rawJsonBytes: rawBytes.length,
      ruleCount: compactRules.length,
      ruleSourceCount: compactSources.length,
      historyCount: compactHistory.length,
      favoriteCount: compactFavs.length,
      varCount: prefs.length,
    );
  }

  /// 对测试友好的纯函数裁剪器
  static Map<String, dynamic> _compactRule(HikerRule rule) {
    final full = rule.toMap();
    final out = <String, dynamic>{};
    full.forEach((key, value) {
      if (value == null) return;
      if (value is String && value.isEmpty) return;
      if (key == 'source_json' && !rule.isDeepApp) return;
      if (key == 'col_type' && value == 'movie_3') return;
      if (key == 'version' && value == '1.0.0') return;
      if (key == 'rule_group' && value == '默认') return;
      out[key] = value;
    });
    return out;
  }

  /// 从云端拉取到的全量备份恢复入库（兼容 BACKUP_JSON / DCBKV2_BASE64 / ZIP_BASE64）
  static Future<HikerArchiveImportResult> restoreFromPull({
    required String contentFormat,
    String? contentText,
    String? contentBase64,
  }) async {
    if (contentFormat == 'ZIP_BASE64') {
      if (contentBase64 == null || contentBase64.isEmpty) {
        return const HikerArchiveImportResult(success: false, message: '云端备份 ZIP 内容为空');
      }
      final tempDir = await Directory.systemTemp.createTemp('dc_cloud_zip_restore_');
      final zipFile = File(p.join(tempDir.path, 'cloud_backup.zip'));
      try {
        await zipFile.writeAsBytes(base64Decode(contentBase64), flush: true);
        return await HikerArchiveImportService.instance.importFile(zipFile.path);
      } finally {
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }

    Map<dynamic, dynamic> decoded;
    if (contentFormat == 'GZIP_BASE64') {
      final b64 = (contentBase64 ?? '').trim();
      if (b64.isEmpty) {
        return const HikerArchiveImportResult(success: false, message: '云端备份压缩数据为空，请稍后重试');
      }
      final rawBytes = Uint8List.fromList(gzip.decode(base64Decode(b64)));
      decoded = _decodeRawBackupBytes(rawBytes);
    } else if (contentFormat == 'DCBKV2_BASE64') {
      final b64 = (contentBase64 ?? '').trim();
      if (b64.isEmpty) {
        return const HikerArchiveImportResult(success: false, message: '云端紧凑备份数据为空，请稍后重试');
      }
      final rawBytes = base64Decode(b64);
      decoded = _decodeRawBackupBytes(rawBytes);
    } else {
      final rawText = (contentText ?? '').trim();
      if (rawText.isEmpty) {
        return const HikerArchiveImportResult(success: false, message: '云端备份正文为空或直链拉取未完成，请稍后重试');
      }
      final parsed = jsonDecode(rawText);
      if (parsed is! Map) {
        return const HikerArchiveImportResult(success: false, message: '云端备份格式异常：根节点不是有效对象');
      }
      decoded = parsed;
    }

    final (rules, histCount, favCount, assets, vars) =
        await DeepCloudBackupBundleReader.importFromDecodedMap(decoded);
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.deepcloudFullBackup,
      message: '已从云空间合并还原全量规则与备份数据',
      importedRules: rules,
      historyCount: histCount,
      favoriteCount: favCount,
      assetFileCount: assets,
      varCount: vars,
    );
  }

  static Map<dynamic, dynamic> _decodeRawBackupBytes(Uint8List rawBytes) {
    const magic = <int>[0x44, 0x43, 0x42, 0x4B, 0x56, 0x32, 0x30, 0x31]; // DCBKV201
    if (rawBytes.length > magic.length) {
      var hasMagic = true;
      for (var i = 0; i < magic.length; i++) {
        if (rawBytes[i] != magic[i]) {
          hasMagic = false;
          break;
        }
      }
      if (hasMagic) {
        return jsonDecode(utf8.decode(zlib.decode(rawBytes.sublist(magic.length)))) as Map;
      }
    }
    return jsonDecode(utf8.decode(rawBytes)) as Map;
  }
}
