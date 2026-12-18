import 'package:flutter/material.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';

/// 墨海设置页中的「外观与主题」入口卡片（支持触屏与 TV 遥控器焦点）
class AppearanceSettingsTile extends StatelessWidget {
  const AppearanceSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final service = AppearanceConfigService.instance;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final accent = service.accentColor;
        return TvFocusable(
          borderRadius: BorderRadius.circular(16),
          onTap: () => AppearanceSettingsSheet.show(context),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: isTv ? 18 : 16, vertical: isTv ? 16 : 14),
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.dividerColor, width: 0.8),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withOpacity(isDark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.palette_outlined, color: accent, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('外观与主题', style: TextStyle(fontSize: isTv ? 16 : 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        '背景模式、强调色、液态玻璃、状态栏',
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    service.summaryLabel,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: accent),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: theme.hintColor),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 四维原生外观设置面板（背景模式 / 强调色 / 液态玻璃 / 状态栏）
class AppearanceSettingsSheet extends StatelessWidget {
  const AppearanceSettingsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AppearanceSettingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = AppearanceConfigService.instance;
    final theme = Theme.of(context);
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom + 16;

    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final accent = service.accentColor;
        return Center(
          widthFactor: 1,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Container(
              margin: const EdgeInsets.fromLTRB(8, 24, 8, 0),
              padding: EdgeInsets.fromLTRB(20, 14, 20, bottomPad),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(color: theme.dividerColor, width: 0.8),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context, theme, accent, service),
                    const SizedBox(height: 16),
                    _buildSectionTitle(theme, '背景模式'),
                    const SizedBox(height: 8),
                    _buildThemeModeRow(theme, accent, service),
                    const SizedBox(height: 18),
                    _buildSectionTitle(theme, '主题强调色'),
                    const SizedBox(height: 10),
                    _buildAccentGrid(theme, service),
                    const SizedBox(height: 18),
                    _buildLiquidGlassCard(theme, accent, service),
                    const SizedBox(height: 18),
                    _buildSectionTitle(theme, '状态栏图标与显隐'),
                    const SizedBox(height: 8),
                    _buildStatusBarRow(theme, accent, service),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    Color accent,
    AppearanceConfigService service,
  ) {
    return Row(
      children: [
        Icon(Icons.palette_rounded, color: accent, size: 22),
        const SizedBox(width: 10),
        const Expanded(
          child: Text('外观与主题', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ),
        TextButton(
          onPressed: service.resetDefaults,
          child: Text('恢复默认', style: TextStyle(color: accent, fontWeight: FontWeight.w600)),
        ),
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, color: theme.hintColor),
          tooltip: '关闭',
        ),
      ],
    );
  }

  Widget _buildSectionTitle(ThemeData theme, String title) {
    return Text(
      title,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: theme.hintColor),
    );
  }

  Widget _buildThemeModeRow(ThemeData theme, Color accent, AppearanceConfigService service) {
    return Row(
      children: [
        for (var i = 0; i < AppThemeModePref.values.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _ChoicePill(
              label: AppThemeModePref.values[i].label,
              selected: service.themeModePref == AppThemeModePref.values[i],
              accent: accent,
              theme: theme,
              onTap: () => service.setThemeModePref(AppThemeModePref.values[i]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAccentGrid(ThemeData theme, AppearanceConfigService service) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final preset in kAppearanceAccentPresets)
          TvFocusable(
            borderRadius: BorderRadius.circular(14),
            scaleMultiplier: 1.03,
            onTap: () => service.setAccentColor(preset.colorValue),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: service.accentColorValue == preset.colorValue
                    ? preset.color.withOpacity(0.14)
                    : theme.cardColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: service.accentColorValue == preset.colorValue
                      ? preset.color
                      : theme.dividerColor,
                  width: service.accentColorValue == preset.colorValue ? 1.5 : 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(color: preset.color, shape: BoxShape.circle),
                    child: service.accentColorValue == preset.colorValue
                        ? const Icon(Icons.check_rounded, size: 11, color: Colors.white)
                        : null,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    preset.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: service.accentColorValue == preset.colorValue
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLiquidGlassCard(ThemeData theme, Color accent, AppearanceConfigService service) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      onTap: () => service.setLiquidGlassEnabled(!service.liquidGlassEnabled),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.dividerColor, width: 0.8),
        ),
        child: Row(
          children: [
            Icon(Icons.blur_on_rounded, color: accent, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('液态玻璃材质', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text('为导航栏、侧边栏启用半透明毛玻璃折射效果', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                ],
              ),
            ),
            Switch.adaptive(
              value: service.liquidGlassEnabled,
              activeColor: accent,
              onChanged: service.setLiquidGlassEnabled,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBarRow(ThemeData theme, Color accent, AppearanceConfigService service) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in AppStatusBarMode.values)
          SizedBox(
            width: 132,
            child: _ChoicePill(
              label: mode.label,
              selected: service.statusBarMode == mode,
              accent: accent,
              theme: theme,
              onTap: () => service.setStatusBarMode(mode),
            ),
          ),
      ],
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final ThemeData theme;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.accent,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.03,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? accent.withOpacity(0.14) : theme.cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : theme.dividerColor,
            width: selected ? 1.5 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? accent : theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}
