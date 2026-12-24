import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';

class SponsorSlotSpec {
  final Key cardKey;
  final String title;
  final String badge;
  final String scanHint;
  final String assetPath;
  final Color accent;
  final IconData icon;

  const SponsorSlotSpec({
    required this.cardKey,
    required this.title,
    required this.badge,
    required this.scanHint,
    required this.assetPath,
    required this.accent,
    required this.icon,
  });
}

/// 单个赞赏收款码卡片（支持自动加载图片、点击放大预览及缺失安全占位）
class SponsorQrSlotCard extends StatelessWidget {
  final SponsorSlotSpec spec;
  final Future<Uint8List?> future;
  final bool embedded;

  const SponsorQrSlotCard({
    super.key,
    required this.spec,
    required this.future,
    required this.embedded,
  });

  void _showQrZoomDialog(BuildContext context, Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(spec.icon, color: spec.accent, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                spec.title,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: spec.accent.withAlpha(90)),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280, maxHeight: 380),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              spec.scanHint,
              style: TextStyle(fontSize: 13, color: Theme.of(ctx).hintColor),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        final hasImage = bytes != null && bytes.isNotEmpty;
        return TvFocusable(
          key: spec.cardKey,
          borderRadius: BorderRadius.circular(embedded ? 12 : 16),
          scaleMultiplier: isTv ? 1.03 : 1.01,
          onTap: () {
            if (hasImage) {
              _showQrZoomDialog(context, bytes);
            } else {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('${spec.title}暂未配置，当前为预留位置'),
                  duration: const Duration(seconds: 2),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          },
          builder: (context, isFocused) {
            final bg = isFocused
                ? (isDark
                    ? theme.colorScheme.primary.withAlpha(45)
                    : theme.colorScheme.primaryContainer.withAlpha(120))
                : (isDark ? theme.colorScheme.surface : Colors.white);
            final border = isFocused
                ? Border.all(
                    color: theme.colorScheme.primary,
                    width: isTv ? 2.5 : 2.0,
                  )
                : Border.all(
                    color: isDark ? Colors.white12 : Colors.grey.withAlpha(55),
                  );

            return Container(
              padding: EdgeInsets.all(embedded ? 10 : (isTv ? 20 : 16)),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(embedded ? 12 : 16),
                border: border,
              ),
              child: LayoutBuilder(
                builder: (context, boxConstraints) {
                  final showBadge = boxConstraints.maxWidth >= 210;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(isTv, showBadge),
                      SizedBox(height: embedded ? 10 : 14),
                      _buildQrBox(
                        bytes,
                        theme,
                        isDark,
                        isTv,
                        boxConstraints.maxWidth,
                      ),
                      SizedBox(height: embedded ? 8 : 12),
                      Text(
                        hasImage ? '${spec.scanHint}（点击放大）' : spec.scanHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: embedded ? 11.5 : (isTv ? 13 : 12),
                          fontWeight: FontWeight.w600,
                          color: spec.accent,
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHeader(bool isTv, bool showBadge) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          spec.icon,
          color: spec.accent,
          size: embedded ? 17 : (isTv ? 22 : 20),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            spec.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: embedded ? 13.5 : (isTv ? 17 : 15.5),
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (showBadge) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: spec.accent.withAlpha(24),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              spec.badge,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: spec.accent,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildQrBox(
    Uint8List? bytes,
    ThemeData theme,
    bool isDark,
    bool isTv,
    double availableWidth,
  ) {
    final targetW = embedded ? 184.0 : (isTv ? 260.0 : 230.0);
    final width = availableWidth.isFinite
        ? math.min(targetW, math.max(120.0, availableWidth))
        : targetW;
    if (bytes != null && bytes.isNotEmpty) {
      return Container(
        width: width,
        height: width * 1.12,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: spec.accent.withAlpha(80)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(bytes, fit: BoxFit.contain),
        ),
      );
    }

    final compactPlaceholder = width < 150;
    return Container(
      width: width,
      height: width,
      padding: EdgeInsets.all(compactPlaceholder ? 8 : 12),
      decoration: BoxDecoration(
        color: spec.accent.withAlpha(isDark ? 20 : 10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: spec.accent.withAlpha(isDark ? 90 : 75),
          width: 1.2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.qr_code_2_rounded,
            size: isTv ? 72 : (compactPlaceholder ? 36 : 56),
            color: spec.accent.withAlpha(185),
          ),
          SizedBox(height: compactPlaceholder ? 4 : 8),
          Text(
            '预留收款码位置',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compactPlaceholder ? 11.5 : 12.5,
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.onSurface.withAlpha(210),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            spec.assetPath,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              color: theme.colorScheme.onSurface.withAlpha(135),
            ),
          ),
        ],
      ),
    );
  }
}
