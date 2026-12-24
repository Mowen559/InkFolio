part of 'local_resource_import_service.dart';

Future<LocalResourceImportSummary> _importZipFileImpl(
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
      notes: await _buildCatVodImportNotesImpl(catEntry.baseUrl, defaultNote: '已解包 CatVod 猫源资源包'),
    );
  }

  final pyMap = <String, String>{};
  final jarMap = <String, String>{};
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
    } else if (lower.endsWith('.jar')) {
      final copiedJar = await _writeAssetBytesToSandbox(
        p.basename(entry.name),
        data,
        subDir: 'jar',
        sandboxPyDirOverride: sandboxPyDirOverride,
      );
      if (copiedJar != null) {
        jarMap[p.basename(entry.name)] = copiedJar;
      }
    } else if (lower.endsWith('.js')) {
      final jsText = utf8.decode(data, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
      if (jsText.isNotEmpty) {
        final audioEntry = await UnifiedSourceIngestor.tryImportJsSource(entry.name, jsText);
        if (audioEntry != null) {
          toResources.add(audioEntry);
        } else if (UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs(jsText)) {
          final savedJs = await _writeAssetBytesToSandbox(
            p.basename(entry.name),
            data,
            subDir: 'js',
            sandboxPyDirOverride: sandboxPyDirOverride,
          );
          final videoJs = await UnifiedSourceIngestor.tryImportVideoJsSource(
            savedJs ?? entry.name,
            jsText,
            persist: false,
          );
          if (videoJs != null) toResources.add(videoJs);
        }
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
        localJarFilesByName: jarMap,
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

Future<List<String>> _buildCatVodImportNotesImpl(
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

Future<String?> _copyAssetIntoSandboxImpl(
  String sourcePath, {
  required String subDir,
  String? sandboxPyDirOverride,
}) async {
  final src = File(sourcePath);
  if (!await src.exists()) return null;
  final bytes = await src.readAsBytes();
  return _writeAssetBytesToSandboxImpl(p.basename(sourcePath), bytes, subDir: subDir, sandboxPyDirOverride: sandboxPyDirOverride);
}

Future<String?> _writePyBytesToSandbox(
  String fileName,
  List<int> bytes, {
  String? sandboxPyDirOverride,
}) =>
    _writeAssetBytesToSandboxImpl(fileName, bytes, subDir: 'py', sandboxPyDirOverride: sandboxPyDirOverride);

Future<String?> _writeAssetBytesToSandbox(
  String fileName,
  List<int> bytes, {
  required String subDir,
  String? sandboxPyDirOverride,
}) =>
    _writeAssetBytesToSandboxImpl(fileName, bytes, subDir: subDir, sandboxPyDirOverride: sandboxPyDirOverride);

Future<String?> _writeAssetBytesToSandboxImpl(
  String fileName,
  List<int> bytes, {
  required String subDir,
  String? sandboxPyDirOverride,
}) async {
  final cleanName = p.basename(fileName).trim();
  if (cleanName.isEmpty) return null;
  final fallbackDir = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/PyHub/$subDir/$cleanName')?.parent ??
      Directory(p.join(EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path, 'rules', 'PyHub', subDir));
  final targetDir = sandboxPyDirOverride?.trim().isNotEmpty == true
      ? (subDir == 'py'
          ? Directory(sandboxPyDirOverride!.trim())
          : Directory(p.join(p.dirname(sandboxPyDirOverride!.trim()), subDir)))
      : fallbackDir;
  if (!await targetDir.exists()) {
    await targetDir.create(recursive: true);
  }
  final targetFile = File(p.join(targetDir.path, cleanName));
  await targetFile.writeAsBytes(bytes, flush: true);
  return targetFile.path;
}
