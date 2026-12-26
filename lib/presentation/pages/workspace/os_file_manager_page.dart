import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/device/device_style_profile.dart';
import '../../../core/market/os_file_open_coordinator.dart';
import '../../../core/platform/os_file_workspace_service.dart';
import '../../theme/deep_ui_tokens.dart';

/// 异步安全文件管理页（桌面支持显式授权目录，移动/TV 仅限应用沙盒）。
class OsFileManagerPage extends StatefulWidget {
  final OsFileWorkspaceService? service;

  const OsFileManagerPage({super.key, this.service});

  @override
  State<OsFileManagerPage> createState() => _OsFileManagerPageState();
}

class _OsFileManagerPageState extends State<OsFileManagerPage> {
  OsFileWorkspaceService get _service => widget.service ?? OsFileWorkspaceService.instance;
  String? _currentDir;
  List<OsFileEntry> _entries = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  Future<void> _boot() async {
    if (!mounted) return;
    final profile = DeviceStyleProfileResolver.ofContext(context);
    await _service.init(profile: profile);
    final initial = _service.roots.isNotEmpty ? _service.roots.first.path : null;
    if (initial != null) {
      await _openDir(initial);
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _openDir(String path) async {
    setState(() {
      _loading = true;
      _error = null;
      _currentDir = path;
    });
    try {
      final list = await _service.listDirectory(path);
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _grantFolder(DeviceStyleProfile profile) async {
    final picked = await FilePicker.getDirectoryPath(dialogTitle: '选择授权目录');
    if (picked == null || picked.trim().isEmpty) return;
    try {
      final root = await _service.grantDirectory(picked, profile: profile);
      if (root != null) await _openDir(root.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _rename(OsFileEntry entry) async {
    final ctrl = TextEditingController(text: entry.name);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('确定')),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || next.trim().isEmpty || _currentDir == null) return;
    try {
      await _service.renameEntry(entry.path, next);
      await _openDir(_currentDir!);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _delete(OsFileEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定删除「${entry.name}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || _currentDir == null) return;
    try {
      await _service.deleteEntry(entry.path);
      await _openDir(_currentDir!);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final profile = tokens.styleProfile;
    final current = _currentDir;
    final isRoot = current != null && _service.roots.any((r) => p.equals(r.path, current));

    return Scaffold(
      appBar: AppBar(
        title: const Text('文件工作区'),
        actions: [
          if (profile.isDesktop)
            TextButton.icon(
              onPressed: () => _grantFolder(profile),
              icon: const Icon(Icons.create_new_folder_outlined, size: 18),
              label: const Text('授权目录'),
            ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              children: [
                for (final root in _service.roots)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(root.label),
                      selected: current != null && (p.equals(current, root.path) || p.isWithin(root.path, current)),
                      onSelected: (_) => unawaited(_openDir(root.path)),
                    ),
                  ),
              ],
            ),
          ),
          if (current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  if (!isRoot)
                    IconButton(
                      icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                      tooltip: '上一级',
                      onPressed: () => unawaited(_openDir(p.dirname(current))),
                    ),
                  Expanded(
                    child: Text(current, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: tokens.textMuted)),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)))
                    : _entries.isEmpty
                        ? Center(child: Text('目录为空', style: TextStyle(color: tokens.textMuted)))
                        : ListView.builder(
                            itemCount: _entries.length,
                            itemBuilder: (_, idx) {
                              final item = _entries[idx];
                              return ListTile(
                                leading: Icon(item.isDirectory ? Icons.folder_rounded : Icons.insert_drive_file_outlined, color: item.isDirectory ? tokens.accent : tokens.textMuted),
                                title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(item.isDirectory ? '文件夹' : _formatSize(item.sizeBytes), style: TextStyle(fontSize: 11.5, color: tokens.textMuted)),
                                onTap: () {
                                  if (item.isDirectory) {
                                    unawaited(_openDir(item.path));
                                  } else {
                                    OsFileOpenCoordinator.instance.enqueueFilePath(item.path);
                                  }
                                },
                                trailing: PopupMenuButton<String>(
                                  onSelected: (act) => act == 'rename' ? _rename(item) : _delete(item),
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'rename', child: Text('重命名')),
                                    PopupMenuItem(value: 'delete', child: Text('删除')),
                                  ],
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
