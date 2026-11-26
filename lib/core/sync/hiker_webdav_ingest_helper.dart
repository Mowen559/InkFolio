import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../database/app_database.dart';
import '../market/export/hiker_archive_export_service.dart';
import '../market/import/hiker_archive_extract_utils.dart';
import 'sync_models.dart';
import 'webdav_restore_helper.dart';

/// 跨端 WebDAV 沙箱资产互通与原海阔 /hiker/ 单向自动迁入助手
class HikerWebDavIngestHelper {
  HikerWebDavIngestHelper._();

  static const Set<String> _allowedSandboxDirs = {'rules', 'data', 'data2', 'libs'};

  /// 上传 `.dcbackup` 伴侣归档至 WebDAV (`<remoteDir>/deepcloud_sync_latest.dcbackup`)
  /// 用于与 Electron 端共享完整沙箱文件 (`rules/`, `data/`, `libs/`)，原海阔不可恢复。
  static Future<bool> pushFullDcBackupCompanion(
    Dio dio,
    WebDavConfig config,
    Future<Response<dynamic>> Function(Dio dio, String url, List<int> bytes) putBinary,
    String Function(String baseUrl, String remoteDir, [String? file]) resolveUrl,
  ) async {
    Directory? tmpDir;
    try {
      tmpDir = await Directory.systemTemp.createTemp('dc_webdav_companion_');
      final tmpFile = p.join(tmpDir.path, 'deepcloud_sync_latest.dcbackup');
      final exportRes = await HikerArchiveExportService.instance.exportToFile(tmpFile);
      if (!exportRes.success) return false;
      final bytes = await File(tmpFile).readAsBytes();
      final targetUrl = resolveUrl(config.url, config.remoteDir, 'deepcloud_sync_latest.dcbackup');
      final res = await putBinary(dio, targetUrl, bytes);
      return res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204;
    } catch (e) {
      debugPrint('[HikerWebDavIngestHelper] 上传伴侣 .dcbackup 失败: $e');
      return false;
    } finally {
      if (tmpDir != null && await tmpDir.exists()) {
        try {
          await tmpDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 解码 Electron `.deepcloud.json.gz` 或明文 `.json` 快照，并归一化为 Flutter 快照结构
  static Map<String, dynamic>? decodeElectronGzOrJsonBytes(List<int> rawBytes) {
    if (rawBytes.isEmpty) return null;
    String jsonText;
    try {
      if (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b) {
        jsonText = utf8.decode(gzip.decode(rawBytes));
      } else {
        jsonText = utf8.decode(rawBytes);
      }
    } catch (_) {
      jsonText = utf8.decode(zlib.decode(rawBytes));
    }
    final decoded = jsonDecode(jsonText);
    return normalizeIncomingSnapshot(decoded);
  }

  /// 兼容 Electron 嵌套超集 `{ meta, data: { rules, hiker_history, hiker_favorite, hiker_play_progress, storage, sandbox_files, big_texts, fast_search } }`
  static Map<String, dynamic>? normalizeIncomingSnapshot(dynamic decoded) {
    Map<String, dynamic> raw;
    if (decoded is Map<String, dynamic>) {
      raw = decoded['data'] is Map ? Map<String, dynamic>.from(decoded['data'] as Map) : Map<String, dynamic>.from(decoded);
    } else if (decoded is Map) {
      final inner = decoded['data'];
      raw = inner is Map ? Map<String, dynamic>.from(inner) : Map<String, dynamic>.from(decoded);
    } else if (decoded is List) {
      return {'rules': decoded};
    } else {
      return null;
    }

    // 转换 Electron 对象形式的 storage -> Flutter 列表形式
    if (raw['storage'] is Map) {
      final list = <Map<String, dynamic>>[];
      (raw['storage'] as Map).forEach((k, v) {
        final key = k.toString();
        if (key.isEmpty) return;
        list.add({
          'storage_key': key,
          'storage_value': v is String ? v : jsonEncode(v),
        });
      });
      raw['storage'] = list;
    }

    // 转换 Electron hiker_history / hiker_play_progress -> history 列表
    if (raw['history'] == null && (raw['hiker_history'] is Map || raw['hiker_play_progress'] is Map)) {
      final byKey = <String, Map<String, dynamic>>{};
      void mergeMap(dynamic src) {
        if (src is! Map) return;
        for (final entry in src.values) {
          if (entry is! Map) continue;
          final payload = entry['payload'] is Map ? Map<String, dynamic>.from(entry['payload'] as Map) : Map<String, dynamic>.from(entry);
          final ruleTitle = (payload['rule_title'] ?? '').toString();
          final detailUrl = (payload['detail_url'] ?? payload['video_url'] ?? '').toString();
          if (ruleTitle.isEmpty && detailUrl.isEmpty) continue;
          final key = '$ruleTitle::$detailUrl';
          final prev = byKey[key] ?? <String, dynamic>{};
          byKey[key] = {
            ...prev,
            'rule_title': ruleTitle,
            'series_title': (payload['series_title'] ?? payload['video_title'] ?? prev['series_title'] ?? '').toString(),
            'episode_title': (payload['episode_title'] ?? prev['episode_title'] ?? '').toString(),
            'detail_url': detailUrl,
            'pic_url': (payload['pic_url'] ?? prev['pic_url'] ?? '').toString(),
            'progress': (payload['play_position'] ?? payload['progress'] ?? prev['progress'] ?? 0),
            'duration': (payload['duration'] ?? prev['duration'] ?? 0),
            'updated_at': (entry['updatedAt'] ?? prev['updated_at'] ?? DateTime.now().millisecondsSinceEpoch),
          };
        }
      }
      mergeMap(raw['hiker_history']);
      mergeMap(raw['hiker_play_progress']);
      raw['history'] = byKey.values.toList();
    }

    // 转换 Electron hiker_favorite -> favorites 列表
    if (raw['favorites'] == null && raw['hiker_favorite'] is Map) {
      final list = <Map<String, dynamic>>[];
      (raw['hiker_favorite'] as Map).forEach((syncId, entry) {
        if (entry is! Map) return;
        final payload = entry['payload'] is Map ? Map<String, dynamic>.from(entry['payload'] as Map) : Map<String, dynamic>.from(entry);
        final detailUrl = (payload['detail_url'] ?? payload['video_url'] ?? '').toString();
        final title = (payload['series_title'] ?? payload['video_title'] ?? payload['title'] ?? '').toString();
        if (title.isEmpty || detailUrl.isEmpty) return;
        list.add({
          'id': syncId.toString(),
          'rule_title': (payload['rule_title'] ?? '').toString(),
          'title': title,
          'detail_url': detailUrl,
          'pic_url': (payload['pic_url'] ?? '').toString(),
          'updated_at': entry['updatedAt'] ?? DateTime.now().millisecondsSinceEpoch,
        });
      });
      raw['favorites'] = list;
    }
    return raw;
  }

  /// 还原 Electron 快照内携带的沙箱文件 (`sandbox_files`), `big_texts`, `fast_search`
  static Future<int> restoreSupplementalAssets(
    Map<String, dynamic> snapshot, {
    String? sandboxRootOverride,
  }) async {
    int writtenFiles = 0;
    final sandboxFiles = snapshot['sandbox_files'];
    if (sandboxFiles is Map && sandboxFiles.isNotEmpty) {
      final rootDir = await HikerArchiveExtractUtils.resolveSandboxFilesRoot(override: sandboxRootOverride);
      final rootAbs = p.normalize(p.absolute(rootDir));
      for (final entry in sandboxFiles.entries) {
        final rel = entry.key.toString().replaceAll('\\', '/');
        final b64 = entry.value;
        if (b64 is! String || rel.isEmpty || rel.contains('\x00') || p.posix.isAbsolute(rel)) continue;
        final norm = p.posix.normalize(rel);
        if (norm == '..' || norm.startsWith('../')) continue;
        final top = norm.split('/').first;
        if (!_allowedSandboxDirs.contains(top)) continue;

        final outPath = p.normalize(p.joinAll([rootAbs, ...norm.split('/')]));
        if (!p.isWithin(rootAbs, outPath)) continue;
        try {
          final bytes = base64Decode(b64);
          final file = File(outPath);
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes, flush: true);
          writtenFiles += 1;
        } catch (_) {}
      }
    }

    final bigTexts = snapshot['big_texts'];
    if (bigTexts is Map) {
      for (final entry in bigTexts.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty) continue;
        await AppDatabase.instance.putVar('hiker_bigtext:$key', (entry.value ?? '').toString());
      }
    }

    final fastSearch = snapshot['fast_search'];
    if (fastSearch is List && fastSearch.isNotEmpty) {
      await AppDatabase.instance.putVar('hiker_fastsearch_items', jsonEncode(fastSearch));
    }
    return writtenFiles;
  }

  /// 单向探测并自动迁入原海阔世界 `/hiker/*.zip` WebDAV 备份（仅读入不回写 `/hiker/`）
  static Future<SyncResult?> ingestOriginalHikerFromWebDav(
    Dio dio,
    WebDavConfig config,
    String Function(String baseUrl, String remoteDir, [String? file]) resolveUrl, {
    String sourceDir = '/hiker',
    bool force = false,
    String? sandboxRootOverride,
  }) async {
    try {
      final dirUrl = resolveUrl(config.url, sourceDir);
      final propUrl = dirUrl.endsWith('/') ? dirUrl : '$dirUrl/';
      final listRes = await dio.request(
        propUrl,
        options: Options(method: 'PROPFIND', headers: {'Depth': '1'}),
      );
      if (listRes.statusCode != 200 && listRes.statusCode != 207) return null;

      final entries = WebDavRestoreHelper.parsePropfindXml(listRes.data?.toString() ?? '', dirUrl);
      final zipEntries = entries.where((e) {
        final lower = e.fileName.toLowerCase();
        return lower.endsWith('.zip') && !lower.endsWith('.dcbackup');
      }).toList();
      if (zipEntries.isEmpty) return null;

      final latest = zipEntries.first;
      final candidateKey = '${latest.fileName}:${latest.lastModified.millisecondsSinceEpoch}';
      final lastKey = await AppDatabase.instance.getVar('sys_hiker_webdav_last_key') ?? '';
      if (!force && lastKey == candidateKey) return null;

      final downloadUrl = resolveUrl(config.url, sourceDir, latest.fileName);
      final dlRes = await dio.get<List<int>>(
        downloadUrl,
        options: Options(responseType: ResponseType.bytes),
      );
      if (dlRes.statusCode != 200 || dlRes.data == null || dlRes.data!.isEmpty) return null;

      final res = await WebDavRestoreHelper.restoreFromZipBytes(
        dlRes.data!,
        latest.fileName,
        sandboxRootOverride: sandboxRootOverride,
      );
      if (res.success) {
        await AppDatabase.instance.putVar('sys_hiker_webdav_last_key', candidateKey);
      }
      return res;
    } catch (e) {
      debugPrint('[HikerWebDavIngestHelper] 检测原海阔 /hiker/ 备份异常: $e');
      return null;
    }
  }
}
