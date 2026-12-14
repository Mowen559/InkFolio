import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_profile_helper.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import 'tv_focusable_card.dart';

/// Live Cloud Passport identity entry shared by the Hiker sidebar variants.
class HikerSidebarProfileEntry extends StatelessWidget {
  final VoidCallback onTap;
  final bool compact;

  const HikerSidebarProfileEntry({super.key, required this.onTap, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final auth = CloudAuthService.instance;
    return AnimatedBuilder(
      animation: auth,
      builder: (context, _) {
        final isTv = DeviceProfile.isTv(context);
        final signedIn = auth.isLoggedIn;
        final username = (auth.username ?? '').trim();
        final bio = (auth.bio ?? '').trim();
        final avatarUrl = signedIn && CloudUserProfile.isSafeAvatarUrl(auth.avatar) ? auth.avatar!.trim() : null;
        final title = signedIn
            ? (username.isEmpty ? '已登录用户' : username)
            : (auth.isOfflineGuestMode ? '离线模式' : '未登录');
        final subtitle = signedIn ? (bio.isNotEmpty ? bio : '云端通行证 · 已登录') : '点击登录云端通行证';
        final colors = Theme.of(context).colorScheme;

        return TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          scaleMultiplier: isTv ? 1.05 : 1.02,
          builder: (context, focused) => Semantics(
            button: true,
            label: '$title，$subtitle',
            child: Container(
              height: compact ? (isTv ? 46 : 36) : (isTv ? 68 : 54),
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : (isTv ? 14 : 10)),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withOpacity(
                    isTv ? (focused ? 0.98 : 0.88) : (focused ? 0.72 : 0.4)),
                borderRadius: BorderRadius.circular(compact ? 10 : 12),
                border:
                    Border.all(color: colors.outlineVariant.withOpacity(0.5)),
              ),
              child: LayoutBuilder(
                builder: (context, c) {
                  final iconOnly = c.maxWidth < 40;
                  final radius = compact ? (isTv ? 14.0 : 12.0) : (isTv ? 21.0 : 17.0);
                  final fallbackIcon = Icon(
                    signedIn ? Icons.person_rounded : Icons.cloud_outlined,
                    size: compact ? (isTv ? 16 : 14) : (isTv ? 23 : 19),
                    color: colors.primary,
                  );
                  final avatar = CircleAvatar(
                    radius: radius,
                    backgroundColor: colors.primaryContainer,
                    child: avatarUrl == null
                        ? fallbackIcon
                        : ClipOval(
                            child: Image.network(
                              avatarUrl,
                              width: radius * 2,
                              height: radius * 2,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => fallbackIcon,
                            ),
                          ),
                  );
                  if (iconOnly) return Center(child: avatar);
                  return Row(
                    children: [
                      avatar,
                      SizedBox(width: compact ? 7 : 10),
                      Expanded(
                        child: compact
                            ? Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: isTv ? 14 : 12, fontWeight: FontWeight.w600))
                            : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: isTv ? 16 : 13,
                                    fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: isTv ? 13 : 11,
                                    color: colors.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      if (!compact)
                        Icon(Icons.chevron_right_rounded,
                            size: isTv ? 23 : 19, color: colors.onSurfaceVariant),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
