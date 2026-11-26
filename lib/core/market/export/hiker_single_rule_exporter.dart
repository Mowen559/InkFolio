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

/// 单条海阔小程序压缩包 (`.hkzip`) 导出器（100% 兼容原版海阔视界双向互通）
///
/// 同时写入原版海阔识别的 `rule.json` / `require.json` / `libs.zip` / `data.zip`
/// 与跨端直通的 `<规则名>.json` / `rules.json` / 沙箱直放目录。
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
      final libsForNestedZip = <String, List<int>>{};
      final dataForNestedZip = <String, List<int>>{};
      List<int>? requireJsonBytes;

      final sanitizedMap = RuleShareService.instance.sanitizeRuleForExport(rule);
      final singleJsonBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(sanitizedMap));
      final listJsonBytes = utf8.encode(const JsonEncoder.withIndent('  ').convert([sanitizedMap]));

      // 1. 写入原版海阔 `rule.json` 与跨端 `<规则名>.json` / `rules.json`
      final stem = sanitizeFileStem(rule.title);
      for (final metaName in ['rule.json', '$stem.json', 'rules.json']) {
        final payload = metaName == 'rules.json' ? listJsonBytes : singleJsonBytes;
        if (addedPaths.add(metaName)) {
          archive.addFile(ArchiveFile(metaName, payload.length, payload));
        }
      }

      int assetCount = 0;

      void recordNestedAsset(String relPosix, List<int> bytes) {
        final lower = relPosix.toLowerCase();
        if (lower.startsWith('libs/')) {
          final libName = p.posix.basename(relPosix);
          if (libName.isNotEmpty) libsForNestedZip[libName] = bytes;
        } else if (lower.startsWith('rules/') || lower.startsWith('data/')) {
          final parts = relPosix.split('/');
          if (parts.length == 3 && parts[2].toLowerCase() == 'require.json') {
            requireJsonBytes ??= bytes;
          } else if (parts.length >= 3) {
            dataForNestedZip[parts.sublist(2).join('/')] = bytes;
          }
        }
      }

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
          recordNestedAsset(relPosix, bytes);
          assetCount++;
        }
      }

      // 2. 自动收集该小程序同名的沙箱目录依赖
      final titleTrimmed = rule.title.trim();
      if (titleTrimmed.isNotEmpty &&
          !titleTrimmed.contains('..') &&
          !titleTrimmed.contains('/') &&
          !titleTrimmed.contains(r'\')) {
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
            recordNestedAsset(relPosix, bytes);
            assetCount++;
          }
        } else if (type == FileSystemEntityType.directory) {
          await addDirectoryIfPresent(p.relative(nativeCandidate, from: sandboxRoot));
        }
      }

      // 4. 追加原版海阔 Android 导入器所需的嵌套包（require.json / libs.zip / data.zip）
      if (requireJsonBytes != null && addedPaths.add('require.json')) {
        archive.addFile(ArchiveFile('require.json', requireJsonBytes!.length, requireJsonBytes!));
      }
      if (libsForNestedZip.isNotEmpty) {
        final libsBytes = _encodeMapAsZip(libsForNestedZip);
        archive.addFile(ArchiveFile('libs.zip', libsBytes.length, libsBytes));
      }
      if (dataForNestedZip.isNotEmpty) {
        final dataBytes = _encodeMapAsZip(dataForNestedZip);
        archive.addFile(ArchiveFile('data.zip', dataBytes.length, dataBytes));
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

  static List<int> _encodeMapAsZip(Map<String, List<int>> entries) {
    final nested = Archive();
    for (final e in entries.entries) {
      nested.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    return ZipEncoder().encode(nested) ?? const <int>[];
  }
}
