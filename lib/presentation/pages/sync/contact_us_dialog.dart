import 'package:flutter/material.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';

/// 联系我们多渠道跳转弹窗（腾讯频道【deepcloud】、deepcloud-releases 与 seacloud 仓库）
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

  static (IconData, Color) _styleFor(CommunityLinkItem item) => switch (item.iconType.isNotEmpty ? item.iconType : item.id) {
        'qq_channel' => (Icons.forum_outlined, Colors.lightBlue),
        'desktop_releases' => (Icons.desktop_windows_outlined, Colors.indigo),
        'bilibili' => (Icons.ondemand_video_rounded, Colors.pinkAccent),
        'seacloud_repo' || 'github' => (Icons.code_rounded, Colors.teal),
        _ => (Icons.public_rounded, Colors.teal),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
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
              '联系我们与官方仓库',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '欢迎加入腾讯频道交流反馈，或前往 GitHub 官方发布仓库获取最新版与提交 Issue：',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: theme.colorScheme.onSurface.withAlpha(175),
                ),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<List<CommunityLinkItem>>(
                valueListenable: CommunitySupportLinks.contactLinksNotifier,
                builder: (context, links, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < links.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      _buildChannelCard(context, links[i], theme, isDark, isTv),
                    ],
                  ],
                ),
              ),
            ],
          ),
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

  Widget _buildChannelCard(
    BuildContext context,
    CommunityLinkItem item,
    ThemeData theme,
    bool isDark,
    bool isTv,
  ) {
    final (icon, accent) = _styleFor(item);
    return TvFocusable(
      key: ValueKey('contact_link_${item.id}'),
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => CommunitySupportLinks.openExternalLink(
        context,
        url: item.url,
        label: item.title,
        launcherOverride: launcherOverride,
      ),
      onLongPress: () => CommunitySupportLinks.copyLink(
        context,
        url: item.url,
        label: item.title,
      ),
      builder: (context, isFocused) {
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 16 : 12,
            vertical: isTv ? 14 : 11,
          ),
          decoration: BoxDecoration(
            color: isFocused
                ? accent.withAlpha(isDark ? 45 : 22)
                : (isDark
                    ? theme.colorScheme.surfaceContainerHighest.withAlpha(70)
                    : theme.colorScheme.surfaceContainerLowest),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFocused
                  ? theme.colorScheme.primary
                  : accent.withAlpha(isDark ? 80 : 55),
              width: isFocused ? 2.0 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withAlpha(isDark ? 45 : 24),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withAlpha(24),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            item.badge,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.colorScheme.onSurface.withAlpha(155),
                      ),
                    ),
                  ],
                ),
              ),
              if (!isTv)
                Tooltip(
                  message: '复制链接',
                  child: InkWell(
                    key: ValueKey('contact_copy_${item.id}'),
                    canRequestFocus: false,
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => CommunitySupportLinks.copyLink(
                      context,
                      url: item.url,
                      label: item.title,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 16,
                        color: theme.colorScheme.onSurface.withAlpha(140),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 2),
              Icon(Icons.open_in_new_rounded, size: 16, color: accent),
            ],
          ),
        );
      },
    );
  }
}
