import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/theme/local_skin_library_service.dart';
import '../../components/tv_focusable_card.dart';

/// 本地已导入 `.dcskin` 2.0 主题皮肤库管理区块（支持切换 / 复制导出 / 删除）。
class InstalledSkinsSection extends StatelessWidget {
  final AppearanceConfigService service;

  const InstalledSkinsSection({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    final library = LocalSkinLibraryService.instance;
    return AnimatedBuilder(
      animation: library,
      builder: (context, _) {
        final entries = library.entries;
        if (entries.isEmpty) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final accent = service.accentColor;
        final isDark = theme.brightness == Brightness.dark;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 14),
            Text(
              '已导入主题库（${entries.length}）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in entries)
                  _InstalledSkinChip(
                    name: entry.pkg.name,
                    primary: entry.pkg.primaryColor,
                    secondary: entry.pkg.palettes
                        ?.toneFor(theme.brightness)
                        .secondary,
                    badgeColor: entry.pkg.badgeColor,
                    active: service.accentLabel == entry.pkg.name &&
                        service.activeCustomPalettes != null,
                    isDark: isDark,
                    accent: accent,
                    borderColor: theme.dividerColor,
                    cardColor: theme.cardColor,
                    onTap: () => service.applyDcSkinJson(
                      entry.rawJson,
                      saveToLibrary: false,
                    ),
                    onExport: () async {
                      await Clipboard.setData(ClipboardData(text: entry.rawJson));
                      if (context.mounted) {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          SnackBar(content: Text('已复制「${entry.pkg.name}」配置')),
                        );
                      }
                    },
                    onDelete: () => library.removeById(entry.id),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _InstalledSkinChip extends StatelessWidget {
  final String name;
  final Color primary;
  final Color? secondary;
  final Color? badgeColor;
  final bool active;
  final bool isDark;
  final Color accent;
  final Color borderColor;
  final Color cardColor;
  final VoidCallback onTap;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  const _InstalledSkinChip({
    required this.name,
    required this.primary,
    this.secondary,
    this.badgeColor,
    required this.active,
    required this.isDark,
    required this.accent,
    required this.borderColor,
    required this.cardColor,
    required this.onTap,
    required this.onExport,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.02,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
        decoration: BoxDecoration(
          color: active ? primary.withOpacity(isDark ? 0.24 : 0.14) : cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? primary : borderColor,
            width: active ? 1.4 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MiniDot(color: primary),
            if (secondary != null) ...[
              const SizedBox(width: 2),
              _MiniDot(color: secondary!),
            ],
            if (badgeColor != null) ...[
              const SizedBox(width: 2),
              _MiniDot(color: badgeColor!),
            ],
            const SizedBox(width: 7),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            IconButton(
              onPressed: onExport,
              icon: const Icon(Icons.copy_rounded, size: 14),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              tooltip: '复制 JSON',
            ),
            IconButton(
              onPressed: onDelete,
              icon: Icon(Icons.close_rounded, size: 14, color: accent.withOpacity(0.8)),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              tooltip: '移除',
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniDot extends StatelessWidget {
  final Color color;
  const _MiniDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
