import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/dcskin_models.dart';
import 'deep_ui_tokens.dart';

/// 氛围微特效元数据选项（供外观设置面板消费）。
const List<({String id, String label})> kSeasonalFxOptions = [
  (id: 'auto', label: '跟随主题'),
  (id: 'none', label: '关闭'),
  (id: 'snow', label: '飘雪'),
  (id: 'sakura', label: '落樱'),
  (id: 'sunbeam', label: '暖阳'),
  (id: 'maple', label: '丹枫'),
  (id: 'ink-wash', label: '烟岚'),
  (id: 'particles', label: '微粒'),
  (id: 'stars', label: '星芒'),
];

/// 非阻塞式四季氛围微特效叠层（遵循 `disableAnimations` 与低性能降级）。
class SeasonalFxOverlay extends StatefulWidget {
  final String effectType;
  final DcSkinFxConfig? fxConfig;

  const SeasonalFxOverlay({
    super.key,
    required this.effectType,
    this.fxConfig,
  });

  @override
  State<SeasonalFxOverlay> createState() => _SeasonalFxOverlayState();
}

class _SeasonalFxOverlayState extends State<SeasonalFxOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  List<_FxParticle> _particles = const [];
  String _activeEffect = 'none';
  bool _appResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    _syncEffect(widget.effectType, widget.fxConfig);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncAnimationState();
  }

  @override
  void didUpdateWidget(covariant SeasonalFxOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effectType != widget.effectType ||
        oldWidget.fxConfig != widget.fxConfig) {
      _syncEffect(widget.effectType, widget.fxConfig);
    }
  }

  void _syncEffect(String effect, DcSkinFxConfig? cfg) {
    final mapped = cfg != null
        ? _shapeToEffect(cfg.shape)
        : effect;
    _activeEffect = mapped;
    if (mapped == 'none' || mapped.isEmpty) {
      _particles = const [];
      _controller.stop();
      return;
    }
    _particles = _buildParticles(mapped, cfg: cfg);
    _syncAnimationState();
  }

  void _syncAnimationState() {
    final active = _activeEffect != 'none' && _particles.isNotEmpty && _appResumed;
    if (active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  static String _shapeToEffect(String shape) => switch (shape) {
        'snow' => 'snow',
        'petal' => 'sakura',
        'leaf' => 'maple',
        'mist' => 'ink-wash',
        'spark' => 'stars',
        _ => 'particles',
      };

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_activeEffect == 'none' || _particles.isEmpty) {
      return const SizedBox.shrink();
    }
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      return const SizedBox.shrink();
    }
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final reduced = tokens.disableHeavyEffects;

    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            // 手机/TV 端按 20fps 量化重绘（24s * 20 = 480 帧），视觉依然柔和流畅且大幅降低 GPU 发热
            final progress = reduced
                ? (_controller.value * 480).floorToDouble() / 480.0
                : _controller.value;
            return CustomPaint(
              painter: _SeasonalFxPainter(
                effectType: _activeEffect,
                particles: _particles,
                progress: progress,
                primary: tokens.accent,
                secondary: tokens.secondaryAccent,
                fxConfig: widget.fxConfig,
                isDark: isDark,
                reduced: reduced,
              ),
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    );
  }

  static List<_FxParticle> _buildParticles(String effect, {DcSkinFxConfig? cfg}) {
    final rng = math.Random(effect.hashCode ^ 2026);
    final speedScale = cfg?.speed ?? 1.0;
    final count = cfg != null
        ? cfg.count.clamp(4, 60)
        : switch (effect) {
            'snow' => 42,
            'sakura' => 24,
            'maple' => 18,
            'sunbeam' => 26,
            'ink-wash' => 8,
            'stars' => 46,
            _ => 28,
          };
    return List.generate(count, (i) {
      final depth = 0.45 + rng.nextDouble() * 0.55;
      return _FxParticle(
        seedX: rng.nextDouble(),
        seedY: rng.nextDouble(),
        speedY: ((effect == 'sunbeam' || effect == 'ink-wash')
                ? (0.18 + rng.nextDouble() * 0.30)
                : (0.45 + depth * 0.90)) *
            speedScale,
        driftX: (rng.nextDouble() - 0.5) * 0.16,
        swayAmp: 0.012 + rng.nextDouble() * 0.025,
        swayFreq: 1 + rng.nextInt(3),
        phase: rng.nextDouble() * math.pi * 2,
        size: switch (effect) {
          'snow' => 1.6 + depth * 3.0,
          'sakura' => 4.2 + depth * 4.8,
          'maple' => 5.5 + depth * 6.0,
          'sunbeam' => 1.8 + depth * 2.8,
          'ink-wash' => 55.0 + depth * 65.0,
          'stars' => 1.0 + depth * 1.9,
          _ => 1.5 + depth * 2.5,
        },
        alpha: 0.22 + depth * 0.42,
        rotSpeed: (rng.nextDouble() - 0.5) * 2.0,
        alt: i.isEven,
      );
    });
  }
}

class _FxParticle {
  final double seedX;
  final double seedY;
  final double speedY;
  final double driftX;
  final double swayAmp;
  final int swayFreq;
  final double phase;
  final double size;
  final double alpha;
  final double rotSpeed;
  final bool alt;

  const _FxParticle({
    required this.seedX,
    required this.seedY,
    required this.speedY,
    required this.driftX,
    required this.swayAmp,
    required this.swayFreq,
    required this.phase,
    required this.size,
    required this.alpha,
    required this.rotSpeed,
    required this.alt,
  });
}

class _SeasonalFxPainter extends CustomPainter {
  final String effectType;
  final List<_FxParticle> particles;
  final double progress;
  final Color primary;
  final Color secondary;
  final DcSkinFxConfig? fxConfig;
  final bool isDark;
  final bool reduced;

  const _SeasonalFxPainter({
    required this.effectType,
    required this.particles,
    required this.progress,
    required this.primary,
    required this.secondary,
    this.fxConfig,
    required this.isDark,
    required this.reduced,
  });

  Color _paletteColor(int index, Color fallback) {
    final colors = fxConfig?.colors;
    if (colors != null && colors.isNotEmpty) {
      return colors[index % colors.length];
    }
    return fallback;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = progress * math.pi * 2;
    if (effectType == 'sunbeam' || fxConfig?.ambientRays == true) {
      _paintSunbeams(canvas, size, t);
    }

    final limit = reduced ? math.min(14, (particles.length * 0.45).ceil()) : particles.length;
    final paint = Paint()..isAntiAlias = true;

    for (var i = 0; i < limit; i++) {
      final p = particles[i];
      final yNorm = (p.seedY + progress * p.speedY) % 1.0;
      final xNorm = (p.seedX +
              progress * p.driftX +
              math.sin(t * p.swayFreq + p.phase) * p.swayAmp) %
          1.0;
      final x = (xNorm < 0 ? xNorm + 1.0 : xNorm) * size.width;
      final upward = fxConfig != null
          ? fxConfig!.direction == 'up'
          : effectType == 'ink-wash';
      final y = (upward ? 1.0 - yNorm : yNorm) * size.height;

      switch (effectType) {
        case 'snow':
          final base = _paletteColor(i, isDark ? Colors.white : primary);
          final color = base.withOpacity(p.alpha * (isDark ? 0.85 : 0.42));
          paint.color = color;
          canvas.drawCircle(Offset(x, y), p.size, paint);
          if (p.size > 3.2) {
            paint.color = color.withOpacity(color.opacity * 0.28);
            canvas.drawCircle(Offset(x, y), p.size * 2.1, paint);
          }
          break;
        case 'sakura':
          _drawPetal(canvas, paint, Offset(x, y), p, t,
              _paletteColor(0, const Color(0xFFF3A7BC)),
              _paletteColor(1, const Color(0xFFFBD1DE)));
          break;
        case 'maple':
          _drawMapleLeaf(canvas, paint, Offset(x, y), p, t);
          break;
        case 'sunbeam':
          final twinkle = 0.55 + 0.45 * math.sin(t * 2 + p.phase);
          paint.color = _paletteColor(i, p.alt ? secondary : const Color(0xFFFFD88A))
              .withOpacity(p.alpha * twinkle * (isDark ? 0.55 : 0.45));
          canvas.drawCircle(Offset(x, y), p.size, paint);
          break;
        case 'stars':
          final twinkle = 0.25 + 0.75 * math.pow((math.sin(t * 2 + p.phase) + 1) * 0.5, 2);
          paint.color = _paletteColor(i, isDark ? Colors.white : primary)
              .withOpacity(p.alpha * twinkle.toDouble() * 0.85);
          canvas.drawCircle(Offset(x, y), p.size, paint);
          break;
        case 'ink-wash':
          final base = _paletteColor(i, p.alt ? primary : secondary);
          paint.shader = RadialGradient(
            colors: [
              base.withOpacity(isDark ? 0.14 : 0.09),
              base.withOpacity(0.0),
            ],
          ).createShader(Rect.fromCircle(center: Offset(x, y), radius: p.size));
          canvas.drawCircle(Offset(x, y), p.size, paint);
          paint.shader = null;
          break;
        default:
          paint.color = _paletteColor(i, p.alt ? primary : secondary)
              .withOpacity(p.alpha * (isDark ? 0.42 : 0.28));
          canvas.drawCircle(Offset(x, y), p.size, paint);
      }
    }
  }

  void _paintSunbeams(Canvas canvas, Size size, double t) {
    final sway = math.sin(t) * size.width * 0.04;
    final beamPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [
          secondary.withOpacity(isDark ? 0.10 : 0.12),
          primary.withOpacity(isDark ? 0.04 : 0.05),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);

    final path = Path()
      ..moveTo(size.width * 0.55 + sway, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width * 0.45 + sway, size.height)
      ..lineTo(size.width * 0.12 + sway, size.height)
      ..close();
    canvas.drawPath(path, beamPaint);
  }

  void _drawPetal(Canvas canvas, Paint paint, Offset center, _FxParticle p,
      double t, Color darkTone, Color lightTone) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(t * p.rotSpeed + p.phase);
    paint.color = (p.alt ? darkTone : lightTone)
        .withOpacity(p.alpha * (isDark ? 0.72 : 0.85));
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size * 1.65),
      paint,
    );
    canvas.restore();
  }

  void _drawMapleLeaf(
      Canvas canvas, Paint paint, Offset center, _FxParticle p, double t) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(t * p.rotSpeed + p.phase);
    final s = p.size;
    final path = Path()
      ..moveTo(0, -s)
      ..lineTo(s * 0.32, -s * 0.28)
      ..lineTo(s * 0.92, -s * 0.18)
      ..lineTo(s * 0.42, s * 0.28)
      ..lineTo(s * 0.56, s * 0.85)
      ..lineTo(0, s * 0.48)
      ..lineTo(-s * 0.56, s * 0.85)
      ..lineTo(-s * 0.42, s * 0.28)
      ..lineTo(-s * 0.92, -s * 0.18)
      ..lineTo(-s * 0.32, -s * 0.28)
      ..close();
    paint.color = _paletteColor(p.alt ? 0 : 1,
            p.alt ? const Color(0xFFD65A31) : const Color(0xFFE0A43B))
        .withOpacity(p.alpha * (isDark ? 0.76 : 0.80));
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SeasonalFxPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.effectType != effectType ||
      oldDelegate.primary != primary ||
      oldDelegate.isDark != isDark;
}
