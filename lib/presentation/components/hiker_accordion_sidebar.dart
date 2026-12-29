import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/config/workspace_mode_preferences.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/rules/secret_space_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';
import '../kernel/home_slot_hosts.dart';
import '../kit/workspace_extensions_page.dart';
import '../toolkits/source_management_page.dart';
import 'hiker_sidebar_checkin_bar.dart';
import 'hiker_sidebar_footer_actions.dart';
import 'hiker_sidebar_profile_entry.dart';
import 'hiker_sidebar_rail_tiles.dart';
import 'hiker_sidebar_secondary_pane.dart';
import 'sidebar_visibility_policy.dart';
import 'unified_import_sheet.dart';
part 'hiker_accordion_sidebar_rules_part.dart';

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
  final VoidCallback? onOpenSourceManagement;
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
    this.onOpenSourceManagement,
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
  static const List<String> _stdCategories = [
    '影视',
    '音乐',
    '小说',
    '漫画',
    '听书',
    '模板',
    '工具'
  ];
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
    final tvDefaultApps = DeviceProfile.overrideMode == FormFactorOverride.tv ||
        (DeviceProfile.overrideMode == FormFactorOverride.auto && (DeviceProfile.nativeCapabilities?.isTvHardware ?? false));
    if (tvDefaultApps) _activeSection = SidebarNavSection.apps;
    UserSlotMountStore.instance.ensureLoaded();
    WorkspaceModePreferences.instance.ensureLoaded();
    FeatureGuideAnchorRegistry.instance.requestedSidebarSection
        .addListener(_onGuideSectionRequested);
    ContributionRegistry.instance.addListener(_onContributionsChanged);
  }

  void _onContributionsChanged() {
    if (!mounted) return;
    final panels = resolveSidebarDynamicSlots();
    setState(() {
      if (_activeDynamicSlotKey != null &&
          !panels.any((slot) => slot.uniqueKey == _activeDynamicSlotKey)) {
        _activeDynamicSlotKey = null;
      }
    });
  }

  void _onGuideSectionRequested() {
    final name =
        FeatureGuideAnchorRegistry.instance.requestedSidebarSection.value;
    if (!mounted || name == null) return;
    for (final s in SidebarNavSection.values) {
      if (s.name == name) {
        if (_activeSection != s || _activeDynamicSlotKey != null) {
          setState(() {
            _activeSection = s;
            _activeDynamicSlotKey = null;
          });
          _notifyWideMode(const {
            SidebarNavSection.repo,
            SidebarNavSection.share,
            SidebarNavSection.capabilities,
            SidebarNavSection.feedback,
            SidebarNavSection.guide
          }.contains(s));
        }
        break;
      }
    }
  }

  @override
  void dispose() {
    ContributionRegistry.instance.removeListener(_onContributionsChanged);
    FeatureGuideAnchorRegistry.instance.requestedSidebarSection
        .removeListener(_onGuideSectionRequested);
    _searchFocusNode.dispose();
    _pickerFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _notifyWideMode(bool wide) {
    final cb = widget.onRichPanelExpandedChanged;
    if (cb != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => cb(wide));
    }
  }

  void _selectSection(SidebarNavSection section) {
    if (section == SidebarNavSection.settings) {
      widget.onOpenSettings?.call();
      return;
    }
    if (section == SidebarNavSection.slots) {
      WorkspaceExtensionsPage.openForCurrentMode(context, onOpenSystemSettings: widget.onOpenSettings);
      return;
    }
    if (section == SidebarNavSection.sources) {
      if (widget.onOpenSourceManagement != null) {
        widget.onOpenSourceManagement!.call();
      } else {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SourceManagementPage(rules: widget.rules),
          ),
        );
      }
      return;
    }
    setState(() {
      _activeSection = section;
      _activeDynamicSlotKey = null;
    });
    _notifyWideMode(const {
      SidebarNavSection.repo,
      SidebarNavSection.share,
      SidebarNavSection.capabilities,
      SidebarNavSection.feedback,
      SidebarNavSection.guide
    }.contains(section));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        CloudAuthService.instance,
        CapabilityBaseRegistry.instance,
        SecretSpaceService.instance,
        WorkspaceModePreferences.instance,
      ]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final isTv = DeviceProfile.isTv(context);
        final auth = CloudAuthService.instance;
        final visibility = resolveSidebarVisibility(
          isLoggedIn: auth.isLoggedIn,
          isOfflineOnly: auth.isOfflineOnlyMode,
          developerModeEnabled: WorkspaceModePreferences.instance.developerMode,
        );
        final effectiveSection =
            resolveEffectiveSidebarSection(_activeSection, visibility);
        final primaryRules = SecretSpaceService.instance.filterVisibleRules(
          widget.rules
              .where((r) => _isPrimaryRule(r, hideCapabilities: true))
              .toList(),
        );
        final capabilityCount =
            CapabilityBaseRegistry.instance.buildSnapshots(widget.rules).length;
        final groupOptions = _buildGroupOptions(primaryRules);
        if (!groupOptions.any((g) => g.id == _selectedGroup)) {
          _selectedGroup = '全部';
        }
        final filteredRules = _computeVisibleRules(primaryRules);
        final navEntries = _buildNavEntries(
          primaryRules.length,
          capabilityCount: capabilityCount,
          visibility: visibility,
        );

        return LayoutBuilder(builder: (context, constraints) {
          final dynamicPanels = resolveSidebarDynamicSlots();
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
          final iconOnlyRail = targetPanelWidth < 280 ||
              (targetPanelWidth < 500 && activeDynamicPanel != null);
          final col1Width = iconOnlyRail
              ? 54.0
              : (isTv
                  ? 200.0
                  : (refWidth < 500
                      ? (refWidth * 0.31).clamp(124.0, 148.0)
                      : 168.0));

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
            onOpenMarketCapabilities: () =>
                _selectSection(SidebarNavSection.repo),
            onCloseSidebar: widget.onClose,
            showDeveloperSection: visibility.showDeveloperSection,
          );
          final Widget activeSecondPane = FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.sidebarSecondaryPane,
            child: activeDynamicPanel != null
                ? buildSidebarDynamicSlotHost(descriptor: activeDynamicPanel, rules: widget.rules, onSelectRule: widget.onSelectRule)
                : secondPane,
          );

          return Container(
            width: double.infinity,
            color:
                theme.scaffoldBackgroundColor.withOpacity(isTv ? 0.97 : 0.96),
            child: split
                ? Row(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: col1Width,
                      height: constraints.maxHeight,
                      child: ClipRect(
                        child: LayoutBuilder(
                          builder: (context, colConstraints) {
                            // 扩宽/收窄动画中途 (< 104px) 保持图标轨布局，防止 t=0 提前跳变与中间帧文字/徽章溢出
                            final liveIconOnly = colConstraints.maxWidth < 104.0;
                            final liveCompact = colConstraints.maxWidth < 148.0;
                            return _buildFirstColumn(
                              context,
                              navEntries,
                              liveCompact,
                              liveIconOnly,
                              colConstraints.maxHeight,
                              isDark,
                              theme,
                              visibility,
                              effectiveSection,
                              dynamicPanels,
                              activeDynamicPanel?.uniqueKey,
                            );
                          },
                        ),
                      ),
                    ),
                    Container(
                        width: 1,
                        color: isDark
                            ? Colors.white.withOpacity(0.08)
                            : Colors.black.withOpacity(0.06)),
                    Expanded(child: activeSecondPane),
                  ])
                : Column(children: [
                    SizedBox(
                      height:
                          (constraints.maxHeight * 0.36).clamp(130.0, 220.0),
                      child: LayoutBuilder(
                        builder: (ctx, stackCol) => _buildFirstColumn(
                          ctx,
                          navEntries,
                          true,
                          false,
                          stackCol.maxHeight,
                          isDark,
                          theme,
                          visibility,
                          effectiveSection,
                          dynamicPanels,
                          activeDynamicPanel?.uniqueKey,
                        ),
                      ),
                    ),
                    Container(
                        height: 1,
                        color: isDark
                            ? Colors.white.withOpacity(0.08)
                            : Colors.black.withOpacity(0.06)),
                    Expanded(child: activeSecondPane),
                  ]),
          );
        });
      },
    );
  }

  Widget _buildFirstColumn(
    BuildContext context,
    List<({SidebarNavSection id, String label, IconData icon, String? badge})>
        entries,
    bool compact,
    bool iconOnly,
    double availHeight,
    bool isDark,
    ThemeData theme,
    SidebarVisibilityState visibility,
    SidebarNavSection activeSection,
    List<ContributedSlotDescriptor> dynamicPanels,
    String? activeDynamicKey,
  ) {
    final isTv = DeviceProfile.isTv(context);
    final showProfile =
        visibility.showProfileCard && !iconOnly && availHeight >= 300;
    final showCheckin =
        visibility.showCheckinBar && showProfile && availHeight >= 430;
    return Column(
      children: [
        if (showProfile)
          Padding(
            padding:
                EdgeInsets.fromLTRB(compact ? 6 : 10, 6, compact ? 6 : 10, 4),
            child: FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarProfile,
              child: HikerSidebarProfileEntry(
                compact: true,
                showDevBadge: visibility.effectiveDeveloperMode,
                onTap: widget.onOpenCloudPassport ?? () {},
              ),
            ),
          ),
        if (showCheckin)
          Padding(
            padding:
                EdgeInsets.fromLTRB(compact ? 6 : 10, 0, compact ? 6 : 10, 6),
            child: FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarCheckin,
              child: HikerSidebarCheckinBar(
                compact: compact,
                onOpenCloudPassport: widget.onOpenCloudPassport,
              ),
            ),
          ),
        if (showProfile)
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            color: isDark
                ? Colors.white.withOpacity(0.06)
                : Colors.black.withOpacity(0.05),
          ),
        const SizedBox(height: 2),
        Expanded(
          child: ListView(
            padding: EdgeInsets.symmetric(
                horizontal: iconOnly ? 4 : (compact ? 6 : 10), vertical: 2),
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
                ContributedSlotDescriptor? target;
                for (final s in dynamicPanels) {
                  if (s.uniqueKey == key) {
                    target = s;
                    break;
                  }
                }
                if (target != null && isSidebarFullscreenSlot(target)) {
                  final nav = Navigator.of(context);
                  final rulesSnapshot = widget.rules;
                  widget.onClose?.call();
                  openSidebarFullscreenSlot(
                    navigator: nav,
                    context: nav.context,
                    descriptor: target,
                    rules: rulesSnapshot,
                    onSelectRule: widget.onSelectRule,
                  );
                  return;
                }
                setState(() => _activeDynamicSlotKey = key);
                _notifyWideMode(true);
              },
            ),
          ),
        ),
        HikerSidebarFooterActions(
          compact: compact,
          iconOnly: iconOnly,
          availHeight: availHeight,
          isDark: isDark,
          helpSelected: activeDynamicKey == null &&
              activeSection == SidebarNavSection.guide,
          onOpenImport: () => UnifiedImportSheet.show(
            context,
            onReloadRules: () async => widget.onRefreshRules(),
            onOpenRule: widget.onSelectRule,
          ),
          onOpenHelp: () => _selectSection(SidebarNavSection.guide),
          onOpenSettings: widget.onOpenSettings,
          onClose: widget.onClose,
        ),
      ],
    );
  }

  String _navAnchorId(SidebarNavSection section) => switch (section) {
        SidebarNavSection.apps => FeatureGuideAnchors.sidebarNavApps,
        SidebarNavSection.sources => FeatureGuideAnchors.sidebarNavSources,
        SidebarNavSection.slots => 'sidebar.nav.slots',
        SidebarNavSection.history => FeatureGuideAnchors.sidebarNavHistory,
        SidebarNavSection.downloads => FeatureGuideAnchors.sidebarNavDownloads,
        SidebarNavSection.repo => FeatureGuideAnchors.sidebarNavRepo,
        SidebarNavSection.capabilities =>
          FeatureGuideAnchors.sidebarNavCapabilities,
        SidebarNavSection.share => FeatureGuideAnchors.sidebarNavShare,
        SidebarNavSection.invite => FeatureGuideAnchors.sidebarNavInvite,
        SidebarNavSection.more => FeatureGuideAnchors.sidebarNavMore,
        SidebarNavSection.guide => FeatureGuideAnchors.sidebarNavGuide,
        SidebarNavSection.feedback => FeatureGuideAnchors.sidebarNavFeedback,
        SidebarNavSection.sponsor => FeatureGuideAnchors.sidebarNavSponsor,
        SidebarNavSection.settings => FeatureGuideAnchors.sidebarNavSettings,
      };
}
