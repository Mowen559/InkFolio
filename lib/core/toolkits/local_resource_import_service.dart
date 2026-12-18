import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/catvod/catvod_ios_jsc_shim_script.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../market/import/hiker_archive_import_service.dart';
import '../market/market_index_cache.dart';
import '../market/rule_import_service.dart';
import 'catvod_package_importer.dart';
import 'dsl_resource_pack_sync_service.dart';
import 'dsl_resource_source_store.dart';
import 'platform_capability_matrix.dart';
import 'toolkit_models.dart';
import 'tvbox_config_decryptor.dart';
import 'tvbox_live_parser.dart';
import 'unified_source_ingestor.dart';

class LocalResourceImportSummary {
  final int importedResources;
  final int importedRules;
  final List<String> notes;

  const LocalResourceImportSummary({
    this.importedResources = 0,
    this.importedRules = 0,
    this.notes = const [],
  });

  int get totalCount => importedResources + importedRules;

  String describe() {
    if (totalCount == 0 && notes.isEmpty) return '未发现可导入的规则或影视/直播资源';
    final parts = <String>[];
    if (importedResources > 0) parts.add('资源/直播 $importedResources 项');
    if (importedRules > 0) parts.add('小程序/规则 $importedRules 条');
    return '导入完成：${parts.join("，")}${notes.isNotEmpty ? " (${notes.first})" : ""}';
  }
}

/// 统一本地多格式批量导入服务（对齐 py / TVBox 配置 / M3U・TXT 直播 / 文件夹递归 / ZIP 本地包）
class LocalResourceImportService {
  LocalResourceImportService._();

  static const Set<String> _liveExts = {'.m3u', '.m3u8', '.txt'};
  static const Set<String> _allSupportedExts = {'.py', '.js', '.json', '.txt', '.m3u', '.m3u8', '.hiker', '.zip'};

  static Future<LocalResourceImportSummary?> pickAndImportFiles({
    bool liveOnly = false,
    String? sandboxPyDirOverride,
  }) async {
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: true,
      dialogTitle: liveOnly ? '选择本地 M3U / TXT 直播列表文件（可多选）' : '导入文件（py / TVBox 配置 / M3U・TXT / 规则，可多选）',
    );
    if (result == null || result.files.isEmpty) return null;
    final paths = result.files.map((f) => f.path).whereType<String>().where((s) => s.trim().isNotEmpty).toList();
    if (paths.isEmpty) return const LocalResourceImportSummary();
    return liveOnly
        ? importLiveFiles(paths)
        : importPaths(paths, sandboxPyDirOverride: sandboxPyDirOverride);
  }

  static Future<LocalResourceImportSummary?> pickAndImportDirectory({String? sandboxPyDirOverride}) async {
    final dirPath = await FilePicker.getDirectoryPath(dialogTitle: '选择要递归导入的源文件夹');
    if (dirPath == null || dirPath.trim().isEmpty) return null;
    return importDirectory(dirPath, sandboxPyDirOverride: sandboxPyDirOverride);
  }

  static Future<LocalResourceImportSummary?> pickAndImportZip({String? sandboxPyDirOverride}) async {
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: false,
      dialogTitle: '从 ZIP 本地包导入（支持带 py / 配置附件的 TVBox 本地包或合集包）',
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null || path.trim().isEmpty) return null;
    return importZipFile(path, sandboxPyDirOverride: sandboxPyDirOverride);
  }

  static Future<LocalResourceImportSummary?> pickAndImportCatVodPackage({
    String? sandboxBaseOverride,
  }) async {
    final result = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: false,
      dialogTitle: '选择 CatVod 猫源包（.zip 压缩包或猫源目录下的 index.js）',
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null || path.trim().isEmpty) return null;
    if (path.toLowerCase().endsWith('.zip')) {
      return importZipFile(path, sandboxPyDirOverride: sandboxBaseOverride);
    }
    if (p.basename(path).toLowerCase() == 'index.js') {
      return importDirectory(p.dirname(path), sandboxPyDirOverride: sandboxBaseOverride);
    }
    return const LocalResourceImportSummary(notes: ['请选择 CatVod 猫源 index.js 或 .zip 压缩包']);
  }

  static Future<LocalResourceImportSummary> importLiveFiles(List<String> paths) async {
    final toSave = <ToolkitResourceEntry>[];
    for (final rawPath in paths) {
      final file = File(rawPath);
      if (!await file.exists()) continue;
      final content = await file.readAsString();
      final channels = TvBoxLiveParser.parseLivePlaylistText(content);
      if (channels.isNotEmpty) {
        final name = p.basenameWithoutExtension(rawPath);
        toSave.add(ToolkitResourceEntry(
          id: TvBoxLiveParser.stableId('live', rawPath),
          kind: 'live_playlist',
          title: name,
          baseUrl: rawPath,
          group: '本地直播',
          cachedChannels: channels,
        ));
      }
    }
    final saved = await DslResourceSourceStore.upsertAll(toSave);
    return LocalResourceImportSummary(importedResources: saved);
  }

  static Future<LocalResourceImportSummary> importDirectory(
    String dirPath, {
    String? sandboxPyDirOverride,
  }) async {
    final root = Directory(dirPath);
    if (!await root.exists()) return const LocalResourceImportSummary();
    final sandboxBase = sandboxPyDirOverride?.trim().isNotEmpty == true
        ? p.dirname(sandboxPyDirOverride!.trim())
        : null;
    final catEntry = await CatVodPackageImporter.tryImportDirectory(
      dirPath,
      sandboxBaseOverride: sandboxBase,
    );
    if (catEntry != null) {
      await DslResourcePackSyncService.recordLocalPackImport(
        kind: 'catvod',
        title: catEntry.title,
        sourcePath: dirPath,
        entries: [catEntry],
      );
      return LocalResourceImportSummary(
        importedResources: 1,
        notes: await _buildCatVodImportNotes(catEntry.baseUrl, defaultNote: '已导入 CatVod 猫源资源包'),
      );
    }
    final collected = <String>[];
    void walk(Directory dir, int depth) {
      if (depth > 5) return;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entity in entries) {
        final base = p.basename(entity.path);
        if (entity is Directory) {
          if (!const {'.git', '__pycache__', 'node_modules', 'cache', '.dart_tool'}.contains(base)) {
            walk(entity, depth + 1);
          }
          continue;
        }
        final ext = p.extension(base).toLowerCase();
        if (_allSupportedExts.contains(ext) && ext != '.zip') {
          collected.add(entity.path);
        }
      }
    }

    walk(root, 0);
    return importPaths(collected, sandboxPyDirOverride: sandboxPyDirOverride);
  }

  static Future<LocalResourceImportSummary> importPaths(
    List<String> paths, {
    String? sandboxPyDirOverride,
  }) async {
    final toResources = <ToolkitResourceEntry>[];
    var rulesCount = 0;
    final notes = <String>[];
    final localPyMap = <String, String>{};
    final standalonePyEntries = <ToolkitResourceEntry>[];
    final consumedPyPaths = <String>{};

    // 先处理并拷入 .py 文件，便于同批次 TVBox JSON 相对路径直接绑定，未被引用的再独立入库
    for (final filePath in paths) {
      if (p.extension(filePath).toLowerCase() != '.py') continue;
      final copied = await _copyPyIntoSandbox(filePath, sandboxPyDirOverride: sandboxPyDirOverride);
      if (copied != null) {
        localPyMap[p.basename(filePath)] = copied;
        standalonePyEntries.add(ToolkitResourceEntry(
          id: TvBoxLiveParser.stableId('tvbox_py', copied),
          kind: 'tvbox_py',
          title: p.basenameWithoutExtension(copied),
          baseUrl: copied,
          group: '',
        ));
      }
    }

    for (final filePath in paths) {
      final file = File(filePath);
      if (!await file.exists()) continue;
      final ext = p.extension(filePath).toLowerCase();
      if (ext == '.py') continue;
      if (ext == '.zip' || ext == '.hkzip' || ext == '.hkpkg' || ext == '.dcbackup') {
        final zipRes = await importZipFile(filePath, sandboxPyDirOverride: sandboxPyDirOverride);
        rulesCount += zipRes.importedRules;
        notes.addAll(zipRes.notes);
        continue;
      }
      final rawBytes = await file.readAsBytes();
      final raw = utf8.decode(rawBytes, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
      if (raw.isEmpty && rawBytes.isEmpty) continue;

      if (_liveExts.contains(ext)) {
        final channels = TvBoxLiveParser.parseLivePlaylistText(raw);
        if (channels.isNotEmpty) {
          toResources.add(ToolkitResourceEntry(
            id: TvBoxLiveParser.stableId('live', filePath),
            kind: 'live_playlist',
            title: p.basenameWithoutExtension(filePath),
            baseUrl: filePath,
            group: '本地直播',
            cachedChannels: channels,
          ));
          continue;
        }
      }

      if (ext == '.js') {
        final jsEntry = await UnifiedSourceIngestor.tryImportJsSource(filePath, raw);
        if (jsEntry != null) {
          toResources.add(jsEntry);
          notes.add('已识别音频脚本源：${jsEntry.title}');
          continue;
        }
      }

      if (ext == '.json' || ext == '.txt' || ext.isEmpty) {
        try {
          final decrypted = TvBoxConfigDecryptor.decryptToJsonText(raw, rawBytes: rawBytes);
          final cleaned = TvBoxLiveParser.stripJsonComments(decrypted);
          final decoded = jsonDecode(cleaned);
          final domainEntries = await UnifiedSourceIngestor.tryImportDomainJson(
            decoded,
            fallbackTitle: p.basenameWithoutExtension(filePath),
          );
          if (domainEntries.isNotEmpty) {
            toResources.addAll(domainEntries);
            continue;
          }
          if (TvBoxLiveParser.looksLikeTvBoxConfig(decoded)) {
            final parsed = TvBoxLiveParser.parseTvBoxConfigText(
              raw,
              sourceLabel: p.basenameWithoutExtension(filePath),
              localPyFilesByName: localPyMap,
              baseDir: p.dirname(filePath),
              rawBytes: rawBytes,
            );
            for (final r in parsed) {
              if (r.kind == 'tvbox_py') consumedPyPaths.add(r.baseUrl);
            }
            toResources.addAll(parsed);
            continue;
          }
          if (decoded is Map && decoded['kind'] == 'DeepApp') {
            final rawMap = Map<String, dynamic>.from(decoded);
            final title = (rawMap['app'] is Map ? rawMap['app']['name'] : null)?.toString() ??
                p.basenameWithoutExtension(filePath);
            final appId = (rawMap['app'] is Map ? rawMap['app']['id'] : null)?.toString() ??
                TvBoxLiveParser.stableId('dsl', title);
            final rule = HikerRule(
              id: 'deepapp_$appId',
              title: title,
              url: 'deepapp://$appId',
              type: 'deep_app',
              colType: 'deep_app',
              version: '${rawMap['app'] is Map ? (rawMap['app']['version'] ?? 1) : 1}',
              sourceJson: cleaned,
            );
            await AppDatabase.instance.insertOrUpdateRule(rule);
            await MarketIndexCache.syncDeepAppIfApplicable(rawMap);
            DslIsolateExecutor().evictPipelineCache(rule.id);
            await DslAppRepository.syncContributions(
              changedRules: [rule],
              syncAllRuleSources: false,
            );
            RuleImportService.changeNotifier.notifyRuleChanged();
            rulesCount++;
            continue;
          }
        } catch (_) {}
      }

      if (ext == '.txt' && UnifiedSourceIngestor.isPlainProseOrNonRuleText(raw)) {
        continue;
      }

      final hikerRes = await RuleImportService.instance.parseAndImport(raw, activateImported: false);
      if (hikerRes.success) rulesCount += hikerRes.rules.length;
    }

    for (final pyEntry in standalonePyEntries) {
      if (!consumedPyPaths.contains(pyEntry.baseUrl)) {
        toResources.add(pyEntry);
      }
    }

    final savedResources = await DslResourceSourceStore.upsertAll(toResources);
    if (toResources.any((e) => e.kind == 'tvbox_jar' || e.kind == 'tvbox_cat')) {
      try {
        final report = await PlatformCapabilityMatrix.evaluateCurrent();
        final needsRelay = report.hasAnyRelayPending;
        if (needsRelay) {
          notes.add('当前端受沙箱限制无法直跑 JAR/CatVod，请前往「同步 → 局域网协同」配对节点运行');
        }
      } catch (_) {}
    }
    return LocalResourceImportSummary(importedResources: savedResources, importedRules: rulesCount, notes: notes);
  }

  static Future<LocalResourceImportSummary> importZipFile(
    String zipPath, {
    String? sandboxPyDirOverride,
  }) async {
    final file = File(zipPath);
    if (!await file.exists()) return const LocalResourceImportSummary(notes: ['ZIP 文件不存在']);
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final isHikerPkg = archive.files.any((f) {
      final n = f.name.toLowerCase();
      return n == 'manifest.json' || n.endsWith('.hiker') || n.contains('hiker_backup');
    });
    if (isHikerPkg) {
      final res = await HikerArchiveImportService.instance.importFile(zipPath);
      return LocalResourceImportSummary(importedRules: res.ruleCount, notes: res.warnings);
    }

    final sandboxBase = sandboxPyDirOverride?.trim().isNotEmpty == true
        ? p.dirname(sandboxPyDirOverride!.trim())
        : null;
    final catEntry = await CatVodPackageImporter.tryImportZip(
      zipPath,
      archive,
      sandboxBaseOverride: sandboxBase,
    );
    if (catEntry != null) {
      await DslResourcePackSyncService.recordLocalPackImport(
        kind: 'catvod',
        title: catEntry.title,
        sourcePath: zipPath,
        entries: [catEntry],
      );
      return LocalResourceImportSummary(
        importedResources: 1,
        notes: await _buildCatVodImportNotes(catEntry.baseUrl, defaultNote: '已解包 CatVod 猫源资源包'),
      );
    }

    final pyMap = <String, String>{};
    final toResources = <ToolkitResourceEntry>[];
    final tvboxCandidates = <({String name, String text, List<int> bytes})>[];

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final lower = entry.name.toLowerCase();
      final data = entry.content as List<int>;
      if (lower.endsWith('.py')) {
        final copied = await _writePyBytesToSandbox(
          p.basename(entry.name),
          data,
          sandboxPyDirOverride: sandboxPyDirOverride,
        );
        if (copied != null) {
          pyMap[p.basename(entry.name)] = copied;
        }
      } else if (lower.endsWith('.json')) {
        tvboxCandidates.add((name: p.basenameWithoutExtension(entry.name), text: utf8.decode(data, allowMalformed: true), bytes: data));
      } else if (lower.endsWith('.m3u') || lower.endsWith('.m3u8') || lower.endsWith('.txt')) {
        final raw = utf8.decode(data, allowMalformed: true);
        final channels = TvBoxLiveParser.parseLivePlaylistText(raw);
        if (channels.isNotEmpty) {
          toResources.add(ToolkitResourceEntry(
            id: TvBoxLiveParser.stableId('live', '$zipPath|${entry.name}'),
            kind: 'live_playlist',
            title: p.basenameWithoutExtension(entry.name),
            group: p.basenameWithoutExtension(zipPath),
            cachedChannels: channels,
          ));
        }
      }
    }

    var consumedPyPaths = <String>{};
    for (final cfg in tvboxCandidates) {
      try {
        final parsed = TvBoxLiveParser.parseTvBoxConfigText(
          cfg.text,
          sourceLabel: cfg.name,
          localPyFilesByName: pyMap,
          rawBytes: cfg.bytes,
        );
        for (final r in parsed) {
          if (r.kind == 'tvbox_py') consumedPyPaths.add(r.baseUrl);
        }
        toResources.addAll(parsed);
      } catch (_) {}
    }
    final isStandalonePyZip = tvboxCandidates.isEmpty && toResources.isEmpty;
    for (final e in pyMap.entries) {
      if (!consumedPyPaths.contains(e.value)) {
        toResources.add(ToolkitResourceEntry(
          id: TvBoxLiveParser.stableId('tvbox_py', e.value),
          kind: 'tvbox_py',
          title: p.basenameWithoutExtension(e.key),
          baseUrl: e.value,
          group: isStandalonePyZip ? '' : p.basenameWithoutExtension(zipPath),
        ));
      }
    }

    if (isStandalonePyZip && toResources.isNotEmpty) {
      final savedCount = await DslResourceSourceStore.upsertAll(toResources);
      return LocalResourceImportSummary(importedResources: savedCount);
    }

    final savedList = await DslResourcePackSyncService.recordLocalPackImport(
      kind: toResources.isNotEmpty && toResources.every((e) => e.kind == 'live_playlist') ? 'live' : 'tvbox',
      title: p.basenameWithoutExtension(zipPath),
      sourcePath: zipPath,
      entries: toResources,
    );
    return LocalResourceImportSummary(importedResources: savedList.length);
  }

  static Future<List<String>> _buildCatVodImportNotes(
    String dirPath, {
    required String defaultNote,
  }) async {
    final isIos = Platform.isIOS || CatVodNodeHostClient.instance.useIosJscHost;
    if (!isIos) return [defaultNote];
    try {
      final entryFile = File(p.join(dirPath, 'index.js'));
      if (await entryFile.exists()) {
        final unsupported = CatVodIosJscShimScript.detectUnsupportedModuleInSource(await entryFile.readAsString());
        if (unsupported != null) {
          return ['$defaultNote（检测到 Node 原生扩展 $unsupported，iOS 需配对局域网协同节点运行）'];
        }
      }
    } catch (_) {}
    return ['$defaultNote（iOS 已启用纯 JS 本地兼容引擎；原生扩展可配合局域网协同节点运行）'];
  }

  static Future<String?> _copyPyIntoSandbox(String sourcePath, {String? sandboxPyDirOverride}) async {
    final src = File(sourcePath);
    if (!await src.exists()) return null;
    final bytes = await src.readAsBytes();
    return _writePyBytesToSandbox(p.basename(sourcePath), bytes, sandboxPyDirOverride: sandboxPyDirOverride);
  }

  static Future<String?> _writePyBytesToSandbox(
    String fileName,
    List<int> bytes, {
    String? sandboxPyDirOverride,
  }) async {
    final cleanName = p.basename(fileName).trim();
    if (cleanName.isEmpty) return null;
    final fallbackDir = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/PyHub/py/$cleanName')?.parent ??
        Directory(p.join(EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path, 'rules', 'PyHub', 'py'));
    final targetDir = sandboxPyDirOverride?.trim().isNotEmpty == true
        ? Directory(sandboxPyDirOverride!.trim())
        : fallbackDir;
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final targetFile = File(p.join(targetDir.path, cleanName));
    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile.path;
  }
}
