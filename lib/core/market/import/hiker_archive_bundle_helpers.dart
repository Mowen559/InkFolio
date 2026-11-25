import 'dart:convert';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../rule_merge_strategy.dart';
import 'hiker_archive_extract_utils.dart';

/// 海阔压缩包资源复制、嵌套解压、SharedPrefs 与 user_data.json 迁移辅助器
class HikerArchiveBundleHelpers {
  HikerArchiveBundleHelpers._();

  /// 批量合并并持久化规则列表
  static Future<List<HikerRule>> mergeAndPersistRules(List<HikerRule> incomingList) async {
    final mergedRules = <HikerRule>[];
    for (final incoming in incomingList) {
      final existing = await AppDatabase.instance.getRuleByTitle(incoming.title);
      final merged = RuleMergeStrategy.merge(incoming: incoming, existing: existing);
      await AppDatabase.instance.insertOrUpdateRule(merged);
      mergedRules.add(merged);
    }
    return mergedRules;
  }

  /// 查找并安全解压指定名称的嵌套压缩包（如 rules.zip / data.zip / libs.zip）
  static Future<int> extractNamedNestedZips(
    String searchDir,
    String zipFileName,
    String targetDir,
    List<String> warnings,
  ) async {
    final matches = await HikerArchiveExtractUtils.findFilesRecursive(
      searchDir,
      (_, lower) => lower == zipFileName.toLowerCase(),
    );
    int total = 0;
    for (final z in matches) {
      try {
        total += await HikerArchiveExtractUtils.extractZipFileToDir(z.path, targetDir);
      } catch (e) {
        warnings.add('解压 $zipFileName 失败: $e');
      }
    }
    return total;
  }

  /// 拷贝解压目录内直放的 rules / data / data2 / libs / hk_files 沙箱资源
  static Future<int> copyDirectAssetFolders(String rootDir, String sandboxRoot) async {
    int copied = 0;
    final pairs = <(String, String)>[
      (p.join(rootDir, 'rules'), p.join(sandboxRoot, 'rules')),
      (p.join(rootDir, 'hk_files', 'rules'), p.join(sandboxRoot, 'rules')),
      (p.join(rootDir, 'data'), p.join(sandboxRoot, 'data')),
      (p.join(rootDir, 'hk_files', 'data'), p.join(sandboxRoot, 'data')),
      (p.join(rootDir, 'data2'), p.join(sandboxRoot, 'data2')),
      (p.join(rootDir, 'libs'), p.join(sandboxRoot, 'libs')),
      (p.join(rootDir, 'hk_files', 'libs'), p.join(sandboxRoot, 'libs')),
    ];
    for (final (src, dst) in pairs) {
      copied += await HikerArchiveExtractUtils.copyDirectoryContents(src, dst);
    }
    return copied;
  }

  /// 导入 shared_prefs.zip 或 shared_prefs/ 目录下的 JSON / Android XML 偏好变量
  static Future<int> importSharedPrefs(String extractedDir, List<String> warnings) async {
    int imported = 0;
    final prefsDir = p.join(extractedDir, '_unpacked_shared_prefs');
    final nestedCount = await extractNamedNestedZips(
      extractedDir,
      'shared_prefs.zip',
      prefsDir,
      warnings,
    );

    final candidateDirs = <String>[
      if (nestedCount > 0) prefsDir,
      p.join(extractedDir, 'shared_prefs'),
    ];
    for (final dirPath in candidateDirs) {
      final files = await HikerArchiveExtractUtils.findFilesRecursive(
        dirPath,
        (_, lower) => lower.endsWith('.json') || lower.endsWith('.xml'),
      );
      for (final file in files) {
        try {
          final entries = await HikerArchiveExtractUtils.parseSharedPrefsFile(file);
          for (final kv in entries.entries) {
            await AppDatabase.instance.putVar(kv.key, kv.value);
            imported++;
          }
        } catch (e) {
          warnings.add('解析配置 ${p.basename(file.path)} 失败: $e');
        }
      }
    }
    return imported;
  }

  /// 导入 DeepCloud PC 备份包中的 user_data.json（历史足迹与追剧收藏）
  static Future<(int historyCount, int favoriteCount)> importUserDataJson(
    String extractedDir,
    List<String> warnings,
  ) async {
    int historyCount = 0;
    int favoriteCount = 0;
    final userDataFiles = await HikerArchiveExtractUtils.findFilesRecursive(
      extractedDir,
      (_, lower) => lower == 'user_data.json',
    );
    if (userDataFiles.isEmpty) return (0, 0);

    try {
      final decoded = jsonDecode(await userDataFiles.first.readAsString());
      if (decoded is! Map) return (0, 0);

      if (decoded['history'] is List) {
        for (final item in decoded['history'] as List) {
          if (item is! Map) continue;
          final videoUrl = item['video_url']?.toString().trim() ?? '';
          final detailUrl = item['source_url']?.toString().trim() ?? '';
          if (videoUrl.isEmpty && detailUrl.isEmpty) continue;
          await AppDatabase.instance.recordHistory(
            ruleTitle: item['rule_title']?.toString() ?? '备份导入',
            seriesTitle: item['video_title']?.toString() ?? item['title']?.toString() ?? '',
            episodeTitle: item['episode_title']?.toString() ?? '',
            detailUrl: detailUrl,
            videoUrl: videoUrl.isNotEmpty ? videoUrl : detailUrl,
            picUrl: item['pic_url']?.toString(),
            progress: (item['play_position'] as num?)?.toInt() ?? 0,
          );
          historyCount++;
        }
      }

      if (decoded['collections'] is List) {
        for (final item in decoded['collections'] as List) {
          if (item is! Map) continue;
          final detailUrl =
              item['source_url']?.toString().trim() ?? item['video_url']?.toString().trim() ?? '';
          final title =
              item['video_title']?.toString().trim() ?? item['title']?.toString().trim() ?? '';
          if (detailUrl.isEmpty && title.isEmpty) continue;
          final ruleTitle = item['rule_title']?.toString() ?? '备份导入';
          await AppDatabase.instance.addFavorite(
            id: HikerRule.generateStableId('$ruleTitle|$detailUrl|$title'),
            ruleTitle: ruleTitle,
            title: title.isNotEmpty ? title : detailUrl,
            detailUrl: detailUrl,
            picUrl: item['pic_url']?.toString(),
          );
          favoriteCount++;
        }
      }
    } catch (e) {
      warnings.add('导入 user_data.json 失败: $e');
    }
    return (historyCount, favoriteCount);
  }
}
