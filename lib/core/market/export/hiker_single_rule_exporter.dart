import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../../../domain/models/rule.dart';
import '../import/hiker_archive_extract_utils.dart';
import '../rule_share_service.dart';

/// 单条海阔小程序包 (`.hkzip`) 导出结果
class HikerSingleRuleExportResult {
  final bool success;
  final String? filePath;
  final String? error;
  final int assetCount;
  final int byteSize;

  const HikerSingleRuleExportResult({
    required this.success,
    this.filePath,
    this.error,
    this.assetCount = 0,
    this.byteSize = 0,
  });
}

/// 单条海阔小程序压缩包 (`.hkzip`) 导出器
///
/// 将单条清洗后的原版兼容规则 JSON 连同本地沙箱关联目录（`rules/<规则名>/`、`data/<规则名>/`）
/// 及脚本显式引用的 `hiker://files/(rules|libs)/...` 依赖资产一键打包为 `.hkzip`。
class HikerSingleRuleExporter {
  static final HikerSingleRuleExporter instance = HikerSingleRuleExporter._();
  HikerSingleRuleExporter._();

  static String sanitizeFileStem(String rawTitle) {
    final cleaned = rawTitle
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return cleaned.isNotEmpty ? cleaned : 'hiker_mini_program';
  }

  static String buildDefaultFileName(HikerRule rule) {
    return '${sanitizeFileStem(rule.title)}.hkzip';
  }

  /// 提取规则源码中引用的 `hiker://files/...` 相对路径（仅限 `rules/`、`data/`、`libs/` 白名单子目录）
  static Set<String> extractReferencedSandboxPaths(HikerRule rule) {
    final combined = [
      rule.preRule ?? '',
      rule.findRule ?? '',
      rule.detailFindRule ?? '',
      rule.sdetailFindRule ?? '',
      rule.searchFind ?? '',
      rule.pages ?? '',
    ].join('\n');

    final matches = RegExp(
      r'hiker://files/((?:rules|data|libs)/[^\s"' "'" r'`,;)\]}]+)',
    ).allMatches(combined);

    final relPaths = <String>{};
    for (final m in matches) {
      final rawRel = (m.group(1) ?? '').trim();
      if (rawRel.isEmpty || rawRel.contains('..')) continue;
      relPaths.add(rawRel);
    }
    return relPaths;
  }

  Future<HikerSingleRuleExportResult> exportRuleToZip(
    HikerRule rule,
    String targetZipPath, {
    String? sandboxRootOverride,
  }) async {
    try {
      final sandboxRoot = await HikerArchiveExtractUtils.resolveSandboxFilesRoot(
        override: sandboxRootOverride,
      );
      final archive = Archive();
      final addedPaths = <String>{};

      // 1. 写入标准单条规则 JSON 与数组兼容快照 `rules.json`
      final sanitizedMap = RuleShareService.instance.sanitizeRuleForExport(rule);
      final singleJsonBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(sanitizedMap));
      final listJsonBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert([sanitizedMap]));

      final stem = sanitizeFileStem(rule.title);
      archive.addFile(ArchiveFile('$stem.json', singleJsonBytes.length, singleJsonBytes));
      archive.addFile(ArchiveFile('rules.json', listJsonBytes.length, listJsonBytes));
      addedPaths.add('$stem.json');
      addedPaths.add('rules.json');

      int assetCount = 0;

      Future<void> addDirectoryIfPresent(String subDirRel) async {
        final dir = Directory(p.join(sandboxRoot, subDirRel));
        if (!await dir.exists()) return;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is Link || entity is! File) continue;
          final relNative = p.relative(entity.path, from: sandboxRoot);
          final relPosix = p.posix.joinAll(p.split(relNative));
          if (relPosix.isEmpty || relPosix.startsWith('..') || !addedPaths.add(relPosix)) continue;
          final bytes = await entity.readAsBytes();
          archive.addFile(ArchiveFile(relPosix, bytes.length, bytes));
          assetCount++;
        }
      }

      // 2. 自动收集该小程序同名的沙箱目录依赖
      final titleTrimmed = rule.title.trim();
      if (titleTrimmed.isNotEmpty && !titleTrimmed.contains('..') && !titleTrimmed.contains('/') && !titleTrimmed.contains(r'\')) {
        await addDirectoryIfPresent(p.join('rules', titleTrimmed));
        await addDirectoryIfPresent(p.join('data', titleTrimmed));
        await addDirectoryIfPresent(p.join('rules', 'dzHouse', titleTrimmed));
      }

      // 3. 自动收集规则脚本中通过 `hiker://files/...` 显式引用的单文件/目录依赖
      for (final refRel in extractReferencedSandboxPaths(rule)) {
        final nativeCandidate = p.normalize(p.joinAll([sandboxRoot, ...refRel.split('/')]));
        if (!p.isWithin(sandboxRoot, nativeCandidate)) continue;
        final type = await FileSystemEntity.type(nativeCandidate, followLinks: false);
        if (type == FileSystemEntityType.file) {
          final relPosix = p.posix.joinAll(p.split(p.relative(nativeCandidate, from: sandboxRoot)));
          if (addedPaths.add(relPosix)) {
            final bytes = await File(nativeCandidate).readAsBytes();
            archive.addFile(ArchiveFile(relPosix, bytes.length, bytes));
            assetCount++;
          }
        } else if (type == FileSystemEntityType.directory) {
          await addDirectoryIfPresent(p.relative(nativeCandidate, from: sandboxRoot));
        }
      }

      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null) {
        return const HikerSingleRuleExportResult(success: false, error: '小程序压缩包编码失败');
      }

      final outFile = File(targetZipPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(zipBytes, flush: true);

      return HikerSingleRuleExportResult(
        success: true,
        filePath: outFile.path,
        assetCount: assetCount,
        byteSize: zipBytes.length,
      );
    } catch (e) {
      return HikerSingleRuleExportResult(success: false, error: '$e');
    }
  }
}
