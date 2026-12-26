import 'package:flutter/material.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import 'contact_link_brand_icon.dart';
import 'contact_us_dialog.dart';

/// 设置页「关于与支持」分区的「联系我们」入口卡片（点击弹窗展示腾讯频道与 GitHub 仓库跳转）
class ContactUsTile extends StatelessWidget {
  final bool isDark;
  final Future<bool> Function(Uri uri)? launcherOverride;

  const ContactUsTile({
    super.key,
    required this.isDark,
    this.launcherOverride,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    const iconColor = Colors.lightBlue;

    return TvFocusable(
      key: const ValueKey('sync_contact_us_tile'),
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => ContactUsDialog.show(
        context,
        launcherOverride: launcherOverride,
      ),
      onLongPress: () => CommunitySupportLinks.copyQqChannelLink(context),
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(
                color: theme.colorScheme.primary,
                width: isTv ? 2.5 : 2.0,
              )
            : Border.all(
                color: isDark ? Colors.white12 : Colors.grey.withAlpha(50),
                width: 1.0,
              );
        final titleColor = isFocused
            ? (isDark ? Colors.white : theme.colorScheme.primary)
            : theme.colorScheme.onSurface;
        final chevronColor = isFocused
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withAlpha(100);

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 20 : 16,
            vertical: isTv ? 16 : 14,
          ),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(
                  Icons.forum_outlined,
                  color: iconColor,
                  size: isTv ? 28 : 24,
                ),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '联系我们',
                            style: TextStyle(
                              fontSize: isTv ? 17 : 15,
                              fontWeight:
                                  isFocused ? FontWeight.bold : FontWeight.w600,
                              color: titleColor,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isTv ? 8 : 6,
                            vertical: isTv ? 3 : 2,
                          ),
                          decoration: BoxDecoration(
                            color: iconColor.withAlpha(isFocused ? 45 : 25),
                            borderRadius: BorderRadius.circular(isTv ? 6 : 4),
                            border: Border.all(
                              color: iconColor.withAlpha(isFocused ? 120 : 70),
                              width: isFocused ? 1.5 : 1.0,
                            ),
                          ),
                          child: Text(
                            '频道 · 仓库',
                            style: TextStyle(
                              fontSize: isTv ? 11 : 10,
                              fontWeight: FontWeight.bold,
                              color: iconColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: isTv ? 6 : 4),
                    ValueListenableBuilder<List<CommunityLinkItem>>(
                      valueListenable: CommunitySupportLinks.contactLinksNotifier,
                      builder: (_, __, ___) => Text(
                        CommunitySupportLinks.primaryContactSummary,
                        style: TextStyle(
                          fontSize: isTv ? 13 : 12,
                          color: isFocused
                              ? theme.colorScheme.onSurface.withAlpha(190)
                              : theme.colorScheme.onSurface.withAlpha(140),
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                size: isTv ? 24 : 20,
                color: chevronColor,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 紧凑版社区与仓库快捷跳转条（支持横向标签流与纵向单列排布）
class CommunityLinksBanner extends StatelessWidget {
  final Future<bool> Function(Uri uri)? launcherOverride;
  final bool vertical;

  const CommunityLinksBanner({
    super.key,
    this.launcherOverride,
    this.vertical = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: EdgeInsets.all(vertical ? 10 : 11),
      decoration: BoxDecoration(
        color: Colors.lightBlue.withAlpha(isDark ? 24 : 12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.lightBlue.withAlpha(isDark ? 70 : 48)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.link_rounded, size: 15, color: Colors.lightBlue),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '联系我们 · 官方社区与发版仓库',
                  maxLines: vertical ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: vertical ? 11.5 : 12,
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<List<CommunityLinkItem>>(
            valueListenable: CommunitySupportLinks.contactLinksNotifier,
            builder: (context, links, _) => vertical
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < links.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        _buildLinkChip(context, links[i], isDark, fullWidth: true),
                      ],
                    ],
                  )
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in links) _buildLinkChip(context, item, isDark),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkChip(
    BuildContext context,
    CommunityLinkItem item,
    bool isDark, {
    bool fullWidth = false,
  }) {
    final accent = ContactLinkBrandIcon.effectiveColorFor(item, isDark);
    final label = CommunitySupportLinks.compactLabelFor(item);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('community_banner_${item.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => CommunitySupportLinks.openExternalLink(
          context,
          url: item.url,
          label: label,
          launcherOverride: launcherOverride,
        ),
        onLongPress: () => CommunitySupportLinks.copyLink(
          context,
          url: item.url,
          label: label,
        ),
        child: Container(
          width: fullWidth ? double.infinity : null,
          padding: EdgeInsets.symmetric(horizontal: fullWidth ? 8 : 10, vertical: 6),
          decoration: BoxDecoration(
            color: accent.withAlpha(isDark ? 36 : 18),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withAlpha(isDark ? 85 : 55)),
          ),
          child: Row(
            mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
            children: [
              ContactLinkBrandIcon(item: item, size: 15, colorOverride: accent),
              const SizedBox(width: 6),
              if (fullWidth)
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: accent),
                  ),
                )
              else
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: accent),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
