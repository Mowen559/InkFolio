import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/engine/bridge/local_script_discovery_helper.dart';
import '../../../core/engine/bridge/storage_permission_helper.dart';
import '../../../core/market/import/hiker_archive_import_service.dart';
import '../../../core/market/import/hiker_archive_models.dart';

/// 本地脚本文件夹可控递归探索与白盒按需导入对话框
class LocalScriptDiscoverySheet {
  LocalScriptDiscoverySheet._();

  static Future<void> pickAndDiscover({
    required BuildContext context,
    Future<void> Function()? onImported,
  }) async {
    await StoragePermissionHelper.ensureExternalStorageAccessIfNeeded(context);
    final dirPath = await FilePicker.getDirectoryPath(dialogTitle: '选择要扫描的本地脚本目录');
    if (dirPath == null || dirPath.trim().isEmpty || !context.mounted) return;

    final result = await compute(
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

  Future<void> _importSelectedRules() async {
    final targets = widget.result.items
        .where((it) => _selectedPaths.contains(it.fullPath) && it.isSupportedImportFile)
        .toList();
    if (targets.isEmpty) return;
    setState(() => _importing = true);
    var totalRules = 0;
    var totalSources = 0;
    try {
      for (final item in targets) {
        final res = await HikerArchiveImportService.instance.importFile(item.fullPath);
        if (res.success) {
          totalRules += res.ruleCount;
          if (res.kind == HikerArchiveKind.pythonSource) totalSources += res.assetFileCount;
        }
      }
      if (widget.onImported != null) await widget.onImported!();
      if (!mounted) return;
      Navigator.of(context).pop();
      final parts = <String>[
        if (totalRules > 0) '规则 $totalRules 条',
        if (totalSources > 0) '扩展源 $totalSources 个',
      ];
      final detail = parts.isEmpty ? '' : '（${parts.join("，")}）';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入 ${targets.length} 个脚本文件$detail')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final importableSelectedCount = r.items
        .where((it) => _selectedPaths.contains(it.fullPath) && it.isSupportedImportFile)
        .length;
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
                  ? const Center(child: Text('未发现 .py / .js / .json / .hiker 文件'))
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
                          title: Text(item.relativePath, overflow: TextOverflow.ellipsis),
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
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已复制目录路径到剪贴板')),
            );
          },
          child: const Text('复制目录'),
        ),
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
        if (importableSelectedCount > 0)
          FilledButton(
            onPressed: _importing ? null : _importSelectedRules,
            child: Text(_importing ? '导入中...' : '导入选中文件 ($importableSelectedCount)'),
          ),
      ],
    );
  }
}
