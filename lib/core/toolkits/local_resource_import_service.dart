import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/bridge/native_directory_picker.dart';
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

part 'local_resource_zip_import_part.dart';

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
  static const Set<String> _allSupportedExts = {'.py', '.jar', '.js', '.md5', '.json', '.txt', '.m3u', '.m3u8', '.hiker', '.zip'};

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
    final handle = await NativeDirectoryPicker.pickDirectory(dialogTitle: '选择要递归导入的源文件夹');
    if (handle == null || handle.path.trim().isEmpty) return null;
    try {
      return await importDirectory(handle.path, sandboxPyDirOverride: sandboxPyDirOverride);
    } finally {
      await handle.release();
    }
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
    var importedZipResources = 0;
    final notes = <String>[];
    final localPyMap = <String, String>{};
    final localJarMap = <String, String>{};
    final standalonePyEntries = <ToolkitResourceEntry>[];
    final consumedPyPaths = <String>{};

    // 先处理并拷入 .py / .jar 文件，便于同批次 TVBox JSON 相对路径直接绑定，未被引用的 .py 再独立入库
    for (final filePath in paths) {
      final ext = p.extension(filePath).toLowerCase();
      if (ext == '.jar') {
        final copiedJar = await _copyAssetIntoSandbox(filePath, subDir: 'jar', sandboxPyDirOverride: sandboxPyDirOverride);
        if (copiedJar != null) {
          localJarMap[p.basename(filePath)] = copiedJar;
        }
        continue;
      }
      if (ext != '.py') continue;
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
      if (ext == '.py' || ext == '.jar') continue;
      if (ext == '.zip' || ext == '.hkzip' || ext == '.hkpkg' || ext == '.dcbackup') {
        final zipRes = await importZipFile(filePath, sandboxPyDirOverride: sandboxPyDirOverride);
        importedZipResources += zipRes.importedResources;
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

      if (filePath.toLowerCase().endsWith('.js.md5')) {
        notes.add('${p.basename(filePath)} 是 CatVod 猫源校验文件，仅含校验码；请改用「添加订阅 URL」入口粘贴其在线地址');
        continue;
      }

      if (ext == '.js') {
        final jsEntry = await UnifiedSourceIngestor.tryImportJsSource(filePath, raw);
        if (jsEntry != null) {
          toResources.add(jsEntry);
          notes.add('已识别音频脚本源：${jsEntry.title}');
          continue;
        }
        final videoJsEntry = await UnifiedSourceIngestor.tryImportVideoJsSource(filePath, raw, persist: false);
        if (videoJsEntry != null) {
          toResources.add(videoJsEntry);
          notes.add('已识别 JS 影视源：${videoJsEntry.title}');
          continue;
        }
        if (raw.contains('catServerFactory') && raw.contains('start')) {
          notes.add('${p.basename(filePath)} 是 CatVod 猫源程序文件，请使用「导入猫源包」导入整个目录或 .zip 压缩包');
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
              localJarFilesByName: localJarMap,
              baseDir: p.dirname(filePath),
              rawBytes: rawBytes,
            );
            for (final r in parsed) {
              if (r.kind == 'tvbox_py') consumedPyPaths.add(r.baseUrl);
            }
            if (filePath.contains('/cache/file_picker/') &&
                parsed.any((r) => (r.kind == 'tvbox_jar' || r.kind == 'tvbox_py') &&
                    ((r.spiderUrl.contains('/cache/file_picker/') && !File(r.spiderUrl.split(';md5;').first).existsSync()) ||
                        (r.baseUrl.contains('/cache/file_picker/') && !File(r.baseUrl.split('?').first).existsSync())))) {
              notes.add('检测到引用了同级 jar/py 相对路径，单文件导入无法携带附属目录，请改用「导入文件夹 / ZIP」');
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
    return LocalResourceImportSummary(importedResources: savedResources + importedZipResources, importedRules: rulesCount, notes: notes);
  }

  static Future<LocalResourceImportSummary> importZipFile(
    String zipPath, {
    String? sandboxPyDirOverride,
  }) =>
      _importZipFileImpl(zipPath, sandboxPyDirOverride: sandboxPyDirOverride);

  static Future<List<String>> _buildCatVodImportNotes(
    String dirPath, {
    required String defaultNote,
  }) =>
      _buildCatVodImportNotesImpl(dirPath, defaultNote: defaultNote);

  static Future<String?> _copyPyIntoSandbox(String sourcePath, {String? sandboxPyDirOverride}) =>
      _copyAssetIntoSandboxImpl(sourcePath, subDir: 'py', sandboxPyDirOverride: sandboxPyDirOverride);

  static Future<String?> _copyAssetIntoSandbox(
    String sourcePath, {
    required String subDir,
    String? sandboxPyDirOverride,
  }) =>
      _copyAssetIntoSandboxImpl(sourcePath, subDir: subDir, sandboxPyDirOverride: sandboxPyDirOverride);
}
