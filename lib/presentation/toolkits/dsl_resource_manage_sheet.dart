import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/engine/catvod/catvod_node_host_client.dart';
import '../../core/engine/python/hiker_python_runner.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_resource_edit_dialog.dart';

/// 影客 / 自由壳「资源批量管理」弹窗抽屉（支持遥控器 D-Pad 多选、批量改分组、批量测速与删除）
class DslResourceManageSheet extends StatefulWidget {
  final Dio? dio;

  const DslResourceManageSheet({super.key, this.dio});

  static Future<bool> show(BuildContext context, {Dio? dio}) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DslResourceManageSheet(dio: dio),
    );
    return changed == true;
  }

  @override
  State<DslResourceManageSheet> createState() => _DslResourceManageSheetState();
}

class _DslResourceManageSheetState extends State<DslResourceManageSheet> {
  List<ToolkitResourceEntry> _entries = const [];
  final Set<String> _selectedIds = {};
  final Map<String, String> _probeNotes = {};
  bool _loading = true;
  bool _probing = false;
  bool _mutated = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await DslResourceSourceStore.loadAll();
    if (!mounted) return;
    setState(() {
      _entries = items;
      _selectedIds.removeWhere((id) => !items.any((e) => e.id == id));
      _loading = false;
    });
  }

  void _toggleSelect(String id) {
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selectedIds.length == _entries.length) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(_entries.map((e) => e.id));
      }
    });
  }

  Future<void> _batchMoveGroup() async {
    if (_selectedIds.isEmpty) return;
    final ctrl = TextEditingController();
    final groupName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('批量移动分组'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '目标分组名称',
            hintText: '例如：常用源 / 备用 / 4K',
            isDense: true,
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (groupName == null || groupName.isEmpty) return;
    await DslResourceSourceStore.updateGroup(_selectedIds, groupName);
    _mutated = true;
    await _reload();
  }

  Future<void> _batchDelete() async {
    if (_selectedIds.isEmpty) return;
    await DslResourceSourceStore.removeMany(_selectedIds);
    _selectedIds.clear();
    _mutated = true;
    await _reload();
  }

  Future<void> _batchProbe() async {
    if (_probing || _entries.isEmpty) return;
    final targets = _selectedIds.isEmpty
        ? _entries
        : _entries.where((e) => _selectedIds.contains(e.id)).toList();
    setState(() => _probing = true);
    final dio = widget.dio ?? Dio();
    await Future.wait(targets.map((entry) async {
      final note = await _probeSingle(entry, dio);
      if (mounted) {
        setState(() => _probeNotes[entry.id] = note);
      }
    }));
    if (mounted) setState(() => _probing = false);
  }

  Future<String> _probeSingle(ToolkitResourceEntry entry, Dio dio) async {
    if (entry.kind == 'tvbox_jar') {
      return Platform.isAndroid ? 'Android 可运行' : '仅 Android 可用';
    }
    if (entry.kind == 'tvbox_cat') {
      final res = await CatVodNodeHostClient.instance.probeSource(entry.id, entry.baseUrl, dio);
      return '${res['ok'] == true ? "${res['ms']}ms · " : ""}${res['note'] ?? ''}';
    }
    if (entry.kind == 'tvbox_py') {
      final res = await HikerPythonRunner.dispatch({
        'action': 'probe',
        'pyPath': entry.baseUrl,
        'extend': entry.ext,
      });
      return res is Map ? '${res['note'] ?? (res['ok'] == true ? '可用' : '异常')}' : '探测失败';
    }
    final url = entry.baseUrl.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return entry.cachedChannels.isNotEmpty ? '${entry.cachedChannels.length} 频道' : '本地源就绪';
    }
    final sw = Stopwatch()..start();
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(sendTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 4), validateStatus: (_) => true),
      );
      sw.stop();
      final code = resp.statusCode ?? 0;
      return (code >= 200 && code < 400) ? '${sw.elapsedMilliseconds}ms 可用' : 'HTTP $code';
    } catch (_) {
      return '连接超时';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF171920) : const Color(0xFFF6F5F0);
    final cardBg = isDark ? const Color(0xFF21242D) : Colors.white;
    final hasSel = _selectedIds.isNotEmpty;

    return FocusScope(
      autofocus: true,
      onKeyEvent: (node, evt) {
        if (evt is KeyDownEvent &&
            (evt.logicalKey == LogicalKeyboardKey.escape || evt.logicalKey == LogicalKeyboardKey.goBack)) {
          Navigator.of(context).pop(_mutated);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: Material(
            color: sheetBg,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 14, 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('批量管理资源', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ),
                      TextButton(
                        onPressed: () async {
                          final changed = await DslHostBridge.handleOpenHost(context, 'toolkitSourceScope');
                          _mutated = _mutated || changed;
                        },
                        child: const Text('源策略'),
                      ),
                      TextButton(
                        onPressed: () => DslHostBridge.handleOpenHost(context, 'toolkitEnvDetector'),
                        child: const Text('环境检测'),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop(_mutated);
                          DslHostBridge.handleOpenHost(context, 'ruleManager');
                        },
                        child: const Text('规则仓库'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => Navigator.of(context).pop(_mutated),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _ActionPill(
                        label: _selectedIds.length == _entries.length && _entries.isNotEmpty ? '取消全选' : '全选',
                        icon: Icons.select_all_rounded,
                        onTap: _entries.isEmpty ? null : _toggleSelectAll,
                      ),
                      _ActionPill(
                        label: hasSel ? '改分组 (${_selectedIds.length})' : '改分组',
                        icon: Icons.folder_open_rounded,
                        onTap: hasSel ? _batchMoveGroup : null,
                      ),
                      _ActionPill(
                        label: _probing ? '测速中...' : (hasSel ? '测速 (${_selectedIds.length})' : '全部测速'),
                        icon: Icons.speed_rounded,
                        onTap: (!_probing && _entries.isNotEmpty) ? _batchProbe : null,
                      ),
                      _ActionPill(
                        label: hasSel ? '删除 (${_selectedIds.length})' : '删除',
                        icon: Icons.delete_outline_rounded,
                        danger: true,
                        onTap: hasSel ? _batchDelete : null,
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                      : _entries.isEmpty
                          ? const Center(child: Text('暂无已导入资源，可点击右上角 + 添加', style: TextStyle(color: Colors.grey)))
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                              itemCount: _entries.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (ctx, idx) {
                                final e = _entries[idx];
                                final checked = _selectedIds.contains(e.id);
                                final probeNote = _probeNotes[e.id];
                                return Container(
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: checked ? theme.colorScheme.primary : Colors.grey.withOpacity(0.18),
                                      width: checked ? 1.4 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TvFocusable(
                                          autoFocus: idx == 0,
                                          borderRadius: BorderRadius.circular(14),
                                          onTap: () => _toggleSelect(e.id),
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(14, 11, 4, 11),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                                  color: checked ? theme.colorScheme.primary : Colors.grey,
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(e.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        '${e.badgeLabel}${e.group.isNotEmpty ? " · ${e.group}" : ""}${probeNote != null ? " · $probeNote" : ""}',
                                                        style: TextStyle(fontSize: 11.5, color: theme.textTheme.bodySmall?.color?.withOpacity(0.75)),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: '编辑资源',
                                        icon: Icon(Icons.edit_outlined, size: 18, color: theme.hintColor),
                                        onPressed: () async {
                                          final saved = await DslResourceEditDialog.show(context, e);
                                          if (saved != null) {
                                            _mutated = true;
                                            await _reload();
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool danger;
  final VoidCallback? onTap;

  const _ActionPill({required this.label, required this.icon, this.danger = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    final fg = !enabled ? Colors.grey : (danger ? Colors.red.shade600 : theme.colorScheme.onSurface);
    return TvFocusable(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(enabled ? 0.55 : 0.25),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
          ],
        ),
      ),
    );
  }
}
