import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';

/// 通用多行文本输入 `Textarea`（柔和表面 + 聚焦光晕描边）
class DslKitTextarea extends StatefulWidget {
  final String label;
  final String placeholder;
  final String initialValue;
  final int maxLines;
  final int? maxLength;
  final bool disabled;
  final ValueChanged<String> onChanged;

  const DslKitTextarea({
    super.key,
    this.label = '',
    this.placeholder = '请输入内容...',
    this.initialValue = '',
    this.maxLines = 4,
    this.maxLength,
    this.disabled = false,
    required this.onChanged,
  });

  @override
  State<DslKitTextarea> createState() => _DslKitTextareaState();
}

class _DslKitTextareaState extends State<DslKitTextarea> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label.isNotEmpty) ...[
          Text(widget.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0.1, color: tokens.textPrimary)),
          const SizedBox(height: 7),
        ],
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            boxShadow: [
              BoxShadow(color: tokens.shadowColor.withOpacity(isDark ? 0.22 : 0.04), blurRadius: 10, offset: const Offset(0, 2)),
            ],
          ),
          child: TextField(
            controller: _ctrl,
            enabled: !widget.disabled,
            minLines: widget.maxLines,
            maxLines: widget.maxLines + 2,
            maxLength: widget.maxLength,
            onChanged: widget.onChanged,
            style: TextStyle(fontSize: 13.5, color: tokens.textPrimary, height: 1.5),
            decoration: InputDecoration(
              hintText: widget.placeholder,
              hintStyle: TextStyle(fontSize: 13, color: tokens.textMuted.withOpacity(0.8)),
              filled: true,
              fillColor: tokens.surfaceSubtle.withOpacity(isDark ? 0.72 : 0.85),
              contentPadding: const EdgeInsets.all(14),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                borderSide: BorderSide(color: isDark ? Colors.white.withOpacity(0.10) : tokens.borderSubtle, width: 0.75),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                borderSide: BorderSide(color: tokens.accent.withOpacity(0.9), width: 1.4),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                borderSide: BorderSide(color: tokens.borderSubtle.withOpacity(0.45), width: 0.75),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 通用计数器 `InputNumber`（高定胶囊分隔步进器 + 等宽数字排版 + TV 寻焦）
class DslKitInputNumber extends StatelessWidget {
  final num value;
  final num min;
  final num max;
  final num step;
  final bool disabled;
  final ValueChanged<num> onChanged;

  const DslKitInputNumber({
    super.key,
    required this.value,
    this.min = 0,
    this.max = 999,
    this.step = 1,
    this.disabled = false,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final canDec = !disabled && value > min;
    final canInc = !disabled && value < max;
    final display = value % 1 == 0 ? value.toInt().toString() : value.toStringAsFixed(1);
    final div = Container(width: 0.7, height: 18, color: isDark ? Colors.white.withOpacity(0.10) : tokens.borderSubtle);

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: isDark ? Colors.white.withOpacity(0.12) : tokens.borderSubtle, width: 0.75),
        boxShadow: [
          BoxShadow(color: tokens.shadowColor.withOpacity(isDark ? 0.30 : 0.06), blurRadius: 12, offset: const Offset(0, 3)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _stepBtn(tokens, Icons.remove_rounded, canDec, () => onChanged((value - step).clamp(min, max))),
          div,
          Container(
            constraints: const BoxConstraints(minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            child: Text(
              display,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          div,
          _stepBtn(tokens, Icons.add_rounded, canInc, () => onChanged((value + step).clamp(min, max))),
        ],
      ),
    );
  }

  Widget _stepBtn(DeepUiTokens tokens, IconData icon, bool enabled, VoidCallback onTap) {
    return TvFocusable(
      scaleMultiplier: 1.05,
      borderRadius: BorderRadius.circular(999),
      showFocusBorder: false,
      onTap: enabled ? onTap : null,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 32,
        height: 32,
        decoration: BoxDecoration(color: focused ? tokens.accentSoft : Colors.transparent, shape: BoxShape.circle),
        child: Icon(icon, size: 16, color: enabled ? (focused ? tokens.accent : tokens.textPrimary) : tokens.textMuted.withOpacity(0.35)),
      ),
    );
  }
}

/// 通用星级评分 `Rate`（柔光星芒 + 胶囊分值徽章）
class DslKitRate extends StatelessWidget {
  final double value;
  final int max;
  final bool readonly;
  final bool showScore;
  final ValueChanged<double>? onChanged;

  const DslKitRate({
    super.key,
    required this.value,
    this.max = 5,
    this.readonly = false,
    this.showScore = true,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final starColor = Theme.of(context).colorScheme.tertiary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= max; i++)
          TvFocusable(
            scaleMultiplier: readonly ? 1.0 : 1.15,
            borderRadius: BorderRadius.circular(999),
            showFocusBorder: false,
            onTap: readonly ? null : () => onChanged?.call(i.toDouble()),
            builder: (_, focused) {
              final lit = value >= i - 0.5;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                child: Icon(
                  value >= i ? Icons.star_rounded : (lit ? Icons.star_half_rounded : Icons.star_outline_rounded),
                  size: 22,
                  color: (lit || focused) ? starColor : tokens.textMuted.withOpacity(0.4),
                  shadows: lit ? [Shadow(color: starColor.withOpacity(0.42), blurRadius: 10)] : null,
                ),
              );
            },
          ),
        if (showScore) ...[
          const SizedBox(width: 9),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
            decoration: BoxDecoration(
              color: starColor.withOpacity(0.14),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: starColor.withOpacity(0.28), width: 0.6),
            ),
            child: Text(
              value.toStringAsFixed(1),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: starColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
