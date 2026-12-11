import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/dsl/dsl_host_bridge.dart';
import '../../core/engine/catvod/catvod_node_host_client.dart';
import '../../core/engine/python/hiker_python_runner.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_pack_sync_service.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_resource_edit_dialog.dart';
import 'dsl_resource_pack_widgets.dart';

/// 影客 / 自由壳「资源批量管理」弹窗抽屉（支持遥控器 D-Pad 多选、批量改分组、批量测速与删除）
class DslResourceManageSheet extends StatefulWidget {
  final Dio? dio;
  final String? initialPackKind;
  final String? initialPackId;
  final String? titleOverride;

  const DslResourceManageSheet({
    super.key,
    this.dio,
    this.initialPackKind,
    this.initialPackId,
    this.titleOverride,
  });

  static Future<bool> show(
    BuildContext context, {
    Dio? dio,
    String? initialPackKind,
    String? initialPackId,
    String? titleOverride,
  }) async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DslResourceManageSheet(
        dio: dio,
        initialPackKind: initialPackKind,
        initialPackId: initialPackId,
        titleOverride: titleOverride,
      ),
    );
    return changed == true;
  }

  @override
  State<DslResourceManageSheet> createState() => _DslResourceManageSheetState();
}

class _DslResourceManageSheetState extends State<DslResourceManageSheet> {
  List<ToolkitResourceEntry> _entries = const [];
  List<DslResourcePack> _packs = const [];
  final Set<String> _selectedIds = {};
  final Map<String, String> _probeNotes = {};
  String _activeGroup = '';
  bool _loading = true;
  bool _probing = false;
  bool _mutated = false;

  List<ToolkitResourceEntry> get _visibleEntries => _activeGroup.isEmpty
      ? _entries
      : _entries.where((e) => (e.group.isEmpty ? '其他' : e.group) == _activeGroup).toList();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (widget.initialPackKind == 'catvod') {
      await DslResourcePackSyncService.adoptLegacyCatVodEntries();
    }
    final allItems = await DslResourceSourceStore.loadAll();
    final allPacks = await DslResourcePackStore.loadAll();
    final kindFilter = widget.initialPackKind?.trim() ?? '';
    final packFilter = widget.initialPackId?.trim() ?? '';
    final packs = kindFilter.isNotEmpty
        ? allPacks.where((p) => p.kind == kindFilter).toList()
        : (packFilter.isNotEmpty ? allPacks.where((p) => p.id == packFilter).toList() : allPacks);
    final items = packFilter.isNotEmpty
        ? allItems.where((e) => e.packId == packFilter).toList()
        : (kindFilter == 'catvod'
            ? allItems.where((e) => e.kind == 'tvbox_cat').toList()
            : allItems);
    if (!mounted) return;
    setState(() {
      _entries = items;
      _packs = packs;
      _selectedIds.removeWhere((id) => !items.any((e) => e.id == id));
      if (_activeGroup.isNotEmpty && !items.any((e) => (e.group.isEmpty ? '其他' : e.group) == _activeGroup)) {
        _activeGroup = '';
      }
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
    final visible = _visibleEntries;
    final allVisibleSelected = visible.isNotEmpty && visible.every((e) => _selectedIds.contains(e.id));
    setState(() {
      if (allVisibleSelected) {
        _selectedIds.removeAll(visible.map((e) => e.id));
      } else {
        _selectedIds.addAll(visible.map((e) => e.id));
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

  Widget _buildGroupChips(ThemeData theme) {
    final counts = <String, int>{};
    for (final e in _entries) {
      final g = e.group.isEmpty ? '其他' : e.group;
      counts[g] = (counts[g] ?? 0) + 1;
    }
    if (counts.length <= 1) return const SizedBox.shrink();
    final accent = theme.colorScheme.primary;
    final groups = counts.keys.toList();
    Widget chip(String key, String label) {
      final active = _activeGroup == key;
      return TvFocusable(
        scaleMultiplier: 1.02,
        showFocusShadow: false,
        showFocusBorder: false,
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _activeGroup = key),
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? accent
                : (focused ? accent.withOpacity(0.14) : theme.colorScheme.surfaceContainerHighest.withOpacity(0.45)),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: focused && !active ? accent : Colors.transparent, width: 1),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? Colors.white : theme.colorScheme.onSurface),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip('', '全部 (${_entries.length})'),
            for (final g in groups) ...[const SizedBox(width: 6), chip(g, '$g (${counts[g]})')],
          ],
        ),
      ),
    );
  }

  Widget _buildResourceRow(BuildContext context, ThemeData theme, Color cardBg, ToolkitResourceEntry e, int idx) {
    final checked = _selectedIds.contains(e.id);
    final probeNote = _probeNotes[e.id];
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    Future<void> openEdit() async {
      final saved = await DslResourceEditDialog.show(context, e);
      if (saved != null) {
        _mutated = true;
        await _reload();
      }
    }

    return TvFocusable(
      autoFocus: idx == 0,
      scaleMultiplier: 1.012,
      showFocusBorder: false,
      showFocusShadow: false,
      borderRadius: BorderRadius.circular(14),
      onTap: () => _toggleSelect(e.id),
      onLongPress: openEdit,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: focused
              ? accent.withOpacity(isDark ? 0.18 : 0.08)
              : (checked ? accent.withOpacity(isDark ? 0.12 : 0.05) : cardBg),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: focused ? accent : (checked ? accent.withOpacity(0.55) : Colors.grey.withOpacity(0.18)),
            width: focused ? 1.6 : (checked ? 1.2 : 0.9),
          ),
        ),
        child: Row(
          children: [
            Icon(
              checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
              color: (checked || focused) ? accent : Colors.grey,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    style: TextStyle(fontSize: 14, fontWeight: (focused || checked) ? FontWeight.w700 : FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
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
            ExcludeFocus(
              child: IconButton(
                tooltip: '编辑资源',
                icon: Icon(Icons.edit_outlined, size: 18, color: focused ? accent : theme.hintColor),
                onPressed: openEdit,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF171920) : const Color(0xFFF6F5F0);
    final cardBg = isDark ? const Color(0xFF21242D) : Colors.white;
    final hasSel = _selectedIds.isNotEmpty;
    final visible = _visibleEntries;
    final allVisibleSelected = visible.isNotEmpty && visible.every((e) => _selectedIds.contains(e.id));

    final screenW = MediaQuery.sizeOf(context).width;
    final isNarrow = screenW < 520;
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
        insetPadding: isNarrow
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 16)
            : const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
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
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.titleOverride?.trim().isNotEmpty == true ? widget.titleOverride! : '批量管理资源',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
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
                      DslManageActionPill(
                        label: '源策略',
                        icon: Icons.tune_rounded,
                        onTap: () async {
                          final changed = await DslHostBridge.handleOpenHost(context, 'toolkitSourceScope');
                          _mutated = _mutated || changed;
                        },
                      ),
                      DslManageActionPill(
                        label: '环境检测',
                        icon: Icons.memory_rounded,
                        onTap: () => DslHostBridge.handleOpenHost(context, 'toolkitEnvDetector'),
                      ),
                      DslManageActionPill(
                        label: '规则仓库',
                        icon: Icons.storefront_rounded,
                        onTap: () {
                          Navigator.of(context).pop(_mutated);
                          DslHostBridge.handleOpenHost(context, 'ruleManager');
                        },
                      ),
                      DslManageActionPill(
                        label: allVisibleSelected ? '取消全选' : '全选',
                        icon: Icons.select_all_rounded,
                        onTap: visible.isEmpty ? null : _toggleSelectAll,
                      ),
                      DslManageActionPill(
                        label: hasSel ? '改分组 (${_selectedIds.length})' : '改分组',
                        icon: Icons.folder_open_rounded,
                        onTap: hasSel ? _batchMoveGroup : null,
                      ),
                      DslManageActionPill(
                        label: _probing ? '测速中...' : (hasSel ? '测速 (${_selectedIds.length})' : '全部测速'),
                        icon: Icons.speed_rounded,
                        onTap: (!_probing && _entries.isNotEmpty) ? _batchProbe : null,
                      ),
                      DslManageActionPill(
                        label: hasSel ? '删除 (${_selectedIds.length})' : '删除',
                        icon: Icons.delete_outline_rounded,
                        danger: true,
                        onTap: hasSel ? _batchDelete : null,
                      ),
                    ],
                  ),
                ),
                if (!_loading && _packs.isNotEmpty)
                  DslResourcePackStrip(
                    packs: _packs,
                    entries: _entries,
                    onChanged: () async {
                      _mutated = true;
                      await _reload();
                    },
                  ),
                if (!_loading && _entries.isNotEmpty) _buildGroupChips(theme),
                const Divider(height: 1),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                      : visible.isEmpty
                          ? const Center(child: Text('暂无已导入资源，可点击右上角 + 添加', style: TextStyle(color: Colors.grey)))
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                              itemCount: visible.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (ctx, idx) => _buildResourceRow(ctx, theme, cardBg, visible[idx], idx),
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
