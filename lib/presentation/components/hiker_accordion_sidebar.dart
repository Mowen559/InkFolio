import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';
import '../dsl/dsl_sidebar_panel_host.dart';
import 'hiker_sidebar_checkin_bar.dart';
import 'hiker_sidebar_profile_entry.dart';
import 'hiker_sidebar_rail_tiles.dart';
import 'hiker_sidebar_secondary_pane.dart';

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
  final ValueChanged<bool>? onRichPanelExpandedChanged;
  final double? basePanelWidth;
  final double? widePanelWidth;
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
    this.onRichPanelExpandedChanged,
    this.basePanelWidth,
    this.widePanelWidth,
    this.autofocus = false,
  });

  @override
  State<HikerAccordionSidebar> createState() => _HikerAccordionSidebarState();
}

class _HikerAccordionSidebarState extends State<HikerAccordionSidebar> {
  static const List<String> _stdCategories = ['影视', '音乐', '小说', '漫画', '听书', '模板', '工具'];
  SidebarNavSection _activeSection = SidebarNavSection.history;
  String? _activeDynamicSlotKey;
  String _searchQuery = '';
  String _selectedGroup = '全部';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _pickerFocusNode = FocusNode(debugLabel: 'sidebar-picker');

  @override
  void initState() {
    super.initState();
    FeatureGuideAnchorRegistry.instance.requestedSidebarSection.addListener(_onGuideSectionRequested);
    ContributionRegistry.instance.addListener(_onContributionsChanged);
  }

  void _onContributionsChanged() {
    if (!mounted) return;
    final panels = ContributionRegistry.instance.extensions.resolveSlot('sidebar.panel');
    setState(() {
      if (_activeDynamicSlotKey != null &&
          !panels.any((slot) => slot.uniqueKey == _activeDynamicSlotKey)) {
        _activeDynamicSlotKey = null;
      }
    });
  }

  void _onGuideSectionRequested() {
    final name = FeatureGuideAnchorRegistry.instance.requestedSidebarSection.value;
    if (!mounted || name == null) return;
    for (final s in SidebarNavSection.values) {
      if (s.name == name) {
        if (_activeSection != s || _activeDynamicSlotKey != null) {
          setState(() {
            _activeSection = s;
            _activeDynamicSlotKey = null;
          });
          _notifyWideMode(const {SidebarNavSection.repo, SidebarNavSection.share, SidebarNavSection.capabilities, SidebarNavSection.feedback, SidebarNavSection.guide}.contains(s));
        }
        break;
      }
    }
  }

  @override
  void dispose() {
    ContributionRegistry.instance.removeListener(_onContributionsChanged);
    FeatureGuideAnchorRegistry.instance.requestedSidebarSection.removeListener(_onGuideSectionRequested);
    _searchFocusNode.dispose();
    _pickerFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool _isPrimaryRule(HikerRule r) {
    if (!r.isDeepApp) return false;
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
      (id: SidebarNavSection.history, label: '最近浏览', icon: Icons.history_rounded, badge: null),
      (id: SidebarNavSection.apps, label: '我的程序', icon: Icons.apps_rounded, badge: '$totalApps'),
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
      (id: SidebarNavSection.guide, label: '教程引导', icon: Icons.ondemand_video_outlined, badge: null),
      (id: SidebarNavSection.feedback, label: '问题反馈', icon: Icons.feedback_outlined, badge: null),
      (id: SidebarNavSection.sponsor, label: '赞赏作者', icon: Icons.volunteer_activism_outlined, badge: null),
      if (widget.onOpenSettings != null)
        (id: SidebarNavSection.settings, label: '系统设置', icon: Icons.settings_outlined, badge: null),
    ];
  }

  void _notifyWideMode(bool wide) {
    final cb = widget.onRichPanelExpandedChanged;
    if (cb != null) WidgetsBinding.instance.addPostFrameCallback((_) => cb(wide));
  }

  void _selectSection(SidebarNavSection section) {
    if (section == SidebarNavSection.settings) {
      widget.onOpenSettings?.call();
      return;
    }
    setState(() {
      _activeSection = section;
      _activeDynamicSlotKey = null;
    });
    _notifyWideMode(const {SidebarNavSection.repo, SidebarNavSection.share, SidebarNavSection.capabilities, SidebarNavSection.feedback, SidebarNavSection.guide}.contains(section));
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
            (offlineOnly && _activeSection == SidebarNavSection.invite) ? SidebarNavSection.history : _activeSection;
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
          final dynamicPanels = ContributionRegistry.instance.extensions.resolveSlot('sidebar.panel');
          ContributedSlotDescriptor? activeDynamicPanel;
          for (final slot in dynamicPanels) {
            if (slot.uniqueKey == _activeDynamicSlotKey) {
              activeDynamicPanel = slot;
              break;
            }
          }
          final split = constraints.maxWidth >= 260;
          final refWidth = widget.basePanelWidth ?? constraints.maxWidth;
          final targetPanelWidth = activeDynamicPanel != null
              ? (widget.widePanelWidth ?? constraints.maxWidth)
              : refWidth;
          final iconOnlyRail = targetPanelWidth < 500 && activeDynamicPanel != null;
          final col1Width = iconOnlyRail
              ? 54.0
              : (isTv
                  ? 200.0
                  : (refWidth < 500
                      ? (refWidth * 0.31).clamp(112.0, 148.0)
                      : 168.0));

          final secondPane = HikerSidebarSecondaryPane(
            section: effectiveSection, allRules: primaryRules, allRawRules: widget.rules, filteredRules: filteredRules,
            groupOptions: groupOptions, selectedGroup: _selectedGroup, onSelectGroup: (grp) => setState(() => _selectedGroup = grp),
            groupName: _resolveGroupName, currentRule: widget.currentRule, onLaunchRule: widget.onSelectRule,
            searchController: _searchController, searchFocusNode: _searchFocusNode, pickerFocusNode: _pickerFocusNode,
            searchQuery: _searchQuery, onSearchChanged: (value) => setState(() => _searchQuery = value),
            onClearSearch: () { _searchController.clear(); setState(() => _searchQuery = ''); },
            autofocus: widget.autofocus, onRefreshRules: widget.onRefreshRules, onOpenManage: widget.onOpenImport,
            onOpenDownloads: widget.onOpenDownloads, onOpenSettings: widget.onOpenSettings,
            onOpenCloudPassport: widget.onOpenCloudPassport, onOpenMarketCapabilities: () => _selectSection(SidebarNavSection.repo),
            onCloseSidebar: widget.onClose,
          );
      final Widget activeSecondPane = FeatureGuideAnchor(
        anchorId: FeatureGuideAnchors.sidebarSecondaryPane,
        child: activeDynamicPanel != null
            ? DslSidebarPanelHost(slot: activeDynamicPanel, onCloseSidebar: widget.onClose)
            : secondPane,
      );

          return Container(
            width: double.infinity,
            color: theme.scaffoldBackgroundColor.withOpacity(isTv ? 0.97 : 0.96),
            child: split
                ? Row(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: col1Width,
                      height: constraints.maxHeight,
                      child: ClipRect(
                        child: LayoutBuilder(
                          builder: (context, colConstraints) {
                            // 扩宽动画中途 (< 104px) 保持图标轨布局，防止 t=0 及中间帧出现文字/徽章瞬时溢出
                            final liveIconOnly = iconOnlyRail || colConstraints.maxWidth < 104.0;
                            final liveCompact = colConstraints.maxWidth < 148.0;
                            return _buildFirstColumn(
                              context, navEntries, liveCompact, liveIconOnly, colConstraints.maxHeight,
                              isDark, theme, offlineOnly, effectiveSection, dynamicPanels, activeDynamicPanel?.uniqueKey,
                            );
                          },
                        ),
                      ),
                    ),
                    Container(width: 1, color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                    Expanded(child: activeSecondPane),
                  ])
                : Column(children: [
                    SizedBox(
                      height: (constraints.maxHeight * 0.36).clamp(130.0, 220.0),
                      child: LayoutBuilder(
                        builder: (ctx, stackCol) => _buildFirstColumn(
                          ctx, navEntries, true, false, stackCol.maxHeight,
                          isDark, theme, offlineOnly, effectiveSection, dynamicPanels, activeDynamicPanel?.uniqueKey,
                        ),
                      ),
                    ),
                    Container(height: 1, color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                    Expanded(child: activeSecondPane),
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
    bool iconOnly,
    double availHeight,
    bool isDark,
    ThemeData theme,
    bool offlineOnly,
    SidebarNavSection activeSection,
    List<ContributedSlotDescriptor> dynamicPanels,
    String? activeDynamicKey,
  ) {
    final isTv = DeviceProfile.isTv(context);
    final showProfile = !offlineOnly && !iconOnly && availHeight >= 300;
    final showCheckin = showProfile && availHeight >= 430;
    final compactClose = availHeight < 360;
    return Column(
      children: [
        if (showProfile)
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 6 : 10, 6, compact ? 6 : 10, 4),
            child: FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarProfile,
              child: HikerSidebarProfileEntry(compact: true, onTap: widget.onOpenCloudPassport ?? () {}),
            ),
          ),
        if (showCheckin) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 6 : 10, 0, compact ? 6 : 10, 6),
            child: FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarCheckin,
              child: HikerSidebarCheckinBar(compact: compact, onOpenCloudPassport: widget.onOpenCloudPassport),
            ),
          ),
        ],
        if (showProfile)
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
          ),
        const SizedBox(height: 2),
        Expanded(
          child: ListView(
            padding: EdgeInsets.symmetric(horizontal: iconOnly ? 4 : (compact ? 6 : 10), vertical: 2),
            children: buildSidebarRailWidgets(
              entries: entries,
              dynamicPanels: dynamicPanels,
              activeSection: activeSection,
              activeDynamicKey: activeDynamicKey,
              compact: compact,
              iconOnly: iconOnly,
              isTv: isTv,
              isDark: isDark,
              theme: theme,
              navAnchorId: _navAnchorId,
              onSelectSection: _selectSection,
              onSelectDynamicSlot: (key) {
                setState(() => _activeDynamicSlotKey = key);
                _notifyWideMode(true);
              },
            ),
          ),
        ),
        if (widget.onClose != null && availHeight >= 150) ...[
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(horizontal: iconOnly ? 6 : (compact ? 8 : 12)),
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(iconOnly ? 4 : (compact ? 6 : 10), compactClose ? 4 : 6, iconOnly ? 4 : (compact ? 6 : 10), compactClose ? 4 : 8),
            child: InkWell(
              key: const ValueKey('sidebar_close_btn'),
              borderRadius: BorderRadius.circular(10),
              onTap: widget.onClose,
              child: Container(
                height: compactClose ? 28 : 34,
                padding: EdgeInsets.symmetric(horizontal: iconOnly ? 4 : (compact ? 8 : 10)),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.36 : 0.55),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.keyboard_double_arrow_left_rounded, size: compact ? 15 : 17, color: theme.hintColor),
                    if (!iconOnly) ...[
                      const SizedBox(width: 4),
                      Text(
                        '收起',
                        style: TextStyle(
                          fontSize: compact ? 11.5 : 12.5,
                          fontWeight: FontWeight.w600,
                          color: theme.hintColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _navAnchorId(SidebarNavSection section) => switch (section) {
        SidebarNavSection.apps => FeatureGuideAnchors.sidebarNavApps,
        SidebarNavSection.history => FeatureGuideAnchors.sidebarNavHistory,
        SidebarNavSection.downloads => FeatureGuideAnchors.sidebarNavDownloads,
        SidebarNavSection.repo => FeatureGuideAnchors.sidebarNavRepo,
        SidebarNavSection.capabilities => FeatureGuideAnchors.sidebarNavCapabilities,
        SidebarNavSection.share => FeatureGuideAnchors.sidebarNavShare,
        SidebarNavSection.invite => FeatureGuideAnchors.sidebarNavInvite,
        SidebarNavSection.more => FeatureGuideAnchors.sidebarNavMore,
        SidebarNavSection.guide => FeatureGuideAnchors.sidebarNavGuide,
        SidebarNavSection.feedback => FeatureGuideAnchors.sidebarNavFeedback,
        SidebarNavSection.sponsor => FeatureGuideAnchors.sidebarNavSponsor,
        SidebarNavSection.settings => FeatureGuideAnchors.sidebarNavSettings,
      };
}
