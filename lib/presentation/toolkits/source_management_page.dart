import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_app_repository.dart';
import '../../core/engine/catvod/catvod_node_host_client.dart';
import '../../core/engine/python/hiker_python_runner.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';
import '../../domain/models/rule.dart';
import 'dsl_resource_edit_dialog.dart';
import 'dsl_resource_manage_rows.dart';
import 'dsl_resource_pack_widgets.dart';
import 'source_app_scope_helper.dart';
import 'yunshen_source_store.dart';

/// 独立全屏「源管理」页面（仅针对影客、枕音、云深三大已安装小程序分别治理各自真实数据源）
class SourceManagementPage extends StatefulWidget {
  final List<HikerRule>? rules;
  final String? initialAppId;
  final Dio? dio;

  const SourceManagementPage({super.key, this.rules, this.initialAppId, this.dio});

  @override
  State<SourceManagementPage> createState() => _SourceManagementPageState();
}

class _SourceManagementPageState extends State<SourceManagementPage> {
  List<ManagedSourceAppTarget> _apps = const [];
  List<ToolkitResourceEntry> _allEntries = const [];
  List<DslResourcePack> _allPacks = const [];
  List<Map<String, dynamic>> _yunshenRules = const [];
  String _selectedAppId = '';
  final Set<String> _selectedIds = {};
  final Map<String, String> _probeNotes = {};
  bool _loading = true;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      final rules = widget.rules ?? await AppDatabase.instance.getRuleSourceProjectionMetadata();
      final installedApps = await DslAppRepository.loadInstalledApps();
      final allEntries = await DslResourceSourceStore.loadAll();
      final allPacks = await DslResourcePackStore.loadAll();
      final apps = SourceAppScopeHelper.collectInstalledAppTargets(rules, installedApps: installedApps);
      final yunshenRules = apps.any((a) => a.isYunshen)
          ? await YunshenSourceStore.loadRules()
          : const <Map<String, dynamic>>[];

      var nextAppId = _selectedAppId;
      if (nextAppId.isEmpty && widget.initialAppId != null && apps.any((a) => a.id == widget.initialAppId)) {
        nextAppId = widget.initialAppId!;
      }
      if (!apps.any((a) => a.id == nextAppId)) {
        nextAppId = apps.isNotEmpty ? apps.first.id : '';
      }
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _allEntries = allEntries;
        _allPacks = allPacks;
        _yunshenRules = yunshenRules;
        _selectedAppId = nextAppId;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  ManagedSourceAppTarget? get _currentApp {
    for (final a in _apps) {
      if (a.id == _selectedAppId) return a;
    }
    return _apps.isNotEmpty ? _apps.first : null;
  }

  int _countForApp(ManagedSourceAppTarget target) => target.isYunshen
      ? _yunshenRules.length
      : SourceAppScopeHelper.filterEntriesForApp(target, _allEntries).length;

  void _selectApp(String appId) {
    if (_selectedAppId == appId) return;
    setState(() {
      _selectedAppId = appId;
      _selectedIds.clear();
    });
  }

  Future<void> _importYunshenJsonDialog() async {
    final ctrl = TextEditingController();
    final rawJson = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入云深搜源规则 (JSON)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: '粘贴规则 JSON（数组或单个规则对象，需含 name 字段）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('导入')),
        ],
      ),
    );
    ctrl.dispose();
    if (rawJson == null || rawJson.isEmpty) return;
    try {
      await YunshenSourceStore.importRawJson(rawJson);
      await _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('导入 JSON 失败: $e')));
      }
    }
  }

  Future<void> _probeUrlList(List<({String key, String url})> items) async {
    if (_probing || items.isEmpty) return;
    setState(() => _probing = true);
    final dio = widget.dio ?? Dio();
    await Future.wait(items.map((item) async {
      final sw = Stopwatch()..start();
      String note;
      if (!item.url.startsWith('http://') && !item.url.startsWith('https://')) {
        note = '本地脚本/未配 URL';
      } else {
        try {
          final resp = await dio.get<String>(
            item.url,
            options: Options(sendTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 4), validateStatus: (_) => true),
          );
          sw.stop();
          final code = resp.statusCode ?? 0;
          note = (code >= 200 && code < 400) ? '${sw.elapsedMilliseconds}ms 可用' : 'HTTP $code';
        } catch (_) {
          note = '连接超时';
        }
      }
      if (mounted) setState(() => _probeNotes[item.key] = note);
    }));
    if (mounted) setState(() => _probing = false);
  }

  Future<void> _batchProbeEntries(List<ToolkitResourceEntry> visible) async {
    if (_probing || visible.isEmpty) return;
    final targets = _selectedIds.isEmpty ? visible : visible.where((e) => _selectedIds.contains(e.id)).toList();
    setState(() => _probing = true);
    final dio = widget.dio ?? Dio();
    await Future.wait(targets.map((entry) async {
      String note;
      if (entry.isAppContributed) {
        note = entry.enabled ? '内置通道已启用' : '通道已停用';
      } else if (entry.kind == 'tvbox_jar') {
        note = Platform.isAndroid ? 'Android 可运行' : '仅 Android 可用';
      } else if (entry.kind == 'tvbox_cat') {
        final res = await CatVodNodeHostClient.instance.probeSource(entry.id, entry.baseUrl, dio);
        note = '${res['ok'] == true ? "${res['ms']}ms · " : ""}${res['note'] ?? ''}';
      } else if (entry.kind == 'tvbox_py') {
        final res = await HikerPythonRunner.dispatch({'action': 'probe', 'pyPath': entry.baseUrl, 'extend': entry.ext});
        note = res is Map ? '${res['note'] ?? (res['ok'] == true ? '可用' : '异常')}' : '探测失败';
      } else if (entry.kind == 'audio_custom_script') {
        note = entry.scriptCode.trim().isNotEmpty ? '音频脚本就绪' : '缺少脚本';
      } else if (!entry.baseUrl.trim().startsWith('http://') && !entry.baseUrl.trim().startsWith('https://')) {
        note = entry.cachedChannels.isNotEmpty ? '${entry.cachedChannels.length} 频道' : '本地源就绪';
      } else {
        final sw = Stopwatch()..start();
        try {
          final resp = await dio.get<String>(
            entry.baseUrl.trim(),
            options: Options(sendTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 4), validateStatus: (_) => true),
          );
          sw.stop();
          final code = resp.statusCode ?? 0;
          note = (code >= 200 && code < 400) ? '${sw.elapsedMilliseconds}ms 可用' : 'HTTP $code';
        } catch (_) {
          note = '连接超时';
        }
      }
      if (mounted) setState(() => _probeNotes[entry.id] = note);
    }));
    if (mounted) setState(() => _probing = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    final app = _currentApp;

    return Scaffold(
      appBar: AppBar(title: const Text('源管理')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _apps.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('暂未检测到已安装的「影客」「枕音」或「云深」小程序，请先导入后再管理对应源。', textAlign: TextAlign.center),
                  ),
                )
              : isWide
                  ? Row(
                      children: [
                        SizedBox(width: 224, child: _buildAppRail(theme)),
                        const VerticalDivider(width: 1),
                        Expanded(child: _buildWorkspace(theme, app!)),
                      ],
                    )
                  : Column(
                      children: [
                        _buildAppChipBar(theme),
                        const Divider(height: 1),
                        Expanded(child: _buildWorkspace(theme, app!)),
                      ],
                    ),
    );
  }

  Widget _buildAppRail(ThemeData theme) => ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        itemCount: _apps.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (ctx, idx) {
          final target = _apps[idx];
          final count = _countForApp(target);
          final selected = target.id == _selectedAppId;
          return ListTile(
            key: ValueKey('source_app_item_${target.id}'),
            selected: selected,
            selectedTileColor: theme.colorScheme.primaryContainer.withOpacity(0.55),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            leading: CircleAvatar(
              radius: 17,
              backgroundColor: theme.colorScheme.primary.withOpacity(selected ? 0.2 : 0.1),
              child: Text(target.title.characters.firstOrNull ?? '源', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
            ),
            title: Text(target.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            subtitle: Text(target.subtitle, maxLines: 1, style: TextStyle(fontSize: 11, color: theme.hintColor)),
            trailing: Text('$count', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? theme.colorScheme.primary : theme.hintColor)),
            onTap: () => _selectApp(target.id),
          );
        },
      );

  Widget _buildAppChipBar(ThemeData theme) => SizedBox(
        height: 54,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          itemCount: _apps.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (ctx, idx) {
            final target = _apps[idx];
            return ChoiceChip(
              key: ValueKey('source_app_chip_${target.id}'),
              label: Text('${target.title} (${_countForApp(target)})'),
              selected: target.id == _selectedAppId,
              onSelected: (_) => _selectApp(target.id),
            );
          },
        ),
      );

  Widget _buildWorkspace(ThemeData theme, ManagedSourceAppTarget app) =>
      app.isYunshen ? _buildYunshenWorkspace(theme, app) : _buildToolkitWorkspace(theme, app);

  Widget _buildYunshenWorkspace(ThemeData theme, ManagedSourceAppTarget app) {
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF21242D) : theme.colorScheme.surfaceContainerLow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${app.title} · 搜源规则管理', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text('直连读写云深专用搜源配置 aliSimpleRules.json（共 ${_yunshenRules.length} 条）', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('yunshen_import_json_btn'),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('导入 JSON'),
                onPressed: _importYunshenJsonDialog,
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
              DslManageActionPill(label: '全部启用', icon: Icons.check_circle_outline_rounded, onTap: _yunshenRules.isEmpty ? null : () async { await YunshenSourceStore.batchToggle(true); await _loadData(); }),
              DslManageActionPill(label: '全部禁用', icon: Icons.pause_circle_outline_rounded, onTap: _yunshenRules.isEmpty ? null : () async { await YunshenSourceStore.batchToggle(false); await _loadData(); }),
              DslManageActionPill(
                label: _probing ? '测速中...' : '全部测速',
                icon: Icons.speed_rounded,
                onTap: (!_probing && _yunshenRules.isNotEmpty)
                    ? () => _probeUrlList([for (final r in _yunshenRules) (key: 'ys_${r['name']}', url: '${r['basicUrl'] ?? ''}'.trim())])
                    : null,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _yunshenRules.isEmpty
              ? Center(child: Text('暂无云深搜源规则，可点击右上角「导入 JSON」添加或先在云深内初始化', style: TextStyle(color: theme.hintColor)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: _yunshenRules.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final r = _yunshenRules[idx];
                    final name = '${r['name'] ?? ''}'.trim();
                    final enabled = r['forbidden'] != true;
                    final url = '${r['basicUrl'] ?? ''}'.trim();
                    final note = _probeNotes['ys_$name'];
                    return Card(
                      elevation: 0,
                      color: cardBg,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: ListTile(
                        leading: Switch(
                          value: enabled,
                          onChanged: (v) async {
                            await YunshenSourceStore.toggleRule(name, v);
                            await _loadData();
                          },
                        ),
                        title: Text(name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                        subtitle: Text([if (url.isNotEmpty) url else '自定义搜源', enabled ? '已启用' : '已禁用', if (note != null) note].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(tooltip: '置顶', icon: const Icon(Icons.vertical_align_top_rounded, size: 18), onPressed: idx == 0 ? null : () async { await YunshenSourceStore.pinRule(name); await _loadData(); }),
                            IconButton(tooltip: '删除', icon: Icon(Icons.delete_outline_rounded, size: 18, color: Colors.red.shade400), onPressed: () async { await YunshenSourceStore.deleteRule(name); await _loadData(); }),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildToolkitWorkspace(ThemeData theme, ManagedSourceAppTarget app) {
    final visible = SourceAppScopeHelper.filterEntriesForApp(app, _allEntries);
    final packs = SourceAppScopeHelper.filterPacksForEntries(_allPacks, visible);
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF21242D) : theme.colorScheme.surfaceContainerLow;
    final hasSel = _selectedIds.isNotEmpty;
    final allSel = visible.isNotEmpty && visible.every((e) => _selectedIds.contains(e.id));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${app.title} · 源管理', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    Text('当前管理适配「${app.title}」的自带通道与外部${app.subtitle}源（共 ${visible.length} 条）', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('source_mgmt_add_btn'),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Text(app.primaryDomain == UnifiedSourceDomain.audio ? '添加音源' : '添加源'),
                onPressed: () async {
                  if (await SourceAppScopeHelper.openAddSourceForApp(context, app)) await _loadData();
                },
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
              if (app.supportsCompatMount)
                DslManageActionPill(label: '扩展兼容规则挂载', icon: Icons.tune_rounded, onTap: () => SourceAppScopeHelper.openMountPolicyForApp(context, app)),
              DslManageActionPill(
                label: allSel ? '取消全选' : '全选',
                icon: Icons.select_all_rounded,
                onTap: visible.isEmpty ? null : () => setState(() => allSel ? _selectedIds.removeAll(visible.map((e) => e.id)) : _selectedIds.addAll(visible.map((e) => e.id))),
              ),
              DslManageActionPill(
                label: _probing ? '测速中...' : (hasSel ? '测速 (${_selectedIds.length})' : '全部测速'),
                icon: Icons.speed_rounded,
                onTap: (!_probing && visible.isNotEmpty) ? () => _batchProbeEntries(visible) : null,
              ),
              DslManageActionPill(
                label: hasSel ? '删除 (${_selectedIds.length})' : '删除',
                icon: Icons.delete_outline_rounded,
                danger: true,
                onTap: hasSel ? () async { await DslResourceSourceStore.removeMany(_selectedIds); _selectedIds.clear(); await _loadData(); } : null,
              ),
            ],
          ),
        ),
        if (packs.isNotEmpty) DslResourcePackStrip(packs: packs, entries: visible, onChanged: _loadData),
        const Divider(height: 1),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text('「${app.title}」暂未配置任何数据源，可点击右上角添加', style: TextStyle(color: theme.hintColor)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: visible.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) => DslManagedSourceRow(
                    entry: visible[idx],
                    index: idx,
                    totalCount: visible.length,
                    checked: _selectedIds.contains(visible[idx].id),
                    probeNote: _probeNotes[visible[idx].id],
                    cardBg: cardBg,
                    onToggleSelect: () => setState(() { if (!_selectedIds.add(visible[idx].id)) _selectedIds.remove(visible[idx].id); }),
                    onToggleEnabled: (v) async { await DslResourceSourceStore.setEnabled(visible[idx].id, v); await _loadData(); },
                    onMoveUp: idx > 0 ? () async { final ids = visible.map((e) => e.id).toList(); final item = ids.removeAt(idx); ids.insert(idx - 1, item); await DslResourceSourceStore.reorderIds(ids); await _loadData(); } : null,
                    onMoveDown: idx + 1 < visible.length ? () async { final ids = visible.map((e) => e.id).toList(); final item = ids.removeAt(idx); ids.insert(idx + 1, item); await DslResourceSourceStore.reorderIds(ids); await _loadData(); } : null,
                    onOpenEdit: () async { final saved = await DslResourceEditDialog.show(ctx, visible[idx]); if (saved != null) await _loadData(); },
                  ),
                ),
        ),
      ],
    );
  }
}
