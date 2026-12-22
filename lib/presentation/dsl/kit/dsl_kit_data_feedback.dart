import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';

/// 通用提示横幅 `Alert`（左侧发光强调条 + 柔和渐变光晕底板 + 圆形图标井）
class DslKitAlert extends StatefulWidget {
  final String title;
  final String description;
  final String tone;
  final bool closable;
  final VoidCallback? onClose;

  const DslKitAlert({
    super.key,
    required this.title,
    this.description = '',
    this.tone = 'info',
    this.closable = false,
    this.onClose,
  });

  @override
  State<DslKitAlert> createState() => _DslKitAlertState();
}

class _DslKitAlertState extends State<DslKitAlert> {
  bool _closed = false;

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final (Color ink, IconData icon) = switch (widget.tone) {
      'success' => (scheme.secondary, Icons.check_circle_rounded),
      'warning' => (scheme.tertiary, Icons.warning_rounded),
      'error' => (scheme.error, Icons.error_rounded),
      _ => (tokens.accent, Icons.info_rounded),
    };

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            ink.withOpacity(isDark ? 0.16 : 0.10),
            ink.withOpacity(isDark ? 0.05 : 0.03),
          ],
        ),
        border: Border.all(color: ink.withOpacity(isDark ? 0.30 : 0.22), width: 0.75),
        boxShadow: [
          BoxShadow(
            color: ink.withOpacity(isDark ? 0.14 : 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3.5,
              decoration: BoxDecoration(
                color: ink,
                boxShadow: [BoxShadow(color: ink.withOpacity(0.55), blurRadius: 8)],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: ink.withOpacity(0.16),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 16, color: ink),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, letterSpacing: -0.1, color: tokens.textPrimary),
                          ),
                          if (widget.description.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(widget.description, style: TextStyle(fontSize: 12, height: 1.45, color: tokens.textSecondary)),
                          ],
                        ],
                      ),
                    ),
                    if (widget.closable)
                      InkWell(
                        onTap: () {
                          setState(() => _closed = true);
                          widget.onClose?.call();
                        },
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(Icons.close_rounded, size: 16, color: tokens.textMuted),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 通用空状态 `Empty`（同心光环徽标 + 克制排版 + 高质感行动胶囊）
class DslKitEmpty extends StatelessWidget {
  final String title;
  final String description;
  final String actionLabel;
  final IconData icon;
  final VoidCallback? onAction;

  const DslKitEmpty({
    super.key,
    this.title = '暂无数据',
    this.description = '',
    this.actionLabel = '',
    this.icon = Icons.inbox_outlined,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 82,
              height: 82,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    tokens.accent.withOpacity(isDark ? 0.20 : 0.12),
                    tokens.accent.withOpacity(0.0),
                  ],
                ),
              ),
              alignment: Alignment.center,
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.14) : tokens.borderSubtle,
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(color: tokens.shadowColor.withOpacity(isDark ? 0.35 : 0.08), blurRadius: 14, offset: const Offset(0, 4)),
                  ],
                ),
                child: Icon(icon, size: 24, color: tokens.accent),
              ),
            ),
            const SizedBox(height: 12),
            Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: -0.2, color: tokens.textPrimary)),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(description, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, height: 1.45, color: tokens.textMuted)),
            ],
            if (actionLabel.isNotEmpty && onAction != null) ...[
              const SizedBox(height: 18),
              TvFocusable(
                scaleMultiplier: 1.03,
                borderRadius: BorderRadius.circular(999),
                showFocusBorder: false,
                onTap: onAction,
                builder: (_, focused) => AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [tokens.accent, tokens.accent.withOpacity(0.84)],
                    ),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: tokens.accent.withOpacity(focused ? 0.45 : 0.28),
                        blurRadius: focused ? 18 : 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Text(
                    actionLabel,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 通用流动光泽骨架屏 `Skeleton`（`text` / `card` / `list` / `poster-grid`）
class DslKitSkeleton extends StatefulWidget {
  final String variant;
  final int count;

  const DslKitSkeleton({super.key, this.variant = 'card', this.count = 3});

  @override
  State<DslKitSkeleton> createState() => _DslKitSkeletonState();
}

class _DslKitSkeletonState extends State<DslKitSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1450),
  )..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final count = widget.count.clamp(1, 8);
    return AnimatedBuilder(
      animation: _shimmer,
      builder: (_, __) {
        final t = _shimmer.value * 2 - 1;
        final base = tokens.surfaceSubtle.withOpacity(isDark ? 0.65 : 0.85);
        final hi = (isDark ? Colors.white : tokens.surfaceElevated).withOpacity(isDark ? 0.12 : 0.95);
        final grad = LinearGradient(
          begin: Alignment(t - 0.8, 0),
          end: Alignment(t + 0.8, 0),
          colors: [base, hi, base],
        );

        if (widget.variant == 'poster-grid') {
          return Row(
            children: [
              for (var i = 0; i < count.clamp(1, 5); i++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: i == count - 1 ? 0 : 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(aspectRatio: 0.72, child: _box(grad, tokens.radiusLg)),
                        const SizedBox(height: 8),
                        SizedBox(height: 11, width: 68, child: _box(grad, 6)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        }
        if (widget.variant == 'list') {
          return Column(
            children: [
              for (var i = 0; i < count; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      SizedBox(width: 40, height: 40, child: _box(grad, 999)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FractionallySizedBox(widthFactor: 0.52, child: SizedBox(height: 12, child: _box(grad, 6))),
                            const SizedBox(height: 7),
                            FractionallySizedBox(widthFactor: 0.82, child: SizedBox(height: 10, child: _box(grad, 6))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FractionallySizedBox(widthFactor: 0.45, child: SizedBox(height: 14, child: _box(grad, 6))),
            const SizedBox(height: 10),
            SizedBox(height: 11, width: double.infinity, child: _box(grad, 6)),
            const SizedBox(height: 8),
            FractionallySizedBox(widthFactor: 0.78, child: SizedBox(height: 11, child: _box(grad, 6))),
          ],
        );
      },
    );
  }

  Widget _box(Gradient gradient, double radius) => DecoratedBox(
        decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(radius)),
      );
}

/// 通用头像 `Avatar`（渐变底衬 + 镜面细环 + 发光状态点）
class DslKitAvatar extends StatelessWidget {
  final String name;
  final String imageUrl;
  final String size;
  final bool rounded;
  final bool online;

  const DslKitAvatar({
    super.key,
    this.name = '?',
    this.imageUrl = '',
    this.size = 'md',
    this.rounded = false,
    this.online = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final dim = switch (size) { 'sm' => 30.0, 'lg' => 52.0, 'xl' => 64.0, _ => 42.0 };
    final initial = name.trim().isNotEmpty ? name.trim().characters.first.toUpperCase() : '?';
    final radius = BorderRadius.circular(rounded ? tokens.radiusLg : 999);
    final onlineColor = Theme.of(context).colorScheme.secondary;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: dim,
          height: dim,
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tokens.accent.withOpacity(isDark ? 0.34 : 0.20),
                tokens.accent.withOpacity(isDark ? 0.14 : 0.08),
              ],
            ),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.18) : tokens.accent.withOpacity(0.24),
              width: 0.9,
            ),
            boxShadow: [
              BoxShadow(color: tokens.shadowColor.withOpacity(isDark ? 0.32 : 0.08), blurRadius: 10, offset: const Offset(0, 3)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: imageUrl.isNotEmpty
              ? Image.network(
                  imageUrl,
                  width: dim,
                  height: dim,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Text(
                    initial,
                    style: TextStyle(fontSize: dim * 0.4, fontWeight: FontWeight.w700, color: tokens.accent),
                  ),
                )
              : Text(
                  initial,
                  style: TextStyle(fontSize: dim * 0.4, fontWeight: FontWeight.w700, color: tokens.accent),
                ),
        ),
        if (online)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: dim * 0.27,
              height: dim * 0.27,
              decoration: BoxDecoration(
                color: onlineColor,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.surface, width: 2),
                boxShadow: [BoxShadow(color: onlineColor.withOpacity(0.45), blurRadius: 6)],
              ),
            ),
          ),
      ],
    );
  }
}
