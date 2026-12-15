import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import 'sponsor_author_page.dart';

/// 设置页「关于与支持」分区的「赞赏作者」入口卡片
class SponsorAuthorTile extends StatelessWidget {
  final bool isDark;

  const SponsorAuthorTile({super.key, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    const iconColor = Colors.pinkAccent;

    return TvFocusable(
      key: const ValueKey('sync_sponsor_author_tile'),
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SponsorAuthorPage()),
      ),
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
                  Icons.volunteer_activism_outlined,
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
                            '赞赏作者',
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
                            '支持开发',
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
                    Text(
                      '开源不易，欢迎通过爱发电支持项目持续开发',
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: isFocused
                            ? theme.colorScheme.onSurface.withAlpha(190)
                            : theme.colorScheme.onSurface.withAlpha(140),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
