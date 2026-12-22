import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../core/dsl/dsl_app_repository.dart';
import '../../core/engine/audio_script_source_runner.dart';
import '../../core/engine/catvod/catvod_node_host_client.dart';
import '../../core/engine/python/hiker_python_runner.dart';
import '../../core/player/danmaku/logvar_danmaku_api_helper.dart';
import '../../core/toolkits/danmaku_source_bridge.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/file_json_source_adapter.dart';
import '../../core/toolkits/source_grant_models.dart';
import '../../core/toolkits/source_grant_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';
import '../../domain/models/rule.dart';
import 'dsl_resource_edit_dialog.dart';
import 'dsl_resource_manage_rows.dart';
import 'dsl_resource_pack_widgets.dart';
import 'grouped_source_list.dart';
import 'source_adapter_workspace.dart';
import 'source_app_scope_helper.dart';
import 'source_grant_dialog.dart';
import 'source_pool_panel.dart';
import 'yunshen_source_store.dart';

/// 独立全屏「源管理」页面：统一双视角（应用与授权 / 公共源池）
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
  Map<String, SourceGrantPolicy> _grantByApp = const {};
  Map<String, List<Map<String, dynamic>>> _adapterItemsByApp = const {};
  String _selectedAppId = '';
  int _topTab = 0; // 0: 应用与授权 | 1: 公共源池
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
      await DanmakuSourceBridge.refreshBeforeLoad(rules);
      final installedApps = await DslAppRepository.loadInstalledApps();
      final allEntries = await DslResourceSourceStore.loadAll();
      final allPacks = await DslResourcePackStore.loadAll();
      final baseApps = SourceAppScopeHelper.collectInstalledAppTargets(rules, installedApps: installedApps);
      final adapterApps = await SourceAppScopeHelper.collectAvailableAdapterTargets(
        rules,
        ruleFilesDirectoryOverride: YunshenSourceStore.ruleFilesDirOverride,
      );
      final apps = <ManagedSourceAppTarget>[
        ...baseApps,
        for (final a in adapterApps)
          if (!baseApps.any((b) => b.id == a.id)) a,
      ];
      final grantByApp = <String, SourceGrantPolicy>{};
      final adapterItems = <String, List<Map<String, dynamic>>>{};
      for (final a in apps) {
        if (a.usesFileAdapter) {
          adapterItems[a.id] = await _adapterFor(a).loadItems();
        } else {
          grantByApp[a.id] = await SourceAppScopeHelper.loadGrantForApp(a);
        }
      }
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
        _grantByApp = grantByApp;
        _adapterItemsByApp = adapterItems;
        _selectedAppId = nextAppId;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  FileJsonSourceStoreAdapter _adapterFor(ManagedSourceAppTarget app) => FileJsonSourceStoreAdapter(
        config: app.adapterConfig ?? YunshenSourceStore.config,
        ruleFilesDirectoryOverride: YunshenSourceStore.ruleFilesDirOverride,
        ruleTitle: app.title,
      );

  ManagedSourceAppTarget? get _currentApp {
    for (final a in _apps) {
      if (a.id == _selectedAppId) return a;
    }
    return _apps.isNotEmpty ? _apps.first : null;
  }

  int _countForApp(ManagedSourceAppTarget target) => target.usesFileAdapter
      ? (_adapterItemsByApp[target.id]?.length ?? 0)
      : SourceAppScopeHelper.filterEntriesForApp(target, _allEntries, grantPolicy: _grantByApp[target.id]).length;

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

  Future<void> _batchProbeEntries(List<ToolkitResourceEntry> targets) async {
    if (_probing || targets.isEmpty) return;
    setState(() => _probing = true);
    final dio = widget.dio ?? Dio();
    await Future.wait(targets.map((entry) async {
      String note;
      if (entry.isAppContributed) {
        note = entry.enabled ? '自带通道已启用' : '通道已停用';
      } else if (entry.kind == 'tvbox_jar') {
        note = Platform.isAndroid ? 'Android 可运行' : '仅 Android 可用';
      } else if (entry.kind == 'tvbox_cat') {
        final res = await CatVodNodeHostClient.instance.probeSource(entry.id, entry.baseUrl, dio);
        note = '${res['ok'] == true ? "${res['ms']}ms · " : ""}${res['note'] ?? ''}';
      } else if (entry.kind == 'tvbox_py') {
        final res = await HikerPythonRunner.dispatch({'action': 'probe', 'pyPath': entry.baseUrl, 'extend': entry.ext});
        note = res is Map ? '${res['note'] ?? (res['ok'] == true ? '可用' : '异常')}' : '探测失败';
      } else if (entry.kind == 'audio_custom_script') {
        final probe = await AudioScriptSourceRunner.probeScript(entry, dio);
        note = '${probe['note'] ?? (probe['ok'] == true ? '音频脚本就绪' : '脚本异常')}';
        if (probe['ok'] == true && probe['platforms'] is List) {
          final platforms = (probe['platforms'] as List).map((e) => '$e').where((s) => s.isNotEmpty).toList();
          final actions = probe['actions'] is List ? (probe['actions'] as List).map((e) => '$e').toList() : const <String>[];
          final qualities = probe['qualities'] is List ? (probe['qualities'] as List).map((e) => '$e').toList() : const <String>[];
          if (platforms.isNotEmpty || actions.isNotEmpty || qualities.isNotEmpty) {
            await DslResourceSourceStore.upsert(entry.copyWith(
              supportedPlatforms: platforms,
              supportedActions: actions,
              supportedQualities: qualities,
              lastOkAtMs: DateTime.now().millisecondsSinceEpoch,
            ));
          }
        }
      } else if (entry.kind == 'danmaku_api') {
        note = await LogVarDanmakuApiHelper.probeEndpointNote(entry.effectiveUrl, dio: dio);
      } else if (!entry.baseUrl.trim().startsWith('http')) {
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
    final isWide = DeepBreakpoints.canSplitColumns(MediaQuery.sizeOf(context).width);
    final app = _currentApp;

    return Scaffold(
      appBar: AppBar(
        title: const Text('源管理'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: 0, label: Text('应用与授权')),
                ButtonSegment(value: 1, label: Text('公共源池')),
              ],
              selected: {_topTab},
              onSelectionChanged: (s) => setState(() => _topTab = s.first),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _topTab == 1
              ? SourcePoolPanel(
                  allEntries: _allEntries,
                  allPacks: _allPacks,
                  probeNotes: _probeNotes,
                  probing: _probing,
                  onProbe: _batchProbeEntries,
                  onChanged: _loadData,
                )
              : _apps.isEmpty
                  ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('暂未检测到支持源管理的小程序，请先导入后再管理。', textAlign: TextAlign.center)))
                  : isWide
                      ? Row(children: [
                          SizedBox(width: 224, child: _buildAppRail(theme)),
                          const VerticalDivider(width: 1),
                          Expanded(child: _buildWorkspace(theme, app!)),
                        ])
                      : Column(children: [
                          _buildAppChipBar(theme),
                          const Divider(height: 1),
                          Expanded(child: _buildWorkspace(theme, app!)),
                        ]),
    );
  }

  Widget _buildAppRail(ThemeData theme) => ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        itemCount: _apps.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (ctx, idx) {
          final target = _apps[idx];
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
            trailing: Text('${_countForApp(target)}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? theme.colorScheme.primary : theme.hintColor)),
            onTap: () => setState(() {
              _selectedAppId = target.id;
              _selectedIds.clear();
            }),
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
              onSelected: (_) => setState(() {
                _selectedAppId = target.id;
                _selectedIds.clear();
              }),
            );
          },
        ),
      );

  Widget _buildWorkspace(ThemeData theme, ManagedSourceAppTarget app) => app.usesFileAdapter
      ? SourceAdapterWorkspace(
          app: app,
          adapter: _adapterFor(app),
          items: _adapterItemsByApp[app.id] ?? const <Map<String, dynamic>>[],
          probeNotes: _probeNotes,
          probing: _probing,
          onProbe: _probeUrlList,
          onChanged: _loadData,
        )
      : _buildToolkitWorkspace(theme, app);

  Future<void> _testAudioResolve(ToolkitResourceEntry entry) async {
    final platforms = entry.supportedPlatforms.isNotEmpty
        ? entry.supportedPlatforms
        : const ['wy', 'kw', 'kg', 'tx', 'mg'];
    var selectedTag = platforms.first;
    final idCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    final artistCtrl = TextEditingController();
    final params = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text('试调「${entry.title}」', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: selectedTag,
                  decoration: const InputDecoration(labelText: '目标平台', isDense: true, border: OutlineInputBorder()),
                  items: [for (final p in platforms) DropdownMenuItem(value: p, child: Text(p))],
                  onChanged: (v) { if (v != null) setDlgState(() => selectedTag = v); },
                ),
                const SizedBox(height: 10),
                TextField(controller: idCtrl, decoration: const InputDecoration(labelText: '歌曲 ID / rid / hash / songmid', isDense: true, border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: '歌名（可选）', isDense: true, border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: artistCtrl, decoration: const InputDecoration(labelText: '歌手（可选）', isDense: true, border: OutlineInputBorder())),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final rawId = idCtrl.text.trim();
                if (rawId.isEmpty) return;
                Navigator.pop(ctx, {
                  'sourceTag': selectedTag,
                  'id': rawId,
                  if (selectedTag == 'kw') 'kwRid': rawId,
                  if (selectedTag == 'kg') 'hash': rawId,
                  if (selectedTag == 'tx') 'songmid': rawId,
                  'title': titleCtrl.text.trim(),
                  'artist': artistCtrl.text.trim(),
                  'quality': 'auto',
                });
              },
              child: const Text('开始试调'),
            ),
          ],
        ),
      ),
    );
    idCtrl.dispose();
    titleCtrl.dispose();
    artistCtrl.dispose();
    if (params == null) return;

    final dio = widget.dio ?? Dio();
    final sw = Stopwatch()..start();
    final out = await AudioScriptSourceRunner.resolveAudio(entry, params, dio, bypassCache: true);
    sw.stop();
    final summary = out?['sourceSummary']?.toString() ?? '';
    final msg = out != null && '${out['url'] ?? ''}'.isNotEmpty
        ? '试调成功（${sw.elapsedMilliseconds}ms）${summary.isNotEmpty ? ' · $summary' : ''}'
        : '试调失败（${sw.elapsedMilliseconds}ms）：${AudioScriptSourceRunner.lastDiagnostic ?? '未返回有效直链'}';
    if (mounted) {
      setState(() => _probeNotes[entry.id] = out != null ? '${sw.elapsedMilliseconds}ms · ${out['quality'] ?? ''}' : '试调失败');
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Widget _buildToolkitWorkspace(ThemeData theme, ManagedSourceAppTarget app) {
    final policy = _grantByApp[app.id] ?? SourceGrantPolicy(appId: app.id, allowedDomains: app.allowedDomains);
    final split = SourceAppScopeHelper.splitByOwnership(app, _allEntries, grantPolicy: policy);
    final own = split.ownChannels;
    final ext = split.externalSources;
    final packs = SourceAppScopeHelper.filterPacksForEntries(_allPacks, ext);
    final cardBg = theme.brightness == Brightness.dark ? const Color(0xFF21242D) : theme.colorScheme.surfaceContainerLow;
    final grantLabel = switch (policy.mode) {
      SourceGrantMode.deny => '未授权外部源',
      SourceGrantMode.allowAll => '整域自动授权',
      SourceGrantMode.custom => '按包/源精确授权',
    };

    Widget buildRow(List<ToolkitResourceEntry> list, int idx, {required bool isExternal}) {
      final entry = list[idx];
      return DslManagedSourceRow(
        entry: entry,
        index: idx,
        totalCount: list.length,
        checked: _selectedIds.contains(entry.id),
        probeNote: _probeNotes[entry.id],
        cardBg: cardBg,
        onToggleSelect: () => setState(() { if (!_selectedIds.add(entry.id)) _selectedIds.remove(entry.id); }),
        onToggleEnabled: (v) async { await DslResourceSourceStore.setEnabled(entry.id, v); await _loadData(); },
        onMoveUp: idx > 0 ? () async { final ids = list.map((e) => e.id).toList(); final item = ids.removeAt(idx); ids.insert(idx - 1, item); await DslResourceSourceStore.reorderIds(ids); await _loadData(); } : null,
        onMoveDown: idx + 1 < list.length ? () async { final ids = list.map((e) => e.id).toList(); final item = ids.removeAt(idx); ids.insert(idx + 1, item); await DslResourceSourceStore.reorderIds(ids); await _loadData(); } : null,
        onRevokeGrant: isExternal ? () async { await SourceGrantStore.revokeSourceForApp(app.id, entry.id, declaredDomains: app.allowedDomains); await _loadData(); } : null,
        onTestResolve: (isExternal && entry.kind == 'audio_custom_script') ? () => _testAudioResolve(entry) : null,
        onOpenEdit: () async { final saved = await DslResourceEditDialog.show(context, entry); if (saved != null) await _loadData(); },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${app.title} · 源管理', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Text('$grantLabel · 自带 ${own.length} 条 · 已授权外部 ${ext.length} 条', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              ]),
            ),
            FilledButton.icon(
              key: const ValueKey('source_mgmt_add_btn'),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: Text(app.primaryDomain == UnifiedSourceDomain.audio ? '添加音源' : '添加源'),
              onPressed: () async { if (await SourceAppScopeHelper.openAddSourceForApp(context, app)) await _loadData(); },
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            DslManageActionPill(
              label: '授权策略',
              icon: Icons.verified_user_outlined,
              onTap: () async {
                final changed = await SourceGrantDialog.show(context, app: app, initialPolicy: policy, allEntries: _allEntries, allPacks: _allPacks);
                if (changed) await _loadData();
              },
            ),
            if (app.supportsCompatMount)
              DslManageActionPill(label: '扩展兼容规则挂载', icon: Icons.tune_rounded, onTap: () => SourceAppScopeHelper.openMountPolicyForApp(context, app)),
            DslManageActionPill(label: _probing ? '测速中...' : '全部测速', icon: Icons.speed_rounded, onTap: (!_probing && (own.isNotEmpty || ext.isNotEmpty)) ? () => _batchProbeEntries([...own, ...ext]) : null),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: (own.isEmpty && ext.isEmpty)
              ? Center(child: Text(policy.mode == SourceGrantMode.deny ? '当前未授权外部源，可点击「授权策略」开启' : '「${app.title}」暂未配置数据源，可点击右上角添加', style: TextStyle(color: theme.hintColor)))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    if (own.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('程序自带通道（仅启停与排序）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.hintColor)),
                      ),
                      for (var i = 0; i < own.length; i++) ...[if (i > 0) const SizedBox(height: 8), buildRow(own, i, isExternal: false)],
                    ],
                    if (own.isNotEmpty && ext.isNotEmpty) const SizedBox(height: 16),
                    if (ext.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('已授权外部源（公共源池 · 可取消授权）', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.hintColor)),
                      ),
                      GroupedSourceListView(
                        entries: ext,
                        packs: packs,
                        onChanged: _loadData,
                        onProbeGroup: _probing ? null : _batchProbeEntries,
                        rowBuilder: (list, i) => buildRow(list, i, isExternal: true),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
