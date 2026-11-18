import 'dart:async' show Timer;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/sync/cloud_handoff_service.dart';

/// 跨端接力悬浮条卡片组件 (HomeHandoffBanner)
class HomeHandoffBanner extends StatefulWidget {
  final HandoffPointer pointer;
  final VoidCallback onDismiss;
  final VoidCallback onPlay;

  const HomeHandoffBanner({
    super.key,
    required this.pointer,
    required this.onDismiss,
    required this.onPlay,
  });

  @override
  State<HomeHandoffBanner> createState() => _HomeHandoffBannerState();
}

class _HomeHandoffBannerState extends State<HomeHandoffBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  Timer? _autoDismissTimer;
  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.12),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ));

    _controller.forward();
    _startTimer();
  }

  void _startTimer() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(const Duration(seconds: 5), () {
      _triggerDismiss();
    });
  }

  void _pauseTimer() {
    _autoDismissTimer?.cancel();
  }

  void _resumeTimer() {
    if (!_isDismissing) {
      _startTimer();
    }
  }

  Future<void> _triggerDismiss() async {
    if (_isDismissing || !mounted) return;
    _isDismissing = true;
    _autoDismissTimer?.cancel();
    try {
      await _controller.reverse();
    } catch (_) {}
    if (mounted) {
      widget.onDismiss();
    }
  }

  @override
  void didUpdateWidget(covariant HomeHandoffBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pointer.updatedAt != widget.pointer.updatedAt ||
        oldWidget.pointer.videoUrl != widget.pointer.videoUrl) {
      _isDismissing = false;
      _controller.forward();
      _startTimer();
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pointer = widget.pointer;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenW = MediaQuery.of(context).size.width;
    final cardWidth = math.min(340.0, math.max(260.0, screenW - 32));

    return MouseRegion(
      onEnter: (_) => _pauseTimer(),
      onExit: (_) => _resumeTimer(),
      child: Listener(
        onPointerDown: (_) => _pauseTimer(),
        onPointerUp: (_) => _resumeTimer(),
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SlideTransition(
            position: _slideAnimation,
            child: Material(
              elevation: 10,
              shadowColor: Colors.black.withOpacity(0.22),
              borderRadius: BorderRadius.circular(16),
              color: isDark ? theme.colorScheme.surfaceContainerHigh : theme.colorScheme.surface,
              child: Container(
                width: cardWidth,
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: theme.colorScheme.primary.withOpacity(0.28),
                    width: 0.9,
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      theme.colorScheme.primary.withOpacity(isDark ? 0.14 : 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.phonelink_ring_rounded,
                          color: theme.colorScheme.primary,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '跨端接力 · 来自${pointer.deviceName}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          pointer.progressFormatted,
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.textTheme.bodySmall?.color?.withOpacity(0.75),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            _triggerDismiss();
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: theme.hintColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${pointer.seriesTitle} ${pointer.episodeTitle}'.trim(),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.play_arrow_rounded, size: 15),
                          label: const Text('接力续播', style: TextStyle(fontSize: 12)),
                          onPressed: () {
                            _triggerDismiss();
                            widget.onPlay();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
