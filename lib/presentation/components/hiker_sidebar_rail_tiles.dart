import 'package:flutter/material.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/kernel/contribution_models.dart';
import 'hiker_sidebar_secondary_pane.dart';
import 'tv_focusable_card.dart';

IconData resolveDynamicSidebarSlotIcon(String? icon) => switch (icon?.trim()) {
      'live_tv' || 'tv' => Icons.live_tv_rounded,
      'headphones' || 'headset' || 'music_note' => Icons.headphones_rounded,
      'groups' || 'group' || 'together' || 'cast' => Icons.groups_2_outlined,
      'chat' || 'forum' => Icons.forum_outlined,
      'public' || 'globe' || 'browser' || 'web' => Icons.public_rounded,
      _ => Icons.extension_outlined,
    };

Widget buildSidebarRailTile({
  required Key key,
  required String label,
  required IconData icon,
  required String? badge,
  required bool selected,
  required bool compact,
  bool iconOnly = false,
  required bool isTv,
  required bool isDark,
  required ThemeData theme,
  required VoidCallback onTap,
}) {
  final colors = theme.colorScheme;
  return Tooltip(
    message: iconOnly ? label : '',
    child: TvFocusable(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.02,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: isTv ? 46 : 38,
        padding: EdgeInsets.symmetric(horizontal: iconOnly ? 4 : (compact ? 7 : 10)),
        decoration: BoxDecoration(
          color: selected ? colors.primaryContainer.withOpacity(isDark ? 0.44 : 0.80) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: iconOnly ? MainAxisAlignment.center : MainAxisAlignment.start,
          children: [
            if (selected)
              Container(
                width: 3,
                height: 15,
                margin: EdgeInsets.only(right: iconOnly ? 3 : 5),
                decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(2)),
              ),
            Icon(icon, size: compact || iconOnly ? 16 : 17, color: selected ? colors.primary : theme.hintColor),
            if (!iconOnly) ...[
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isTv ? 14 : (compact ? 11.5 : 13),
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? colors.onPrimaryContainer : theme.textTheme.bodyMedium?.color?.withOpacity(0.86),
                  ),
                ),
              ),
              if (badge != null && (!compact || selected))
                Text(
                  badge,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: selected ? colors.primary : theme.hintColor),
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

List<Widget> buildSidebarRailWidgets({
  required List<({SidebarNavSection id, String label, IconData icon, String? badge})> entries,
  required List<ContributedSlotDescriptor> dynamicPanels,
  required SidebarNavSection activeSection,
  required String? activeDynamicKey,
  required bool compact,
  bool iconOnly = false,
  required bool isTv,
  required bool isDark,
  required ThemeData theme,
  required String Function(SidebarNavSection) navAnchorId,
  required ValueChanged<SidebarNavSection> onSelectSection,
  required ValueChanged<String> onSelectDynamicSlot,
}) {
  final groupedOrder = <({String key, String title, Set<SidebarNavSection> sections})>[
    (key: 'watch', title: '常看', sections: {SidebarNavSection.history, SidebarNavSection.downloads}),
    (key: 'apps', title: '应用', sections: {SidebarNavSection.apps, SidebarNavSection.sources, SidebarNavSection.capabilities, SidebarNavSection.slots}),
    (key: 'share', title: '共享', sections: {SidebarNavSection.share}),
    (key: 'tools', title: '工具', sections: {SidebarNavSection.more, SidebarNavSection.guide, SidebarNavSection.feedback, SidebarNavSection.sponsor}),
    (key: 'settings', title: '设置', sections: {SidebarNavSection.settings}),
  ];

  Widget buildEntry(dynamic entry) => FeatureGuideAnchor(
        anchorId: navAnchorId(entry.id as SidebarNavSection),
        child: buildSidebarRailTile(
          key: ValueKey('sidebar_nav_${(entry.id as SidebarNavSection).name}'),
          label: entry.label as String,
          icon: entry.icon as IconData,
          badge: entry.badge as String?,
          selected: activeDynamicKey == null && activeSection == entry.id,
          compact: compact,
          iconOnly: iconOnly,
          isTv: isTv,
          isDark: isDark,
          theme: theme,
          onTap: () => onSelectSection(entry.id as SidebarNavSection),
        ),
      );

  final items = <Widget>[];
  for (final grp in groupedOrder) {
    final grpEntries = entries.where((e) => grp.sections.contains(e.id)).toList();
    if (grpEntries.isEmpty && !(grp.key == 'apps' && dynamicPanels.isNotEmpty)) continue;
    items.add(
      Padding(
        key: ValueKey('sidebar_group_${grp.key}'),
        padding: EdgeInsets.fromLTRB(iconOnly ? 6 : (compact ? 6 : 10), items.isEmpty ? 2 : 8, 4, 2),
        child: iconOnly
            ? Divider(height: 6, thickness: 0.6, color: theme.dividerColor.withOpacity(0.5))
            : Text(
                grp.title,
                style: TextStyle(fontSize: isTv ? 11 : 10, fontWeight: FontWeight.w700, color: theme.hintColor.withOpacity(0.75)),
              ),
      ),
    );
    for (final entry in grpEntries) {
      items.add(buildEntry(entry));
    }
    if (grp.key == 'apps') {
      for (final slot in dynamicPanels) {
        items.add(
          buildSidebarRailTile(
            key: ValueKey('sidebar_dyn_${slot.uniqueKey}'),
            label: slot.label.isNotEmpty ? slot.label : slot.id,
            icon: resolveDynamicSidebarSlotIcon(slot.icon),
            badge: null,
            selected: activeDynamicKey == slot.uniqueKey,
            compact: compact,
            iconOnly: iconOnly,
            isTv: isTv,
            isDark: isDark,
            theme: theme,
            onTap: () => onSelectDynamicSlot(slot.uniqueKey),
          ),
        );
      }
    }
  }
  return [
    for (var i = 0; i < items.length; i++) ...[if (i > 0) const SizedBox(height: 2), items[i]],
  ];
}
