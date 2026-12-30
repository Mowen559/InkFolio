import 'package:flutter/material.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_shortcut_codec.dart';
import '../kernel/home_slot_hosts.dart';
import '../kernel/slot_icon_view.dart';
import 'hiker_sidebar_secondary_pane.dart';
import 'sidebar_visibility_policy.dart';
import 'tv_focusable_card.dart';

IconData resolveDynamicSidebarSlotIcon(String? icon) => resolveExtendedSlotIcon(icon);

Widget buildSidebarRailTile({
  required Key key,
  required String label,
  IconData? icon,
  Widget? iconWidget,
  String? tooltip,
  required String? badge,
  required bool selected,
  required bool compact,
  bool iconOnly = false,
  bool isExternal = false,
  required bool isTv,
  required bool isDark,
  required ThemeData theme,
  required VoidCallback onTap,
}) {
  final colors = theme.colorScheme;
  final effectiveTip = tooltip ?? (iconOnly ? label : '');
  return Tooltip(
    message: effectiveTip,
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
            iconWidget ??
                Icon(
                  icon ?? Icons.extension_outlined,
                  size: compact || iconOnly ? 16 : 17,
                  color: selected ? colors.primary : theme.hintColor,
                ),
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
              if (isExternal && !compact)
                Padding(
                  padding: const EdgeInsets.only(left: 3),
                  child: Icon(
                    Icons.north_east_rounded,
                    size: 12,
                    color: theme.hintColor.withOpacity(0.62),
                  ),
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
  Widget buildEntry(
    ({SidebarNavSection id, String label, IconData icon, String? badge}) entry,
  ) =>
      FeatureGuideAnchor(
        anchorId: navAnchorId(entry.id),
        child: buildSidebarRailTile(
          key: ValueKey('sidebar_nav_${entry.id.name}'),
          label: entry.label,
          icon: entry.icon,
          badge: entry.badge,
          selected: activeDynamicKey == null && activeSection == entry.id,
          compact: compact,
          iconOnly: iconOnly,
          isExternal: entry.id == SidebarNavSection.sources ||
              entry.id == SidebarNavSection.slots,
          isTv: isTv,
          isDark: isDark,
          theme: theme,
          onTap: () => onSelectSection(entry.id),
        ),
      );

  const supportSections = {
    SidebarNavSection.feedback,
  };
  final coreEntries = entries
      .where((e) =>
          !isDeveloperOnlySidebarSection(e.id) &&
          !supportSections.contains(e.id))
      .toList();
  final devEntries =
      entries.where((e) => isDeveloperOnlySidebarSection(e.id)).toList();
  final supportEntries =
      entries.where((e) => supportSections.contains(e.id)).toList();

  final items = <Widget>[
    for (final entry in coreEntries) buildEntry(entry),
  ];

  if (dynamicPanels.isNotEmpty) {
    final ext = ContributionRegistry.instance.extensions;
    for (final slot in dynamicPanels) {
      final effIcon = ext.effectiveIconOf(slot);
      final sc =
          ext.effectiveShortcutOf(slot.uniqueKey, authorDefault: slot.shortcut);
      final baseLabel = slot.label.isNotEmpty ? slot.label : slot.id;
      items.add(
        buildSidebarRailTile(
          key: ValueKey('sidebar_dyn_${slot.uniqueKey}'),
          label: baseLabel,
          iconWidget: SlotIconView(
            icon: effIcon,
            size: compact || iconOnly ? 16 : 17,
            color: activeDynamicKey == slot.uniqueKey
                ? theme.colorScheme.primary
                : theme.hintColor,
          ),
          tooltip: sc != null
              ? SlotShortcutCodec.formatWithShortcut(baseLabel, sc)
              : (iconOnly ? baseLabel : ''),
          badge: null,
          selected: activeDynamicKey == slot.uniqueKey,
          compact: compact,
          iconOnly: iconOnly,
          isExternal: isSidebarFullscreenSlot(slot),
          isTv: isTv,
          isDark: isDark,
          theme: theme,
          onTap: () => onSelectDynamicSlot(slot.uniqueKey),
        ),
      );
    }
  }

  if (devEntries.isNotEmpty) {
    items.add(
      Padding(
        key: const ValueKey('sidebar_group_developer'),
        padding: EdgeInsets.fromLTRB(
            iconOnly ? 6 : (compact ? 6 : 10), 10, iconOnly ? 6 : 8, 2),
        child: iconOnly
            ? Divider(
                height: 6,
                thickness: 0.6,
                color: theme.dividerColor.withOpacity(0.5),
              )
            : Row(
                children: [
                  Text(
                    '开发者',
                    style: TextStyle(
                      fontSize: isTv ? 11 : 10,
                      fontWeight: FontWeight.w700,
                      color: theme.hintColor.withOpacity(0.75),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Divider(
                      height: 1,
                      thickness: 0.6,
                      color: theme.dividerColor.withOpacity(0.45),
                    ),
                  ),
                ],
              ),
      ),
    );
    for (final entry in devEntries) {
      items.add(buildEntry(entry));
    }
  }

  if (supportEntries.isNotEmpty) {
    items.add(
      Padding(
        padding: EdgeInsets.fromLTRB(
            iconOnly ? 6 : (compact ? 6 : 10), 8, iconOnly ? 6 : 8, 2),
        child: Divider(
          height: 6,
          thickness: 0.6,
          color: theme.dividerColor.withOpacity(0.45),
        ),
      ),
    );
    for (final entry in supportEntries) {
      items.add(buildEntry(entry));
    }
  }

  return [
    for (var i = 0; i < items.length; i++) ...[
      if (i > 0) const SizedBox(height: 2),
      items[i],
    ],
  ];
}
