import 'package:flutter/material.dart';
import '../market/plaza_author_profile_sheet.dart';
import 'cloud_sidebar_invite_pane.dart';

/// 云端通行证卡片顶部「粉丝数」微章（点击打开作者主页抽屉）
class CloudAuthFollowerBadge extends StatelessWidget {
  final String? userId;
  final String username;
  final String? avatar;
  final int? followerCount;
  final VoidCallback onChanged;
  final ValueChanged<int> onCountSynced;

  const CloudAuthFollowerBadge({
    super.key,
    required this.userId,
    required this.username,
    this.avatar,
    required this.followerCount,
    required this.onChanged,
    required this.onCountSynced,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: const ValueKey('cloud_auth_follower_badge'),
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        final uid = int.tryParse(userId ?? '');
        if (uid == null || uid <= 0) return;
        PlazaAuthorProfileSheet.show(
          context,
          userId: uid,
          initialName: username,
          initialAvatar: avatar,
          onChanged: onChanged,
          onFollowSynced: (_, count) => onCountSynced(count),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withOpacity(0.10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          followerCount != null ? '粉丝 $followerCount' : '粉丝 --',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

/// 云端通行证卡片顶部「我的邀请」快捷按钮（点击弹出完整邀请管理面板）
class CloudAuthMyInviteButton extends StatelessWidget {
  const CloudAuthMyInviteButton({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: const ValueKey('cloud_auth_my_invite_btn'),
      borderRadius: BorderRadius.circular(20),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => const FractionallySizedBox(
          heightFactor: 0.72,
          child: CloudSidebarInvitePane(),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withOpacity(0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.colorScheme.primary.withOpacity(0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.confirmation_number_outlined,
              size: 13,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 4),
            Text(
              '我的邀请',
              style: TextStyle(
                fontSize: 11.5,
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
