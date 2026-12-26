import 'package:flutter/material.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import 'contact_link_brand_icon.dart';

/// 联系我们极简图标跳转弹窗（QQ 频道、GitHub 仓库1/仓库2、TG，点击直达不展示长地址）
class ContactUsDialog extends StatelessWidget {
  final Future<bool> Function(Uri uri)? launcherOverride;

  const ContactUsDialog({super.key, this.launcherOverride});

  static Future<void> show(
    BuildContext context, {
    Future<bool> Function(Uri uri)? launcherOverride,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => ContactUsDialog(launcherOverride: launcherOverride),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.lightBlue.withAlpha(isDark ? 50 : 25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.forum_outlined, color: Colors.lightBlue, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              '联系我们',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '点击图标直接跳转，长按可复制链接',
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurface.withAlpha(160),
              ),
            ),
            const SizedBox(height: 14),
            ValueListenableBuilder<List<CommunityLinkItem>>(
              valueListenable: CommunitySupportLinks.contactLinksNotifier,
              builder: (context, links, _) => Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.start,
                children: [
                  for (final item in links)
                    _buildIconTile(context, item, theme, isDark, isTv),
                ],
              ),
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton.icon(
          onPressed: () => CommunitySupportLinks.syncFromCloud(),
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('刷新'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _buildIconTile(
    BuildContext context,
    CommunityLinkItem item,
    ThemeData theme,
    bool isDark,
    bool isTv,
  ) {
    final accent = ContactLinkBrandIcon.effectiveColorFor(item, isDark);
    final label = CommunitySupportLinks.compactLabelFor(item);
    final tileWidth = isTv ? 96.0 : 76.0;

    return Tooltip(
      message: '点击打开 $label（长按复制）',
      child: TvFocusable(
        key: ValueKey('contact_link_${item.id}'),
        borderRadius: BorderRadius.circular(14),
        scaleMultiplier: isTv ? 1.05 : 1.03,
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
        builder: (context, isFocused) => Container(
          width: tileWidth,
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: isTv ? 14 : 12,
          ),
          decoration: BoxDecoration(
            color: isFocused
                ? accent.withAlpha(isDark ? 48 : 24)
                : (isDark
                    ? theme.colorScheme.surfaceContainerHighest.withAlpha(70)
                    : theme.colorScheme.surfaceContainerLowest),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isFocused
                  ? theme.colorScheme.primary
                  : accent.withAlpha(isDark ? 90 : 60),
              width: isFocused ? 2.0 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: isTv ? 44 : 38,
                height: isTv ? 44 : 38,
                decoration: BoxDecoration(
                  color: accent.withAlpha(isDark ? 36 : 18),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: ContactLinkBrandIcon(
                  item: item,
                  size: isTv ? 24 : 22,
                  colorOverride: accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
