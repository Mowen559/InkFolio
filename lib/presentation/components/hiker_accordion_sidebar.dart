import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';
import 'hiker_sidebar_checkin_bar.dart';
import 'hiker_sidebar_profile_entry.dart';
import 'hiker_sidebar_secondary_pane.dart';
import 'tv_focusable_card.dart';

/// Shared two-column mini-app switching surface:
/// Column 1 stays strictly minimalist (compact profile + core functional entries only; no expanded group wall).
/// Column 2 reacts dynamically to Column 1 (default Search-linked + compact Group dropdown + inspect preview card).
class HikerAccordionSidebar extends StatefulWidget {
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onRefreshRules;
  final VoidCallback onOpenImport;
  final VoidCallback? onOpenCloudPassport;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenHistory;
  final VoidCallback? onOpenDownloads;
  final VoidCallback? onClose;
  final bool autofocus;

  const HikerAccordionSidebar({
    super.key,
    required this.rules,
    required this.currentRule,
    required this.onSelectRule,
    required this.onRefreshRules,
    required this.onOpenImport,
    this.onOpenCloudPassport,
    this.onOpenSettings,
    this.onOpenHistory,
    this.onOpenDownloads,
    this.onClose,
    this.autofocus = false,
  });

  @override
  State<HikerAccordionSidebar> createState() => _HikerAccordionSidebarState();
}

class _HikerAccordionSidebarState extends State<HikerAccordionSidebar> {
  static const List<String> _stdCategories = ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具'];
  SidebarNavSection _activeSection = SidebarNavSection.apps;
  String _searchQuery = '';
  String _selectedGroup = '全部';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _pickerFocusNode = FocusNode(debugLabel: 'sidebar-picker');

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _pickerFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool _isPrimaryRule(HikerRule r) {
    if (r.type == 'rule_interface' || r.type == 'sub_rule') return false;
    if (r.findRule == null && r.sourceJson != null && r.sourceJson!.contains('"type":"rule_interface"')) {
      return false;
    }
    if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(r)) return false;
    return true;
  }

  String _resolveGroupName(HikerRule rule) {
    final raw = (rule.group ?? '').trim();
    return (raw.isEmpty || raw == '默认' || raw == '未分类') ? '未分组' : raw;
  }

  String _resolveCategoryTag(HikerRule rule) {
    final grp = (rule.group ?? '').trim();
    if (grp.isNotEmpty && grp != '默认' && grp != '未分类') {
      if (grp == '影视' || grp == '视频') return '影视';
      if (grp == '音乐') return '音乐';
      if (grp == '小说' || grp == '阅读') return '小说';
      if (grp == '漫画' || grp == '动漫') return '漫画';
      if (grp == '听书' || grp == '音频') return '听书';
      if (grp == '模板') return '模板';
      if (grp == '工具') return '工具';
      return grp;
    }
    final title = rule.title.toLowerCase();
    final type = (rule.type ?? '').toLowerCase();
    if (type.contains('video') || title.contains('影') || title.contains('视') || title.contains('看') || title.contains('剧')) return '影视';
    if (type.contains('music') || title.contains('音乐') || title.contains('歌曲') || title.contains('歌词') || title.contains('fm') || title.contains('酷狗') || title.contains('网易云') || title.contains('酷我') || title.contains('咪咕') || title.contains('qq音乐')) return '音乐';
    if (type.contains('novel') || type.contains('book') || title.contains('小说') || title.contains('读') || title.contains('书')) return '小说';
    if (type.contains('comic') || type.contains('manga') || title.contains('漫')) return '漫画';
    if (type.contains('audio') || title.contains('音') || title.contains('听书') || title.contains('电台')) return '听书';
    if (type.contains('template') || title.contains('模板') || title.contains('template') || title.contains('接口')) return '模板';
    if (type.contains('tool') || title.contains('工具') || title.contains('盒') || title.contains('仓库') || title.contains('盘')) return '工具';
    return '未分组';
  }

  List<SidebarGroupOption> _buildGroupOptions(List<HikerRule> primaryRules) {
    final counts = <String, int>{};
    for (final r in primaryRules) {
      final tag = _resolveCategoryTag(r);
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
    final items = <SidebarGroupOption>[(id: '全部', label: '全部', count: primaryRules.length)];
    for (final std in _stdCategories) {
      if ((counts[std] ?? 0) > 0) items.add((id: std, label: std, count: counts[std]!));
    }
    final extras = counts.keys.where((k) => !_stdCategories.contains(k) && k != '未分组' && (counts[k] ?? 0) > 0).toList()..sort();
    for (final ext in extras) {
      items.add((id: ext, label: ext, count: counts[ext]!));
    }
    if ((counts['未分组'] ?? 0) > 0) {
      items.add((id: '未分组', label: '未分组', count: counts['未分组']!));
    }
    return items;
  }

  List<HikerRule> _computeVisibleRules(List<HikerRule> primaryRules) {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = primaryRules.where((r) {
      if (_selectedGroup != '全部' && _resolveCategoryTag(r) != _selectedGroup) return false;
      if (query.isEmpty) return true;
      return r.title.toLowerCase().contains(query) ||
          r.author.toLowerCase().contains(query) ||
          (r.group ?? '').toLowerCase().contains(query);
    }).toList();

    final rawGrouped = <String, List<HikerRule>>{};
    for (final r in filtered) {
      rawGrouped.putIfAbsent(_resolveGroupName(r), () => []).add(r);
    }
    final grouped = <String, List<HikerRule>>{};
    for (final std in _stdCategories) {
      if (rawGrouped.containsKey(std)) grouped[std] = rawGrouped.remove(std)!;
    }
    final rest = rawGrouped.keys.where((k) => k != '未分组').toList()..sort();
    for (final k in rest) {
      grouped[k] = rawGrouped.remove(k)!;
    }
    if (rawGrouped.containsKey('未分组')) grouped['未分组'] = rawGrouped.remove('未分组')!;
    return grouped.values.expand((e) => e).toList();
  }

  List<({SidebarNavSection id, String label, IconData icon, String? badge})> _buildNavEntries(
    int totalApps, {
    required int capabilityCount,
    required bool offlineOnly,
  }) {
    return [
      (id: SidebarNavSection.apps, label: '小程序', icon: Icons.apps_rounded, badge: '$totalApps'),
      (id: SidebarNavSection.history, label: '最近与收藏', icon: Icons.history_rounded, badge: null),
      (id: SidebarNavSection.downloads, label: '离线缓存', icon: Icons.download_for_offline_outlined, badge: null),
      (id: SidebarNavSection.repo, label: '规则仓库', icon: Icons.cloud_download_outlined, badge: null),
      (
        id: SidebarNavSection.capabilities,
        label: '能力底座',
        icon: Icons.extension_outlined,
        badge: capabilityCount > 0 ? '$capabilityCount' : null,
      ),
      (id: SidebarNavSection.share, label: '规则分享', icon: Icons.share_outlined, badge: null),
      if (!offlineOnly)
        (id: SidebarNavSection.invite, label: '我的邀请', icon: Icons.confirmation_number_outlined, badge: null),
      (id: SidebarNavSection.more, label: '工具管理', icon: Icons.handyman_outlined, badge: null),
      (id: SidebarNavSection.feedback, label: '问题反馈', icon: Icons.feedback_outlined, badge: null),
      if (widget.onOpenSettings != null)
        (id: SidebarNavSection.settings, label: '设置', icon: Icons.settings_outlined, badge: null),
    ];
  }

  void _selectSection(SidebarNavSection section) {
    if (section == SidebarNavSection.settings) {
      widget.onOpenSettings?.call();
      return;
    }
    setState(() => _activeSection = section);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([CloudAuthService.instance, CapabilityBaseRegistry.instance]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final isTv = DeviceProfile.isTv(context);
        final offlineOnly = CloudAuthService.instance.isOfflineOnlyMode;
        final effectiveSection =
            (offlineOnly && _activeSection == SidebarNavSection.invite) ? SidebarNavSection.apps : _activeSection;
        final primaryRules = widget.rules.where(_isPrimaryRule).toList();
        final capabilityCount = CapabilityBaseRegistry.instance.buildSnapshots(widget.rules).length;
        final groupOptions = _buildGroupOptions(primaryRules);
        if (!groupOptions.any((g) => g.id == _selectedGroup)) _selectedGroup = '全部';
        final filteredRules = _computeVisibleRules(primaryRules);
        final navEntries = _buildNavEntries(
          primaryRules.length,
          capabilityCount: capabilityCount,
          offlineOnly: offlineOnly,
        );

        return LayoutBuilder(builder: (context, constraints) {
          final split = constraints.maxWidth >= 260;
          final col1Width = constraints.maxWidth < 500
              ? (constraints.maxWidth * 0.31).clamp(112.0, 148.0)
              : (isTv ? 200.0 : 168.0);
          final compactRail = col1Width < 148;

          final secondPane = HikerSidebarSecondaryPane(
            section: effectiveSection,
        allRules: primaryRules,
        allRawRules: widget.rules,
        filteredRules: filteredRules,
        groupOptions: groupOptions,
        selectedGroup: _selectedGroup,
        onSelectGroup: (grp) => setState(() => _selectedGroup = grp),
        groupName: _resolveGroupName,
        currentRule: widget.currentRule,
        onLaunchRule: widget.onSelectRule,
        searchController: _searchController,
        searchFocusNode: _searchFocusNode,
        pickerFocusNode: _pickerFocusNode,
        searchQuery: _searchQuery,
        onSearchChanged: (value) => setState(() => _searchQuery = value),
        onClearSearch: () {
          _searchController.clear();
          setState(() => _searchQuery = '');
        },
        autofocus: widget.autofocus,
        onRefreshRules: widget.onRefreshRules,
        onOpenManage: widget.onOpenImport,
        onOpenDownloads: widget.onOpenDownloads,
        onOpenSettings: widget.onOpenSettings,
        onOpenCloudPassport: widget.onOpenCloudPassport,
        onOpenMarketCapabilities: () => _selectSection(SidebarNavSection.repo),
      );

          return Container(
            width: double.infinity,
            color: theme.scaffoldBackgroundColor.withOpacity(isTv ? 0.97 : 0.96),
            child: split
                ? Row(children: [
                    SizedBox(
                      width: col1Width,
                      height: constraints.maxHeight,
                      child: _buildFirstColumn(context, navEntries, compactRail, isDark, theme, offlineOnly, effectiveSection),
                    ),
                    Container(width: 1, color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                    Expanded(child: secondPane),
                  ])
                : Column(children: [
                    SizedBox(
                      height: (constraints.maxHeight * 0.36).clamp(130.0, 220.0),
                      child: _buildFirstColumn(context, navEntries, true, isDark, theme, offlineOnly, effectiveSection),
                    ),
                    Container(height: 1, color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                    Expanded(child: secondPane),
                  ]),
          );
        });
      },
    );
  }

  Widget _buildFirstColumn(
    BuildContext context,
    List<({SidebarNavSection id, String label, IconData icon, String? badge})> entries,
    bool compact,
    bool isDark,
    ThemeData theme,
    bool offlineOnly,
    SidebarNavSection activeSection,
  ) {
    final isTv = DeviceProfile.isTv(context);
    return Column(
      children: [
        if (!offlineOnly || widget.onClose != null)
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 6 : 10, 8, compact ? 4 : 8, 6),
            child: Row(
              children: [
                if (!offlineOnly)
                  Expanded(
                    child: HikerSidebarProfileEntry(
                      compact: true,
                      onTap: widget.onOpenCloudPassport ?? () {},
                    ),
                  )
                else
                  const Spacer(),
                if (widget.onClose != null)
                  IconButton(
                    key: const ValueKey('sidebar_close_btn'),
                    icon: Icon(Icons.close_rounded, size: compact ? 16 : 18, color: theme.hintColor),
                    tooltip: '收起侧边栏',
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    padding: EdgeInsets.zero,
                    constraints: BoxConstraints(minWidth: compact ? 24 : 28, minHeight: compact ? 24 : 28),
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
        if (!offlineOnly) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 6 : 10, 0, compact ? 6 : 10, 6),
            child: HikerSidebarCheckinBar(
              compact: compact,
              onOpenCloudPassport: widget.onOpenCloudPassport,
            ),
          ),
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
          ),
        ],
        const SizedBox(height: 4),
        Expanded(
          child: ListView.separated(
            padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: 2),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 3),
            itemBuilder: (_, idx) {
              final entry = entries[idx];
              final selected = activeSection == entry.id;
              return _buildRailItem(entry, selected, compact, isTv, isDark, theme);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRailItem(
    ({SidebarNavSection id, String label, IconData icon, String? badge}) entry,
    bool selected,
    bool compact,
    bool isTv,
    bool isDark,
    ThemeData theme,
  ) {
    final colors = theme.colorScheme;
    return TvFocusable(
      key: ValueKey('sidebar_nav_${entry.id.name}'),
      onTap: () => _selectSection(entry.id),
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.02,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: isTv ? 46 : 38,
        padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
        decoration: BoxDecoration(
          color: selected ? colors.primaryContainer.withOpacity(isDark ? 0.44 : 0.80) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            if (selected)
              Container(
                width: 3,
                height: 15,
                margin: const EdgeInsets.only(right: 5),
                decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(2)),
              ),
            Icon(entry.icon, size: compact ? 15 : 17, color: selected ? colors.primary : theme.hintColor),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                entry.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: isTv ? 14 : (compact ? 11.5 : 13),
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.onPrimaryContainer : theme.textTheme.bodyMedium?.color?.withOpacity(0.86),
                ),
              ),
            ),
            if (entry.badge != null && (!compact || selected))
              Text(
                entry.badge!,
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: selected ? colors.primary : theme.hintColor),
              ),
          ],
        ),
      ),
    );
  }
}
