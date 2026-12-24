import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/dsl_resource_pack_sync_service.dart';
import '../../core/toolkits/dsl_resource_source_store.dart';
import '../../core/toolkits/source_pool_share_codec.dart';
import 'dsl_resource_pack_widgets.dart';
import 'source_pool_export_dialog.dart';

/// 对齐移动端的「编辑资源」订阅包面板（支持主/备订阅地址编辑、重拉同步、代理/分类/优先级、导出分享与整包删除）
class DslResourcePackEditSheet extends StatefulWidget {
  final DslResourcePack pack;
  final int memberCount;

  const DslResourcePackEditSheet({
    super.key,
    required this.pack,
    required this.memberCount,
  });

  /// 返回 `true` 表示发生了修改或整包删除
  static Future<bool> show(
    BuildContext context,
    DslResourcePack pack, {
    int? memberCount,
  }) async {
    final count = memberCount ??
        (await DslResourceSourceStore.loadAll()).where((e) => e.packId == pack.id).length;
    if (!context.mounted) return false;
    final screenW = MediaQuery.sizeOf(context).width;
    if (screenW < 600) {
      final res = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => DslResourcePackEditSheet(pack: pack, memberCount: count),
      );
      return res == true;
    }
    final res = await showDialog<bool>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720),
          child: DslResourcePackEditSheet(pack: pack, memberCount: count),
        ),
      ),
    );
    return res == true;
  }

  @override
  State<DslResourcePackEditSheet> createState() => _DslResourcePackEditSheetState();
}

class _DslResourcePackEditSheetState extends State<DslResourcePackEditSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _urlCtrl;
  late List<String> _backupUrls;
  late String _homeCategoryMode;
  late String _searchPriority;
  late bool _isLive;
  late bool _proxyEnabled;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = widget.pack;
    _titleCtrl = TextEditingController(text: p.title);
    _groupCtrl = TextEditingController(text: p.group);
    _urlCtrl = TextEditingController(text: p.subscriptionUrl);
    _backupUrls = List<String>.from(p.backupUrls);
    _homeCategoryMode = p.homeCategoryMode;
    _searchPriority = p.searchPriority;
    _isLive = p.isLive;
    _proxyEnabled = p.proxyEnabled;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _groupCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  DslResourcePack _buildDraft() => widget.pack.copyWith(
        title: _titleCtrl.text.trim().isEmpty ? widget.pack.title : _titleCtrl.text.trim(),
        group: _groupCtrl.text.trim(),
        subscriptionUrl: _urlCtrl.text.trim(),
        backupUrls: _backupUrls.map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
        homeCategoryMode: _homeCategoryMode,
        searchPriority: _searchPriority,
        isLive: _isLive,
        proxyEnabled: _proxyEnabled,
      );

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : null,
      ),
    );
  }

  Future<void> _manageBackups() async {
    final next = await showDslBackupUrlsDialog(
      context,
      currentMainUrl: _urlCtrl.text.trim(),
      initialBackups: _backupUrls,
      onPromoteMainUrl: (promoted) => _urlCtrl.text = promoted,
    );
    if (next != null && mounted) {
      setState(() => _backupUrls = next);
    }
  }

  Future<void> _pickOption(String title, List<(String, String)> options, String current, ValueChanged<String> onPick) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            for (final opt in options)
              ListTile(
                title: Text(opt.$2),
                trailing: current == opt.$1 ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(ctx, opt.$1),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) setState(() => onPick(picked));
  }

  Future<void> _exportPack() async {
    final all = await DslResourceSourceStore.loadAll();
    final members = all.where((e) => e.packId == widget.pack.id).toList();
    if (!mounted) return;
    final draft = _buildDraft();
    final title = draft.title.trim().isNotEmpty ? draft.title.trim() : '订阅资源包';
    final payload = SourcePoolShareCodec.encodeSourcePoolJson(members, packs: [draft]);
    final category = draft.kind == 'live' ? 'video' : (draft.kind == 'tvbox' || draft.kind == 'catvod' ? 'video' : 'tool');
    await SourcePoolExportDialog.show(
      context,
      title: title,
      itemCount: members.length,
      jsonPayload: payload,
      suggestedFileName: '${draft.id}.json',
      plazaCategory: category,
    );
  }

  Future<void> _saveOnly() async {
    if (_busy) return;
    setState(() => _busy = true);
    await DslResourcePackSyncService.updatePackMetadataOnly(_buildDraft());
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _saveAndSync() async {
    if (_busy) return;
    setState(() => _busy = true);
    final res = await DslResourcePackSyncService.syncPack(_buildDraft());
    if (!mounted) return;
    setState(() => _busy = false);
    _toast(res.message, isError: !res.ok);
    if (res.ok) Navigator.of(context).pop(true);
  }

  Future<void> _confirmDeletePack() async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('删除整个资源包'),
        content: Text('确定删除「${widget.pack.title}」及其包含的 ${widget.memberCount} 个站点/条目吗？\n本地猫源沙箱目录也将一并清理，此操作不可撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('整包删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    final count = await DslResourcePackSyncService.deletePack(widget.pack.id);
    if (mounted) {
      _toast('已整包删除「${widget.pack.title}」（共清理 $count 条资源）');
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF171920) : const Color(0xFFF4F3EF);
    final card = isDark ? const Color(0xFF21242D) : Colors.white;
    final inputBg = isDark ? const Color(0xFF262A34) : const Color(0xFFE9E8E4);

    Widget inputBox(TextEditingController ctrl, IconData icon, String hint) => Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: inputBg, borderRadius: BorderRadius.circular(14)),
          child: Row(
            children: [
              Icon(icon, size: 18, color: theme.hintColor),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: ctrl,
                  decoration: InputDecoration(
                    hintText: hint,
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              if (ctrl.text.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(() => ctrl.clear()),
                  child: Icon(Icons.cancel_rounded, size: 16, color: theme.hintColor),
                ),
            ],
          ),
        );

    Widget navRow(IconData icon, String title, String trailing, VoidCallback onTap) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                Icon(icon, size: 18, color: theme.hintColor),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500))),
                Text(trailing, style: TextStyle(fontSize: 13, color: theme.hintColor)),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
              ],
            ),
          ),
        );

    String labelForHome(String v) => v == 'all' ? '全部' : (v == 'hidden' ? '隐藏' : '默认');
    String labelForSearch(String v) => v == 'high' ? '优先' : (v == 'low' ? '靠后' : '默认');

    return Material(
      color: bg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24), bottom: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '编辑资源 · ${widget.pack.badgeLabel} (${widget.memberCount})',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  children: [
                    inputBox(_titleCtrl, Icons.sell_outlined, '资源包名称'),
                    inputBox(_groupCtrl, Icons.folder_outlined, '分组（不填按类型自动分组）'),
                    inputBox(_urlCtrl, Icons.link_rounded, '主订阅链接 / 接口地址'),
                    navRow(Icons.alt_route_rounded, '备用地址', '${_backupUrls.length} 条', _manageBackups),
                    navRow(
                      Icons.home_outlined,
                      '首页分类',
                      labelForHome(_homeCategoryMode),
                      () => _pickOption(
                        '首页分类策略',
                        const [('default', '默认'), ('all', '全部展示'), ('hidden', '隐藏推荐')],
                        _homeCategoryMode,
                        (v) => _homeCategoryMode = v,
                      ),
                    ),
                    navRow(
                      Icons.search_rounded,
                      '搜索优先级',
                      labelForSearch(_searchPriority),
                      () => _pickOption(
                        '搜索优先级',
                        const [('default', '默认'), ('high', '优先展示'), ('low', '靠后展示')],
                        _searchPriority,
                        (v) => _searchPriority = v,
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(14)),
                      child: SwitchListTile(
                        secondary: const Icon(Icons.sensors_rounded, color: Colors.redAccent),
                        title: const Text('直播频道', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                        subtitle: const Text('这个源里的内容是直播频道时打开', style: TextStyle(fontSize: 11.5)),
                        value: _isLive,
                        onChanged: (v) => setState(() => _isLive = v),
                      ),
                    ),
                    navRow(Icons.ios_share_rounded, '导出 / 分享这个源', '复制配置', _exportPack),
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(14)),
                      child: SwitchListTile(
                        secondary: const Icon(Icons.public_rounded),
                        title: const Text('网络代理', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                        subtitle: const Text('这个资源包的请求与播放优先走代理访问', style: TextStyle(fontSize: 11.5)),
                        value: _proxyEnabled,
                        onChanged: (v) => setState(() => _proxyEnabled = v),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _busy ? null : _confirmDeletePack,
                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: Colors.red.shade600),
                    label: Text('整包删除', style: TextStyle(color: Colors.red.shade600)),
                  ),
                  const Spacer(),
                  OutlinedButton(onPressed: _busy ? null : _saveOnly, child: const Text('仅保存')),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy ? null : _saveAndSync,
                    child: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Text('保存并更新订阅'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
