import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/toolkits/dsl_source_projection_service.dart';
import '../../domain/models/rule.dart';
import '../components/tv_focusable_card.dart';

/// 自由壳「源展示策略与海阔规则按需挂载」弹窗（保持纯净展示且零破坏原海阔规则库）
class DslShellSourceMountSheet extends StatefulWidget {
  final String appId;
  final Future<List<HikerRule>> Function()? rulesLoaderOverride;

  const DslShellSourceMountSheet({
    super.key,
    this.appId = 'biecuile-shell-template',
    this.rulesLoaderOverride,
  });

  static Future<bool> show(
    BuildContext context, {
    String appId = 'biecuile-shell-template',
    Future<List<HikerRule>> Function()? rulesLoaderOverride,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DslShellSourceMountSheet(
        appId: appId,
        rulesLoaderOverride: rulesLoaderOverride,
      ),
    );
    return saved == true;
  }

  @override
  State<DslShellSourceMountSheet> createState() => _DslShellSourceMountSheetState();
}

class _DslShellSourceMountSheetState extends State<DslShellSourceMountSheet> {
  ShellSourceScopePolicy _policy = ShellSourceScopePolicy.pure;
  Set<String> _mounted = {};
  List<({HikerRule rule, HikerCompatTier tier})> _candidates = const [];
  String _query = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cfg = await DslSourceProjectionService.loadScopeConfig(widget.appId);
    final rawRules = await (widget.rulesLoaderOverride ?? AppDatabase.instance.getAllRules)();
    final list = <({HikerRule rule, HikerCompatTier tier})>[];
    for (final r in rawRules) {
      final tier = DslSourceProjectionService.evaluateHikerCompatibility(r);
      if (tier != HikerCompatTier.excluded) {
        list.add((rule: r, tier: tier));
      }
    }
    list.sort((a, b) {
      final aMounted = cfg.mountedRuleIds.contains(a.rule.id) ? 0 : 1;
      final bMounted = cfg.mountedRuleIds.contains(b.rule.id) ? 0 : 1;
      if (aMounted != bMounted) return aMounted.compareTo(bMounted);
      return a.tier.index.compareTo(b.tier.index) != 0
          ? b.tier.index.compareTo(a.tier.index)
          : a.rule.title.compareTo(b.rule.title);
    });
    if (!mounted) return;
    setState(() {
      _policy = cfg.policy;
      _mounted = Set.of(cfg.mountedRuleIds);
      _candidates = list;
      _loading = false;
    });
  }

  Future<void> _saveAndClose() async {
    await DslSourceProjectionService.saveScopeConfig(
      widget.appId,
      ShellSourceScopeConfig(policy: _policy, mountedRuleIds: _mounted),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sheetBg = isDark ? const Color(0xFF171920) : const Color(0xFFF6F5F0);
    final cardBg = isDark ? const Color(0xFF21242D) : Colors.white;
    final kw = _query.trim().toLowerCase();
    final filtered = kw.isEmpty
        ? _candidates
        : _candidates.where((c) => c.rule.title.toLowerCase().contains(kw)).toList();

    return FocusScope(
      autofocus: true,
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
                _buildHeader(theme),
                _buildPolicySelector(theme),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: '筛选可挂载到本壳的海阔影视小程序（共 ${_candidates.length} 条）...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor: cardBg,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                      : filtered.isEmpty
                          ? Center(child: Text('暂无可挂载的存量海阔规则', style: TextStyle(color: theme.hintColor)))
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (_, idx) => _buildRuleRow(theme, cardBg, filtered[idx]),
                            ),
                ),
                _buildFooter(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 14, 8),
      child: Row(
        children: [
          Icon(Icons.filter_alt_rounded, color: theme.colorScheme.primary, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('源展示策略与海阔规则挂载', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
          ),
          IconButton(onPressed: () => Navigator.of(context).pop(false), icon: const Icon(Icons.close_rounded, size: 20)),
        ],
      ),
    );
  }

  Widget _buildPolicySelector(ThemeData theme) {
    const modes = [
      (policy: ShellSourceScopePolicy.pure, title: '纯净模式 (推荐)', desc: '仅原生源 + 下方已勾选'),
      (policy: ShellSourceScopePolicy.compatible, title: '智能兼容', desc: '自动纳入手四段式影视规则'),
      (policy: ShellSourceScopePolicy.all, title: '全量显示', desc: '展示全部非工具海阔规则'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (final m in modes)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => setState(() => _policy = m.policy),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: _policy == m.policy ? theme.colorScheme.primary.withOpacity(0.14) : theme.cardColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _policy == m.policy ? theme.colorScheme.primary : theme.dividerColor,
                        width: _policy == m.policy ? 1.5 : 0.8,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _policy == m.policy ? theme.colorScheme.primary : null)),
                        const SizedBox(height: 2),
                        Text(m.desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRuleRow(ThemeData theme, Color cardBg, ({HikerRule rule, HikerCompatTier tier}) entry) {
    final checked = _mounted.contains(entry.rule.id);
    final isCompat = entry.tier == HikerCompatTier.compatible;
    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() {
        if (!checked) {
          _mounted.add(entry.rule.id);
        } else {
          _mounted.remove(entry.rule.id);
        }
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: checked ? theme.colorScheme.primary : theme.dividerColor.withOpacity(0.5)),
        ),
        child: Row(
          children: [
            Icon(checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: checked ? theme.colorScheme.primary : Colors.grey, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.rule.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text(
                    '${entry.rule.group ?? '默认'} · ${isCompat ? '四段式兼容' : '部分兼容(建议原容器)'}',
                    style: TextStyle(fontSize: 11, color: isCompat ? const Color(0xFF10B981) : theme.hintColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: Row(
        children: [
          Text('已显式挂载 ${_mounted.length} 条', style: TextStyle(fontSize: 12, color: theme.hintColor)),
          const Spacer(),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          const SizedBox(width: 8),
          FilledButton(onPressed: _saveAndClose, child: const Text('应用并刷新')),
        ],
      ),
    );
  }
}
