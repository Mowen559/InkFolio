import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/engine/bridge/local_script_discovery_helper.dart';
import '../../../core/engine/bridge/native_directory_picker.dart';
import '../../../core/engine/bridge/storage_permission_helper.dart';
import '../../../core/market/import/hiker_archive_import_service.dart';
import '../../../core/market/import/hiker_archive_models.dart';
import '../../../core/market/rule_clipboard_detector.dart';

/// 本地脚本文件夹可控递归探索与白盒按需导入对话框
class LocalScriptDiscoverySheet {
  LocalScriptDiscoverySheet._();

  @visibleForTesting
  static Future<LocalScriptDiscoveryResult> Function(String path)?
      debugDiscoverOverride;

  @visibleForTesting
  static Future<HikerArchiveImportResult> Function(String path)?
      debugImportFileOverride;

  @visibleForTesting
  static Future<List<String>?> Function()? debugPickFallbackFilesOverride;

  static Future<void> pickAndDiscover({
    required BuildContext context,
    Future<void> Function()? onImported,
  }) async {
    await StoragePermissionHelper.ensureExternalStorageAccessIfNeeded(context);
    if (!context.mounted) return;

    PickedDirectoryHandle? handle;
    try {
      handle = await NativeDirectoryPicker.pickDirectory(
        dialogTitle: '选择要扫描的本地脚本目录',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text('无法打开本地目录选择器：$e'),
          ),
        );
      }
      return;
    }

    if (handle == null) return;
    final dirPath = handle.path.trim();
    if (dirPath.isEmpty || !context.mounted) {
      await handle.release();
      return;
    }

    try {
      final discoverFn = debugDiscoverOverride;
      final result = discoverFn != null
          ? await discoverFn(dirPath)
          : await compute(
              (String path) => LocalScriptDiscoveryHelper.discover(path),
              dirPath,
            );
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => _DiscoveryResultDialog(
          result: result,
          onImported: onImported,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text('扫描本地脚本目录失败：$e'),
          ),
        );
      }
    } finally {
      await handle.release();
    }
  }
}

class _DiscoveryResultDialog extends StatefulWidget {
  final LocalScriptDiscoveryResult result;
  final Future<void> Function()? onImported;

  const _DiscoveryResultDialog({required this.result, this.onImported});

  @override
  State<_DiscoveryResultDialog> createState() => _DiscoveryResultDialogState();
}

class _DiscoveryResultDialogState extends State<_DiscoveryResultDialog> {
  final Set<String> _selectedPaths = <String>{};
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    for (final it in widget.result.items) {
      if (it.isSupportedImportFile) _selectedPaths.add(it.fullPath);
    }
  }

  Future<HikerArchiveImportResult> _importSinglePath(String filePath) {
    final override = LocalScriptDiscoverySheet.debugImportFileOverride;
    if (override != null) return override(filePath);
    return HikerArchiveImportService.instance.importFile(filePath);
  }

  Future<void> _importPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    setState(() => _importing = true);
    var successFiles = 0;
    var failedFiles = 0;
    var totalRules = 0;
    var totalSources = 0;
    String? firstError;
    try {
      for (final filePath in paths) {
        try {
          final res = await _importSinglePath(filePath);
          if (res.success) {
            successFiles++;
            totalRules += res.ruleCount;
            if (res.kind == HikerArchiveKind.pythonSource) {
              totalSources += res.assetFileCount;
            }
          } else {
            failedFiles++;
            firstError ??= res.message;
          }
        } catch (e) {
          failedFiles++;
          firstError ??= '$e';
        }
      }
      if (successFiles > 0 && widget.onImported != null) {
        await widget.onImported!();
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (successFiles > 0) {
        Navigator.of(context).pop();
      }
      final parts = <String>[
        if (totalRules > 0) '规则 $totalRules 条',
        if (totalSources > 0) '扩展源 $totalSources 个',
      ];
      final detail = parts.isEmpty ? '' : '（${parts.join("，")}）';
      final msg = failedFiles == 0
          ? '已导入 $successFiles 个脚本文件$detail'
          : (successFiles > 0
              ? '已导入 $successFiles 个文件$detail，$failedFiles 个失败${firstError != null ? "（$firstError）" : ""}'
              : '导入失败：${firstError ?? "未识别到可导入的规则或脚本"}');
      messenger?.showSnackBar(
        SnackBar(
          backgroundColor: successFiles == 0 ? Colors.red.shade700 : null,
          content: Text(msg),
        ),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importSelectedRules() async {
    final targets = widget.result.items
        .where((it) =>
            _selectedPaths.contains(it.fullPath) && it.isSupportedImportFile)
        .map((it) => it.fullPath)
        .toList();
    await _importPaths(targets);
  }

  Future<void> _pickAndImportFallbackFiles() async {
    List<String>? pickedPaths;
    final override = LocalScriptDiscoverySheet.debugPickFallbackFilesOverride;
    if (override != null) {
      pickedPaths = await override();
    } else {
      RuleClipboardDetector.instance.beginSuppress();
      try {
        final picked = await FilePicker.pickFiles(
          type: FileType.any,
          allowMultiple: true,
          dialogTitle: '选择本地脚本或规则包（支持多选）',
        );
        pickedPaths = picked?.files
            .map((f) => f.path)
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .toList();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade700,
              content: Text('无法打开文件选择器：$e'),
            ),
          );
        }
        return;
      } finally {
        RuleClipboardDetector.instance.endSuppress();
      }
    }
    if (!mounted || pickedPaths == null || pickedPaths.isEmpty) return;
    await _importPaths(pickedPaths);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final importableSelectedCount = r.items
        .where((it) =>
            _selectedPaths.contains(it.fullPath) && it.isSupportedImportFile)
        .length;
    final showFallbackPrimary =
        r.items.isEmpty || (r.accessError?.isNotEmpty ?? false);
    return AlertDialog(
      title: Text('目录扫描结果 (${r.items.length} 个 · ${r.elapsedMs}ms)'),
      content: SizedBox(
        width: 520,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '根目录: ${r.rootPath}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (r.accessError != null && r.accessError!.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.withOpacity(0.28)),
                ),
                child: Text(
                  r.accessError!,
                  style: TextStyle(fontSize: 12, color: Colors.red.shade700),
                ),
              ),
            if (r.truncated && r.truncatedReason != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '提示: ${r.truncatedReason}',
                  style: TextStyle(fontSize: 12, color: Colors.orange.shade700),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: r.items.isEmpty
                  ? Center(
                      child: Text(
                        r.accessError != null
                            ? '当前目录无法读取，可点击下方「改选文件」直接多选导入'
                            : '未发现 .py / .js / .json / .hiker / .hkzip / .hkpkg 文件',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: r.items.length,
                      itemBuilder: (ctx, i) {
                        final item = r.items[i];
                        final checked = _selectedPaths.contains(item.fullPath);
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          onChanged: _importing
                              ? null
                              : (v) => setState(() {
                                    if (v == true) {
                                      _selectedPaths.add(item.fullPath);
                                    } else {
                                      _selectedPaths.remove(item.fullPath);
                                    }
                                  }),
                          title: Text(item.relativePath,
                              overflow: TextOverflow.ellipsis),
                          subtitle: Text('.${item.ext} · ${item.size} B'),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: r.rootPath));
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('已复制目录路径到剪贴板')),
            );
          },
          child: const Text('复制目录'),
        ),
        if (showFallbackPrimary)
          FilledButton.tonal(
            onPressed: _importing ? null : _pickAndImportFallbackFiles,
            child: const Text('改选文件'),
          )
        else
          TextButton(
            onPressed: _importing ? null : _pickAndImportFallbackFiles,
            child: const Text('改选文件'),
          ),
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
        if (importableSelectedCount > 0)
          FilledButton(
            onPressed: _importing ? null : _importSelectedRules,
            child:
                Text(_importing ? '导入中...' : '导入选中文件 ($importableSelectedCount)'),
          ),
      ],
    );
  }
}
