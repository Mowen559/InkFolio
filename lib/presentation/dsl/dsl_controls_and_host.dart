import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../components/tv_focusable_card.dart';
export 'deep_app_host_page.dart';
export 'dsl_modern_search_box.dart';

/// 精致高定胶囊筛选条（对齐客户端 FilterBar 深浅双色板与 0.8px 极细描边，支持 TV 遥控器横向跟焦）
class DslModernFilterStrip extends StatelessWidget {
  final List<Map<dynamic, dynamic>> options;
  final String activeValue;
  final String variant;
  final void Function(String val, dynamic label) onSelect;

  const DslModernFilterStrip({
    super.key,
    required this.options,
    required this.activeValue,
    required this.variant,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: options.map((opt) {
          final val = opt['value']?.toString() ?? '';
          final label = opt['label']?.toString() ?? val;
          final active = val == activeValue;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TvFocusable(
              scaleMultiplier: isTv ? 1.07 : 1.04,
              borderRadius: BorderRadius.circular(20),
              onTap: () => onSelect(val, opt['label']),
              builder: (_, isFocused) {
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: EdgeInsets.symmetric(horizontal: isTv ? 18 : 15, vertical: isTv ? 8 : 6.5),
                  decoration: BoxDecoration(
                    gradient: active
                        ? LinearGradient(
                            colors: [theme.colorScheme.primary, theme.colorScheme.primary.withOpacity(0.86)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : null,
                    color: active
                        ? null
                        : (isFocused
                            ? theme.colorScheme.primary.withOpacity(isDark ? 0.24 : 0.12)
                            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isFocused
                          ? (active ? Colors.white : theme.colorScheme.primary)
                          : (active ? Colors.transparent : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))),
                      width: isFocused ? 1.8 : 0.8,
                    ),
                    boxShadow: (active || isFocused)
                        ? [
                            BoxShadow(
                              color: theme.colorScheme.primary.withOpacity(isFocused ? 0.36 : 0.22),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: isTv ? 13.5 : 12.5,
                      fontWeight: (active || isFocused) ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? Colors.white
                          : (isFocused
                              ? (isDark ? Colors.white : theme.colorScheme.primary)
                              : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155))),
                    ),
                  ),
                );
              },
            ),
          );
        }).toList(),
      ),
    );
  }
}
