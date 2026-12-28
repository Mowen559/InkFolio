import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/config/player_kernel_preferences.dart';

/// 设置页「海阔兼容播放内核」开关（Android Media3 ExoPlayer HLS 直连，实验）
class PlayerKernelSettingsTile extends StatelessWidget {
  final bool isDark;

  const PlayerKernelSettingsTile({super.key, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AnimatedBuilder(
      animation: PlayerKernelPreferences.instance,
      builder: (context, _) {
        final enabled = PlayerKernelPreferences.instance.hikerCompatEnabled;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: isDark ? cs.surface : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: enabled
                  ? cs.primary.withAlpha(150)
                  : (isDark ? Colors.white12 : Colors.grey.withAlpha(50)),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: cs.primary.withAlpha(enabled ? 42 : 20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.play_circle_outline_rounded,
                  color: cs.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '海阔兼容播放内核（实验）',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      enabled
                          ? '已启用：Android ExoPlayer 直连 HLS/fMP4，跳过本地代理播放列表重写'
                          : '关闭：使用默认 libmpv 内核；开启后使用 Media3 ExoPlayer 兼容内核',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withAlpha(140),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('settings_player_kernel_compat_switch'),
                value: enabled,
                onChanged: (v) {
                  PlayerKernelPreferences.instance.setHikerCompatEnabled(v);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 设置页「自动播放」开关：关闭后进入详情页/点开片源不再自动起播首集
class AutoPlaySettingsTile extends StatelessWidget {
  final bool isDark;

  const AutoPlaySettingsTile({super.key, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: AppSettings.instance,
      builder: (context, _) {
        final enabled = AppSettings.instance.autoPlayOnDetailEnter;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: isDark ? cs.surface : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: enabled
                  ? cs.primary.withAlpha(150)
                  : (isDark ? Colors.white12 : Colors.grey.withAlpha(50)),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: cs.primary.withAlpha(enabled ? 42 : 20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: cs.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自动播放',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      enabled
                          ? '已开启：进入详情页或点开可播资源时自动起播首集'
                          : '已关闭：打开详情页/片源后保持暂停，需手动点选集或播放',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withAlpha(140),
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('settings_auto_play_detail_switch'),
                value: enabled,
                onChanged: (v) {
                  AppSettings.instance.setAutoPlayOnDetailEnter(v);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
