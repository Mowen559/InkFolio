import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../rule_import_service.dart';
import 'hiker_archive_bundle_helpers.dart';
import 'hiker_archive_extract_utils.dart';
import 'hiker_archive_models.dart';
import 'hiker_sqlite_backup_reader.dart';

/// 海阔视界小程序包与完整备份压缩包全能导入服务
///
/// 统一兼容：
/// 1. 单小程序包（`*.hk小程序.zip`、`*.hkzip`，含 `rule.json` + `require.json` + `libs.zip` + `data.zip` + `data2.zip`）
/// 2. 小程序合集包（`*.hk合集.zip`、`*.hkpkg`，递归导入内部小程序包与规则文件）
/// 3. 完整备份压缩包（`hikerV*.zip` / `*.zip`，含 `hiker_*.db` + `rules.zip` + `data.zip` + `libs.zip` + `shared_prefs.zip`）
/// 4. 独立 SQLite 备份库（`hiker_*.db` / `hiker.db`）
/// 5. 跨端 JSON 全量备份包（`rules.json` + `user_data.json` + `shared_prefs/` + `hk_files/`）
/// 6. 规则文本文件（`*.hiker`、`*.hiker..bin`、`*.json`、`*.txt`）
class HikerArchiveImportService {
  HikerArchiveImportService._();
  static final HikerArchiveImportService instance = HikerArchiveImportService._();

  Future<HikerArchiveImportResult> importFile(
    String filePath, {
    String? sandboxRootOverride,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const HikerArchiveImportResult(success: false, message: '所选文件不存在或已被移除');
    }

    try {
      final signature = await HikerArchiveExtractUtils.detectFileSignature(filePath);
      final lowerName = p.basename(filePath).toLowerCase();

      if (signature == HikerFileSignature.sqlite ||
          (lowerName.endsWith('.db') && signature != HikerFileSignature.zip)) {
        final summary = await HikerSqliteBackupReader.importFromSqliteFile(filePath);
        await _finalizeImport(summary.importedRules, activateFirst: summary.importedRules.length == 1);
        return HikerArchiveImportResult(
          success: summary.importedRules.isNotEmpty ||
              summary.historyCount > 0 ||
              summary.favoriteCount > 0,
          kind: HikerArchiveKind.sqliteDatabase,
          message: '海阔备份数据库导入完成',
          importedRules: summary.importedRules,
          historyCount: summary.historyCount,
          favoriteCount: summary.favoriteCount,
          varCount: summary.varCount,
          warnings: summary.warnings,
        );
      }

      if (signature == HikerFileSignature.zip ||
          lowerName.endsWith('.zip') ||
          lowerName.endsWith('.hkzip') ||
          lowerName.endsWith('.hkpkg')) {
        return await _importZipArchive(filePath, sandboxRootOverride: sandboxRootOverride);
      }

      return await _importRuleTextFile(filePath);
    } catch (e) {
      debugPrint('[HikerArchiveImportService] 导入失败: $e');
      return HikerArchiveImportResult(success: false, message: '文件导入失败: $e');
    }
  }

  Future<HikerArchiveImportResult> _importRuleTextFile(String filePath) async {
    final raw = (await File(filePath).readAsString()).replaceFirst('\uFEFF', '').trim();
    if (raw.isEmpty) {
      return const HikerArchiveImportResult(success: false, message: '规则文件内容为空');
    }
    final res = await RuleImportService.instance.parseAndImport(raw);
    return HikerArchiveImportResult(
      success: res.success,
      kind: HikerArchiveKind.ruleTextFile,
      message: res.message,
      importedRules: res.rules,
    );
  }

  Future<HikerArchiveImportResult> _importZipArchive(
    String zipPath, {
    String? sandboxRootOverride,
    int depth = 0,
  }) async {
    if (depth > 3) {
      return const HikerArchiveImportResult(success: false, message: '压缩包嵌套层级过深，已中止导入');
    }

    final sandboxRoot =
        await HikerArchiveExtractUtils.resolveSandboxFilesRoot(override: sandboxRootOverride);
    final tempDir = await Directory.systemTemp.createTemp('hiker_archive_import_');
    try {
      await HikerArchiveExtractUtils.extractZipFileToDir(zipPath, tempDir.path);

      // 1. 优先识别海阔完整备份压缩包（含 hiker_*.db / *.db）
      final dbFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower.endsWith('.db'),
      );
      if (dbFiles.isNotEmpty) {
        final primaryDb = dbFiles.firstWhere(
          (f) => RegExp(r'^hiker.*\.db$', caseSensitive: false).hasMatch(p.basename(f.path)),
          orElse: () => dbFiles.first,
        );
        return await _importFullHikerBackup(tempDir.path, primaryDb.path, sandboxRoot);
      }

      // 2. 识别单小程序包（*.hk小程序.zip / *.hkzip，含 rule.json）
      final ruleJsonFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower == 'rule.json',
      );
      if (ruleJsonFiles.length == 1) {
        return await _importSingleHkZipPackage(
          tempDir.path,
          ruleJsonFiles.first,
          sandboxRoot,
          activateRule: depth == 0,
        );
      }

      // 3. 识别跨端 JSON 全量备份包（含 rules.json）
      final rulesJsonFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower == 'rules.json',
      );
      if (rulesJsonFiles.isNotEmpty) {
        return await _importJsonBackupBundle(tempDir.path, rulesJsonFiles.first, sandboxRoot);
      }

      // 4. 识别小程序合集包（*.hk合集.zip / *.hkpkg，或多规则压缩包）
      return await _importCollectionPackage(
        tempDir.path,
        sandboxRoot,
        sandboxRootOverride: sandboxRootOverride,
        depth: depth,
      );
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<HikerArchiveImportResult> _importFullHikerBackup(
    String extractedDir,
    String dbPath,
    String sandboxRoot,
  ) async {
    final sqlSummary = await HikerSqliteBackupReader.importFromSqliteFile(dbPath);
    final warnings = List<String>.from(sqlSummary.warnings);
    int assets = 0;

    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      extractedDir, 'rules.zip', p.join(sandboxRoot, 'rules'), warnings,
    );
    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      extractedDir, 'data.zip', p.join(sandboxRoot, 'data'), warnings,
    );
    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      extractedDir, 'data2.zip', p.join(sandboxRoot, 'data2'), warnings,
    );
    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      extractedDir, 'libs.zip', p.join(sandboxRoot, 'libs'), warnings,
    );
    assets += await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);

    for (final entity in Directory(extractedDir).listSync(followLinks: false)) {
      if (entity is! File) continue;
      final lower = p.basename(entity.path).toLowerCase();
      if (lower == 'rule_template.json' || lower.endsWith('.js')) {
        final target = File(p.join(sandboxRoot, 'rules', p.basename(entity.path)));
        await target.parent.create(recursive: true);
        await entity.copy(target.path);
        assets++;
      }
    }

    final prefCount = await HikerArchiveBundleHelpers.importSharedPrefs(extractedDir, warnings);
    await _finalizeImport(sqlSummary.importedRules, activateFirst: false);

    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.hikerFullBackup,
      message: '海阔完整备份压缩包导入成功',
      importedRules: sqlSummary.importedRules,
      historyCount: sqlSummary.historyCount,
      favoriteCount: sqlSummary.favoriteCount,
      assetFileCount: assets,
      varCount: sqlSummary.varCount + prefCount,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importSingleHkZipPackage(
    String extractedDir,
    File ruleJsonFile,
    String sandboxRoot, {
    required bool activateRule,
  }) async {
    final warnings = <String>[];
    final raw = (await ruleJsonFile.readAsString()).replaceFirst('\uFEFF', '').trim();
    final parsed = await RuleImportService.instance.resolveRulesFromText(raw);
    if (parsed.isEmpty) {
      return const HikerArchiveImportResult(
        success: false,
        kind: HikerArchiveKind.hkZipPackage,
        message: '小程序包中的 rule.json 无法解析为有效规则',
      );
    }

    final mergedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(parsed);
    final safeRuleFolder = HikerArchiveExtractUtils.sanitizeFolderName(mergedRules.first.title);
    final packageDir = ruleJsonFile.parent.path;
    int assets = 0;

    final reqFile = File(p.join(packageDir, 'require.json'));
    if (await reqFile.exists()) {
      for (final sub in ['rules', 'data']) {
        final dst = File(p.join(sandboxRoot, sub, safeRuleFolder, 'require.json'));
        await dst.parent.create(recursive: true);
        await reqFile.copy(dst.path);
      }
      assets++;
    }

    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      packageDir, 'libs.zip', p.join(sandboxRoot, 'libs'), warnings,
    );

    final dataZip = File(p.join(packageDir, 'data.zip'));
    if (await dataZip.exists()) {
      try {
        final dataDst = p.join(sandboxRoot, 'data', safeRuleFolder);
        final count = await HikerArchiveExtractUtils.extractZipFileToDir(dataZip.path, dataDst);
        await HikerArchiveExtractUtils.copyDirectoryContents(
          dataDst,
          p.join(sandboxRoot, 'rules', safeRuleFolder),
        );
        assets += count;
      } catch (e) {
        warnings.add('解压小程序 data.zip 失败: $e');
      }
    }

    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      packageDir, 'data2.zip', p.join(sandboxRoot, 'data2', safeRuleFolder), warnings,
    );
    assets += await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);
    await _finalizeImport(mergedRules, activateFirst: activateRule);

    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.hkZipPackage,
      message: '已成功导入小程序包「${mergedRules.first.title}」',
      importedRules: mergedRules,
      assetFileCount: assets,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importCollectionPackage(
    String extractedDir,
    String sandboxRoot, {
    String? sandboxRootOverride,
    required int depth,
  }) async {
    final allRules = <HikerRule>[];
    final warnings = <String>[];
    int assets = await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);
    int history = 0;
    int favorites = 0;
    int vars = await HikerArchiveBundleHelpers.importSharedPrefs(extractedDir, warnings);

    final nestedArchives = await HikerArchiveExtractUtils.findFilesRecursive(
      extractedDir,
      (_, lower) =>
          (lower.endsWith('.hkzip') || lower.endsWith('.hkpkg') || lower.endsWith('.zip')) &&
          lower != 'rules.zip' &&
          lower != 'data.zip' &&
          lower != 'data2.zip' &&
          lower != 'libs.zip' &&
          lower != 'shared_prefs.zip',
    );
    for (final nested in nestedArchives) {
      final sub = await _importZipArchive(
        nested.path,
        sandboxRootOverride: sandboxRootOverride,
        depth: depth + 1,
      );
      if (sub.success) {
        allRules.addAll(sub.importedRules);
        assets += sub.assetFileCount;
        history += sub.historyCount;
        favorites += sub.favoriteCount;
        vars += sub.varCount;
      }
      warnings.addAll(sub.warnings);
    }

    final ruleFiles = await HikerArchiveExtractUtils.findFilesRecursive(
      extractedDir,
      (file, lower) {
        final relParts = p.split(p.relative(file.path, from: extractedDir).toLowerCase());
        const assetRoots = {'rules', 'data', 'data2', 'libs', 'hk_files', 'shared_prefs', '_unpacked_shared_prefs'};
        if (relParts.length > 1 && assetRoots.contains(relParts.first) && !lower.endsWith('.hiker')) {
          return false;
        }
        return (lower.endsWith('.hiker') ||
                lower.endsWith('.hiker..bin') ||
                lower.endsWith('.json') ||
                lower.endsWith('.txt')) &&
            lower != 'require.json' &&
            lower != 'user_data.json' &&
            lower != 'hiker_prefs.json' &&
            lower != 'rule_template.json';
      },
    );
    for (final rf in ruleFiles) {
      try {
        final raw = (await rf.readAsString()).replaceFirst('\uFEFF', '').trim();
        if (raw.isEmpty) continue;
        final rules = await RuleImportService.instance.resolveRulesFromText(raw);
        allRules.addAll(await HikerArchiveBundleHelpers.mergeAndPersistRules(rules));
      } catch (e) {
        warnings.add('跳过非规则文件 ${p.basename(rf.path)}: $e');
      }
    }

    if (allRules.isEmpty && assets == 0 && history == 0 && favorites == 0) {
      return const HikerArchiveImportResult(
        success: false,
        kind: HikerArchiveKind.hkCollectionPackage,
        message: '压缩包中未识别到海阔备份数据库、小程序包或有效规则文件',
      );
    }

    await _finalizeImport(allRules, activateFirst: false);
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.hkCollectionPackage,
      message: '已成功导入小程序合集包（共 ${allRules.length} 个小程序）',
      importedRules: allRules,
      historyCount: history,
      favoriteCount: favorites,
      assetFileCount: assets,
      varCount: vars,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importJsonBackupBundle(
    String extractedDir,
    File rulesJsonFile,
    String sandboxRoot,
  ) async {
    final warnings = <String>[];
    final raw = (await rulesJsonFile.readAsString()).replaceFirst('\uFEFF', '').trim();
    final rules = await RuleImportService.instance.resolveRulesFromText(raw);
    final mergedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(rules);

    final assets = await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);
    final vars = await HikerArchiveBundleHelpers.importSharedPrefs(extractedDir, warnings);
    final (historyCount, favoriteCount) =
        await HikerArchiveBundleHelpers.importUserDataJson(extractedDir, warnings);

    await _finalizeImport(mergedRules, activateFirst: false);
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.jsonBackupBundle,
      message: '全量备份压缩包导入成功',
      importedRules: mergedRules,
      historyCount: historyCount,
      favoriteCount: favoriteCount,
      assetFileCount: assets,
      varCount: vars,
      warnings: warnings,
    );
  }

  Future<void> _finalizeImport(
    List<HikerRule> importedRules, {
    required bool activateFirst,
  }) async {
    if (importedRules.isNotEmpty) {
      final activeId = await AppDatabase.instance.getActiveRuleId();
      if (activateFirst || activeId == null || activeId.trim().isEmpty) {
        await AppDatabase.instance.setActiveRuleId(importedRules.first.id);
      }
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
  }
}
