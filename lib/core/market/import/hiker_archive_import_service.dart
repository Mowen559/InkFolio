import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../rule_import_service.dart';
import 'hiker_python_source_import_helper.dart';
import 'deepcloud_backup_bundle_reader.dart';
import 'hiker_archive_bundle_helpers.dart';
import 'hiker_archive_extract_utils.dart';
import 'hiker_archive_models.dart';
import 'hiker_sqlite_backup_reader.dart';
import 'pre_import_snapshot_helper.dart';

/// 海阔视界小程序包与完整备份压缩包全能导入服务
class HikerArchiveImportService {
  HikerArchiveImportService._();
  static final HikerArchiveImportService instance = HikerArchiveImportService._();

  Future<HikerArchiveImportResult> importFile(
    String filePath, {
    String? sandboxRootOverride,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    bool activateImported = false,
    bool respectTombstones = false,
    bool autoSnapshot = true,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const HikerArchiveImportResult(success: false, message: '所选文件不存在或已被移除');
    }

    try {
      final signature = await HikerArchiveExtractUtils.detectFileSignature(filePath);
      final lowerName = p.basename(filePath).toLowerCase();
      if (lowerName.endsWith('.py')) {
        return await HikerPythonSourceImportHelper.importStandalonePyFile(filePath, sandboxRootOverride: sandboxRootOverride);
      }
      final isSqlite = signature == HikerFileSignature.sqlite || (lowerName.endsWith('.db') && signature != HikerFileSignature.zip);
      final isZip = signature == HikerFileSignature.zip || lowerName.endsWith('.zip') || lowerName.endsWith('.dcbackup') || lowerName.endsWith('.hkzip') || lowerName.endsWith('.hkpkg');
      if (isSqlite || isZip) {
        await PreImportSnapshotHelper.captureIfNeeded(autoSnapshot: autoSnapshot, sandboxRootOverride: sandboxRootOverride);
      }

      if (isSqlite) {
        final summary = await HikerSqliteBackupReader.importFromSqliteFile(filePath, respectTombstones: respectTombstones);
        await _finalizeImport(summary.importedRules, activateFirst: activateImported);
        return HikerArchiveImportResult(
          success: summary.importedRules.isNotEmpty || summary.historyCount > 0 || summary.favoriteCount > 0,
          kind: HikerArchiveKind.sqliteDatabase, message: '备份数据库导入完成',
          importedRules: summary.importedRules, historyCount: summary.historyCount,
          favoriteCount: summary.favoriteCount, varCount: summary.varCount, warnings: summary.warnings,
        );
      }

      if (isZip) {
        return await _importZipArchive(
          filePath,
          sandboxRootOverride: sandboxRootOverride,
          targetGroup: targetGroup,
          useAutoGroupRecommendation: useAutoGroupRecommendation,
          activateImported: activateImported,
          respectTombstones: respectTombstones,
        );
      }

      return await _importRuleTextFile(
        filePath,
        targetGroup: targetGroup,
        useAutoGroupRecommendation: useAutoGroupRecommendation,
        activateImported: activateImported,
      );
    } catch (e) {
      debugPrint('[HikerArchiveImportService] 导入失败: $e');
      return HikerArchiveImportResult(success: false, message: '文件导入失败: $e');
    }
  }

  Future<HikerArchiveImportResult> _importRuleTextFile(
    String filePath, {
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    bool activateImported = false,
  }) async {
    final raw = (await File(filePath).readAsString()).replaceFirst('\uFEFF', '').trim();
    if (raw.isEmpty) {
      return const HikerArchiveImportResult(success: false, message: '规则文件内容为空');
    }
    final res = await RuleImportService.instance.parseAndImport(
      raw,
      targetGroup: targetGroup,
      useAutoGroupRecommendation: useAutoGroupRecommendation,
      activateImported: activateImported,
    );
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
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
    bool activateImported = false,
    bool respectTombstones = false,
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

      // 0. 优先识别墨海云笈专属全量备份包 (deepcloud_manifest.json + payload.dcsnap)
      final dcManifest = File(p.join(tempDir.path, 'deepcloud_manifest.json'));
      final dcSnap = File(p.join(tempDir.path, 'payload.dcsnap'));
      if (await dcManifest.exists() || await dcSnap.exists()) {
        final (rules, historyCount, favCount, assets, varCount) =
            await DeepCloudBackupBundleReader.importFromExtractedDir(
                tempDir.path, sandboxRoot,
                respectTombstones: respectTombstones);
        await _finalizeImport(rules, activateFirst: false);
        return HikerArchiveImportResult(
          success: true,
          kind: HikerArchiveKind.deepcloudFullBackup,
          message: '墨海云笈全量备份恢复成功',
          importedRules: rules,
          historyCount: historyCount,
          favoriteCount: favCount,
          assetFileCount: assets,
          varCount: varCount,
        );
      }

      // 1. 优先识别海阔完整备份压缩包（含 hiker_*.db / *.db）
      final dbFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower.endsWith('.db'),
      );
      if (dbFiles.isNotEmpty) {
        final primaryDb = dbFiles.firstWhere((f) => RegExp(r'^hiker.*\.db$', caseSensitive: false).hasMatch(p.basename(f.path)), orElse: () => dbFiles.first);
        return await _importFullHikerBackup(tempDir.path, primaryDb.path, sandboxRoot, respectTombstones: respectTombstones);
      }

      // 2. 识别单小程序包或含多个 rule.json 的小程序合集（*.hk小程序.zip / *.hkzip）
      final ruleJsonFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower == 'rule.json',
      );
      if (ruleJsonFiles.isNotEmpty) {
        ruleJsonFiles.sort((a, b) {
          final da = p.split(p.relative(a.path, from: tempDir.path)).length;
          final db = p.split(p.relative(b.path, from: tempDir.path)).length;
          return da.compareTo(db);
        });
        final firstDepth = p.split(p.relative(ruleJsonFiles.first.path, from: tempDir.path)).length;
        if (ruleJsonFiles.length == 1 || firstDepth == 1) {
          return await _importSingleHkZipPackage(
            tempDir.path, ruleJsonFiles.first, sandboxRoot,
            activateRule: depth == 0 && activateImported,
            targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation,
            respectTombstones: respectTombstones,
          );
        }
        return await _importMultiRuleJsonPackages(
          tempDir.path, ruleJsonFiles, sandboxRoot,
          activateFirst: depth == 0 && activateImported,
          targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation,
          respectTombstones: respectTombstones,
        );
      }

      // 3. 识别跨端 JSON 全量备份包（含 rules.json）
      final rulesJsonFiles = await HikerArchiveExtractUtils.findFilesRecursive(
        tempDir.path,
        (_, lower) => lower == 'rules.json',
      );
      if (rulesJsonFiles.isNotEmpty) {
        return await _importJsonBackupBundle(tempDir.path, rulesJsonFiles.first, sandboxRoot, respectTombstones: respectTombstones);
      }

      // 4. 识别合集包（*.hk合集.zip / *.hkpkg，或多规则压缩包）
      final colRes = await _importCollectionPackage(
        tempDir.path, sandboxRoot,
        sandboxRootOverride: sandboxRootOverride, depth: depth,
        targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation,
        respectTombstones: respectTombstones,
      );
      if (colRes.success || depth > 0) return colRes;
      return (await HikerPythonSourceImportHelper.tryImportLocalZipFallback(zipPath, sandboxRootOverride: sandboxRootOverride)) ?? colRes;
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<HikerArchiveImportResult> _importFullHikerBackup(
    String extractedDir,
    String dbPath,
    String sandboxRoot, {
    bool respectTombstones = false,
  }) async {
    final sqlSummary = await HikerSqliteBackupReader.importFromSqliteFile(dbPath, respectTombstones: respectTombstones);
    final warnings = List<String>.from(sqlSummary.warnings);
    int assets = 0;

    for (final sub in const ['rules', 'data', 'data2', 'libs']) {
      assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
        extractedDir, '$sub.zip', p.join(sandboxRoot, sub), warnings,
      );
    }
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
      message: '完整备份压缩包导入成功',
      importedRules: sqlSummary.importedRules,
      historyCount: sqlSummary.historyCount,
      favoriteCount: sqlSummary.favoriteCount,
      assetFileCount: assets,
      varCount: sqlSummary.varCount + prefCount,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importSingleHkZipPackage(
    String extractedDir, File ruleJsonFile, String sandboxRoot, {
    required bool activateRule, bool finalize = true,
    String? targetGroup, bool useAutoGroupRecommendation = false, bool respectTombstones = false,
  }) async {
    final warnings = <String>[];
    final raw = (await ruleJsonFile.readAsString()).replaceFirst('\uFEFF', '').trim();
    final parsed = await RuleImportService.instance.resolveRulesFromText(raw);
    if (parsed.isEmpty) {
      return const HikerArchiveImportResult(
        success: false, kind: HikerArchiveKind.hkZipPackage, message: '小程序包中的 rule.json 无法解析为有效规则',
      );
    }

    final mergedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(
      parsed, targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation, respectTombstones: respectTombstones,
    );
    if (mergedRules.isEmpty) {
      return HikerArchiveImportResult(success: true, kind: HikerArchiveKind.hkZipPackage, message: '已跳过被本地墓碑拦截的规则', warnings: warnings);
    }
    final originalTitle = mergedRules.first.title;
    final safeRuleFolder = HikerArchiveExtractUtils.sanitizeFolderName(originalTitle);
    final packageDir = ruleJsonFile.parent.path;
    int assets = 0;

    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      packageDir, 'libs.zip', p.join(sandboxRoot, 'libs'), warnings,
    );

    final reqFile = File(p.join(packageDir, 'require.json'));
    if (await reqFile.exists()) {
      for (final sub in ['rules', 'data']) {
        final dst = File(p.join(sandboxRoot, sub, safeRuleFolder, 'require.json'));
        await dst.parent.create(recursive: true);
        await reqFile.copy(dst.path);
      }
      await HikerArchiveBundleHelpers.syncRequireMapAndLibs(requireJsonFile: reqFile, sandboxRoot: sandboxRoot);
      assets++;
    }

    final dataZip = File(p.join(packageDir, 'data.zip'));
    if (await dataZip.exists()) {
      final unpackedData = Directory(p.join(packageDir, '_unpacked_data'));
      try {
        final count = await HikerArchiveExtractUtils.extractZipFileToDir(dataZip.path, unpackedData.path);
        final effectiveDataSrc = HikerArchiveBundleHelpers.unwrapSingleMatchingSubdir(unpackedData.path, safeRuleFolder, originalTitle);
        await HikerArchiveExtractUtils.copyDirectoryContents(effectiveDataSrc, p.join(sandboxRoot, 'data', safeRuleFolder));
        await HikerArchiveExtractUtils.copyDirectoryContents(effectiveDataSrc, p.join(sandboxRoot, 'rules', safeRuleFolder));
        assets += count;
      } catch (e) {
        warnings.add('解压小程序 data.zip 失败: $e');
      } finally {
        try { if (await unpackedData.exists()) await unpackedData.delete(recursive: true); } catch (_) {}
      }
    }

    assets += await HikerArchiveBundleHelpers.extractNamedNestedZips(
      packageDir, 'data2.zip', p.join(sandboxRoot, 'data2', safeRuleFolder), warnings,
    );
    assets += await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);
    if (finalize) {
      await _finalizeImport(mergedRules, activateFirst: activateRule);
    }

    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.hkZipPackage,
      message: '已成功导入小程序包「$originalTitle」',
      importedRules: mergedRules,
      assetFileCount: assets,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importMultiRuleJsonPackages(
    String extractedDir, List<File> ruleJsonFiles, String sandboxRoot, {
    required bool activateFirst, String? targetGroup, bool useAutoGroupRecommendation = false, bool respectTombstones = false,
  }) async {
    final allRules = <HikerRule>[];
    final warnings = <String>[];
    int assets = await HikerArchiveBundleHelpers.copyDirectAssetFolders(extractedDir, sandboxRoot);
    for (final rf in ruleJsonFiles) {
      final sub = await _importSingleHkZipPackage(
        extractedDir, rf, sandboxRoot,
        activateRule: false, finalize: false,
        targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation, respectTombstones: respectTombstones,
      );
      if (sub.success) {
        allRules.addAll(sub.importedRules);
        assets += sub.assetFileCount;
      } else {
        warnings.add('${p.basename(rf.parent.path)}: ${sub.message}');
      }
      warnings.addAll(sub.warnings);
    }
    if (allRules.isEmpty) {
      return const HikerArchiveImportResult(
        success: false,
        kind: HikerArchiveKind.hkCollectionPackage,
        message: '未识别到有效的小程序规则',
      );
    }
    await _finalizeImport(allRules, activateFirst: activateFirst);
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.hkCollectionPackage,
      message: '已成功导入小程序包（共 ${allRules.length} 个小程序）',
      importedRules: allRules,
      assetFileCount: assets,
      warnings: warnings,
    );
  }

  Future<HikerArchiveImportResult> _importCollectionPackage(
    String extractedDir, String sandboxRoot, {
    String? sandboxRootOverride, required int depth,
    String? targetGroup, bool useAutoGroupRecommendation = false, bool respectTombstones = false,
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
          !const {'rules.zip', 'data.zip', 'data2.zip', 'libs.zip', 'shared_prefs.zip'}.contains(lower),
    );
    for (final nested in nestedArchives) {
      final sub = await _importZipArchive(
        nested.path, sandboxRootOverride: sandboxRootOverride, depth: depth + 1,
        targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation, respectTombstones: respectTombstones,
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
        allRules.addAll(await HikerArchiveBundleHelpers.mergeAndPersistRules(
          rules, targetGroup: targetGroup, useAutoGroupRecommendation: useAutoGroupRecommendation, respectTombstones: respectTombstones,
        ));
      } catch (e) {
        warnings.add('跳过非规则文件 ${p.basename(rf.path)}: $e');
      }
    }

    if (allRules.isEmpty && assets == 0 && history == 0 && favorites == 0) {
      return const HikerArchiveImportResult(
        success: false, kind: HikerArchiveKind.hkCollectionPackage,
        message: '压缩包中未识别到备份数据库、小程序包或有效规则文件',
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
    String extractedDir, File rulesJsonFile, String sandboxRoot, {bool respectTombstones = false,}
  ) async {
    final warnings = <String>[];
    final raw = (await rulesJsonFile.readAsString()).replaceFirst('\uFEFF', '').trim();
    final rules = await RuleImportService.instance.resolveRulesFromText(raw);
    final mergedRules = await HikerArchiveBundleHelpers.mergeAndPersistRules(rules, respectTombstones: respectTombstones);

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
    if (activateFirst && importedRules.isNotEmpty) {
      await AppDatabase.instance.setActiveRuleId(importedRules.first.id);
    }
    Future.microtask(() => RuleImportService.changeNotifier.notifyRuleChanged());
  }
}
