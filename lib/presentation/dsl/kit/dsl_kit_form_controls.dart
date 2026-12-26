import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';
export 'dsl_kit_form_inputs.dart';

typedef DslKitOption = ({String value, String label, String desc});

List<DslKitOption> parseDslKitOptions(dynamic raw) {
  if (raw is! List) return const [];
  return raw.map((e) {
    if (e is Map) {
      final v = '${e['value'] ?? e['id'] ?? e['label'] ?? ''}'.trim();
      final l = '${e['label'] ?? e['title'] ?? v}'.trim();
      final d = '${e['description'] ?? e['desc'] ?? ''}'.trim();
      return (value: v, label: l, desc: d);
    }
    final t = '$e'.trim();
    return (value: t, label: t, desc: '');
  }).where((o) => o.value.isNotEmpty).toList(growable: false);
}

BoxDecoration _craftSurface(
  DeepUiTokens tokens, {
  required bool active,
  required bool focused,
  required double radius,
  bool elevated = true,
}) {
  final isDark = tokens.brightness == Brightness.dark;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    gradient: active
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tokens.accent.withOpacity(isDark ? 0.22 : 0.14),
              tokens.accent.withOpacity(isDark ? 0.08 : 0.04),
            ],
          )
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              tokens.surfaceElevated.withOpacity(isDark ? 0.92 : 0.98),
              tokens.surfaceSubtle.withOpacity(isDark ? 0.72 : 0.65),
            ],
          ),
    border: Border.all(
      color: focused
          ? tokens.accent
          : (active
              ? tokens.accent.withOpacity(0.62)
              : (isDark ? Colors.white.withOpacity(0.11) : tokens.borderSubtle)),
      width: focused ? 1.8 : (active ? 1.1 : 0.75),
    ),
    boxShadow: elevated
        ? [
            if (active || focused)
              BoxShadow(
                color: tokens.accent.withOpacity(isDark ? 0.24 : 0.14),
                blurRadius: 16,
                spreadRadius: -2,
                offset: const Offset(0, 5),
              )
            else
              BoxShadow(
                color: tokens.shadowColor.withOpacity(isDark ? 0.28 : 0.06),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
          ]
        : null,
  );
}

/// 通用单选组 `Radio`（支持 `default` / `pill` / `card` 三种高定质感变体，全端 TV 可寻焦）
class DslKitRadioGroup extends StatelessWidget {
  final List<DslKitOption> options;
  final String value;
  final String variant;
  final bool disabled;
  final void Function(String value, String label) onChanged;

  const DslKitRadioGroup({
    super.key,
    required this.options,
    required this.value,
    this.variant = 'default',
    this.disabled = false,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isCard = variant == 'card';
    final isPill = variant == 'pill';
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final opt in options)
          _buildItem(tokens, opt, opt.value == value, isCard, isPill),
      ],
    );
  }

  Widget _buildItem(DeepUiTokens tokens, DslKitOption opt, bool selected, bool isCard, bool isPill) {
    final radius = isPill ? 999.0 : (isCard ? tokens.radiusLg : tokens.radiusMd);
    return TvFocusable(
      scaleMultiplier: 1.025,
      borderRadius: BorderRadius.circular(radius),
      showFocusBorder: false,
      onTap: disabled ? null : () => onChanged(opt.value, opt.label),
      builder: (_, focused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: isCard ? 16 : (isPill ? 16 : 10),
            vertical: isCard ? 13 : 8.5,
          ),
          decoration: (isCard || isPill || focused)
              ? _craftSurface(tokens, active: selected, focused: focused, radius: radius, elevated: isCard || selected)
              : null,
          child: Opacity(
            opacity: disabled ? 0.45 : 1.0,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isPill) ...[
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? tokens.accent : Colors.transparent,
                      border: Border.all(
                        color: selected ? tokens.accent : tokens.textMuted.withOpacity(0.65),
                        width: 1.5,
                      ),
                      boxShadow: selected
                          ? [BoxShadow(color: tokens.accent.withOpacity(0.35), blurRadius: 8)]
                          : null,
                    ),
                    alignment: Alignment.center,
                    child: AnimatedScale(
                      scale: selected ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 160),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        opt.label,
                        style: TextStyle(
                          fontSize: 13.5,
                          letterSpacing: -0.1,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? tokens.accent : tokens.textPrimary,
                        ),
                      ),
                      if (isCard && opt.desc.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2.5),
                          child: Text(opt.desc, style: TextStyle(fontSize: 11.5, color: tokens.textMuted)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 通用多选组 `Checkbox`（支持 `default` / `chip` / `card` 高定质感变体）
class DslKitCheckboxGroup extends StatelessWidget {
  final List<DslKitOption> options;
  final List<String> values;
  final String variant;
  final bool disabled;
  final void Function(List<String> nextValues, String toggled) onChanged;

  const DslKitCheckboxGroup({
    super.key,
    required this.options,
    required this.values,
    this.variant = 'default',
    this.disabled = false,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final selectedSet = values.toSet();
    final isChip = variant == 'chip';
    final isCard = variant == 'card';
    final radius = isChip ? 999.0 : (isCard ? tokens.radiusLg : tokens.radiusMd);
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final opt in options)
          Builder(builder: (_) {
            final checked = selectedSet.contains(opt.value);
            return TvFocusable(
              scaleMultiplier: 1.025,
              borderRadius: BorderRadius.circular(radius),
              showFocusBorder: false,
              onTap: disabled
                  ? null
                  : () {
                      final next = List<String>.from(values);
                      if (checked) {
                        next.remove(opt.value);
                      } else {
                        next.add(opt.value);
                      }
                      onChanged(next, opt.value);
                    },
              builder: (_, focused) {
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: EdgeInsets.symmetric(
                    horizontal: isCard ? 16 : (isChip ? 14 : 10),
                    vertical: isCard ? 12 : 8,
                  ),
                  decoration: (isCard || isChip || focused)
                      ? _craftSurface(tokens, active: checked, focused: focused, radius: radius, elevated: isCard || checked)
                      : null,
                  child: Opacity(
                    opacity: disabled ? 0.45 : 1.0,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 17,
                          height: 17,
                          decoration: BoxDecoration(
                            color: checked ? tokens.accent : Colors.transparent,
                            borderRadius: BorderRadius.circular(isChip ? 999 : 5),
                            border: Border.all(
                              color: checked ? tokens.accent : tokens.textMuted.withOpacity(0.65),
                              width: 1.4,
                            ),
                            boxShadow: checked
                                ? [BoxShadow(color: tokens.accent.withOpacity(0.32), blurRadius: 8)]
                                : null,
                          ),
                          child: checked
                              ? const Icon(Icons.check_rounded, size: 12, color: Colors.white)
                              : null,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          opt.label,
                          style: TextStyle(
                            fontSize: 13,
                            letterSpacing: -0.1,
                            fontWeight: checked ? FontWeight.w600 : FontWeight.w500,
                            color: checked ? tokens.accent : tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          }),
      ],
    );
  }
}
