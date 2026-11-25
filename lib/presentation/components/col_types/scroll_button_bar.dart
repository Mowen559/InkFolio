import 'dart:ui' as ui;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';
import 'action_button_group.dart';

class _PillStyle {
  final Color bgColor;
  final Color borderColor;
  final Color textColor;
  final List<BoxShadow>? shadows;
  final bool isSelected;
  final bool isTagOnly;
  final bool isSortBtn;
  final bool hasOriginalCheck;
  final String rawTitle;

  const _PillStyle({
    required this.bgColor,
    required this.borderColor,
    required this.textColor,
    required this.shadows,
    required this.isSelected,
    required this.isTagOnly,
    required this.isSortBtn,
    required this.hasOriginalCheck,
    required this.rawTitle,
  });
}

/// 横向平滑滚动分类/线路胶囊栏（支持鼠标滚轮横滑、拖拽与 CJK 字体 Fallback）
class ScrollButtonBar extends StatefulWidget {
  final List<RuleItem> group;
  final void Function(RuleItem item) onItemTap;

  const ScrollButtonBar({super.key, required this.group, required this.onItemTap});

  @override
  State<ScrollButtonBar> createState() => _ScrollButtonBarState();
}

class _ScrollButtonBarState extends State<ScrollButtonBar> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ScrollController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  _PillStyle _resolvePillStyle(ThemeData theme, RuleItem it) {
    final isDark = theme.brightness == Brightness.dark;
    final rawTitle = HikerRichText.getPlainText(it.title).trim();
    final hasOriginalCheck = it.title.contains('✓') || it.title.contains('✔');
    final isTagOnly = (rawTitle == '线路' || rawTitle == '选集') && (it.url == null || it.url == 'hiker://empty');

    final customBg = HikerRichText.parseColor((it.extra['backgroundColor'] ?? it.extra['bgColor'])?.toString());
    final customTextColor = HikerRichText.parseColor((it.extra['textColor'] ?? it.extra['color'])?.toString());

    final int? bgArgb = customBg?.value;
    final isGreenActive = bgArgb != null &&
        (bgArgb == 0xFF4CAF50 ||
            bgArgb == 0xFF22D59C ||
            bgArgb == 0xFF00C853 ||
            bgArgb == 0xFF43A047 ||
            (customBg!.green > 140 && customBg.red < 110 && customBg.blue < 130));

    final isSelected = !isTagOnly &&
        (it.extra['isSelected'] == true ||
            hasOriginalCheck ||
            isGreenActive ||
            (customBg == null && HikerRichText.isHighlighted(it.title)));

    final Color btnBgColor;
    final Color borderColor;
    final Color textColor;
    List<BoxShadow>? shadows;

    if (isTagOnly) {
      btnBgColor = theme.colorScheme.primary.withOpacity(isDark ? 0.20 : 0.10);
      borderColor = theme.colorScheme.primary.withOpacity(isDark ? 0.40 : 0.25);
      textColor = theme.colorScheme.primary;
    } else if (isSelected) {
      btnBgColor = (customBg != null && bgArgb != 0xFFE91E63) ? customBg : theme.colorScheme.primary;
      borderColor = btnBgColor;
      textColor = customTextColor ??
          ActionButtonGroup.getContrastingTextColor(
            backgroundColor: btnBgColor,
            isDark: isDark,
            preferredDarkText: const Color(0xFF0F172A),
            preferredLightText: Colors.white,
          );
      shadows = [
        BoxShadow(color: btnBgColor.withOpacity(isDark ? 0.40 : 0.28), blurRadius: 8, offset: const Offset(0, 2)),
      ];
    } else if (customBg != null && customBg.computeLuminance() <= 0.85) {
      btnBgColor = customBg.withOpacity(isDark ? 0.22 : 0.12);
      borderColor = customBg.withOpacity(isDark ? 0.45 : 0.35);
      textColor = customTextColor ??
          (isDark
              ? Colors.white.withOpacity(0.9)
              : (customBg.computeLuminance() < 0.4 ? customBg : const Color(0xFF334155)));
    } else {
      btnBgColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
      borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
      textColor = customTextColor ?? (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));
    }

    return _PillStyle(
      bgColor: btnBgColor,
      borderColor: borderColor,
      textColor: textColor,
      shadows: shadows,
      isSelected: isSelected,
      isTagOnly: isTagOnly,
      isSortBtn: rawTitle.contains('正序') || rawTitle.contains('倒序'),
      hasOriginalCheck: hasOriginalCheck,
      rawTitle: rawTitle,
    );
  }

  Widget _buildPillItem(ThemeData theme, RuleItem it) {
    final s = _resolvePillStyle(theme, it);
    final leadingIcon = s.isTagOnly
        ? (s.rawTitle == '线路' ? Icons.alt_route_rounded : Icons.view_list_rounded)
        : (s.isSortBtn ? Icons.sort_rounded : (s.hasOriginalCheck ? Icons.check_rounded : null));

    return TvFocusable(
      onTap: s.isTagOnly ? () {} : () => widget.onItemTap(it),
      borderRadius: BorderRadius.circular(20),
      scaleMultiplier: s.isTagOnly ? 1.0 : 1.05,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: s.bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: s.borderColor, width: s.isSelected ? 1.5 : 0.8),
          boxShadow: s.shadows,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingIcon != null) ...[
              Icon(leadingIcon, size: 14, color: s.textColor),
              const SizedBox(width: 4),
            ],
            Text(
              s.rawTitle.replaceAll(RegExp(r'^[✓✔]\s*'), ''),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: (s.isSelected || s.isTagOnly) ? FontWeight.bold : FontWeight.w500,
                color: s.textColor,
                fontFamilyFallback: const [
                  'Microsoft YaHei',
                  'PingFang SC',
                  'Segoe UI Symbol',
                  'Segoe UI Emoji',
                  'Noto Sans CJK SC',
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      height: 40,
      child: Listener(
        onPointerSignal: (pointerSignal) {
          if (pointerSignal is PointerScrollEvent && pointerSignal.scrollDelta.dy != 0 && _controller.hasClients) {
            final target = (_controller.offset + pointerSignal.scrollDelta.dy)
                .clamp(0.0, _controller.position.maxScrollExtent);
            _controller.jumpTo(target);
          }
        },
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: {
              ui.PointerDeviceKind.touch,
              ui.PointerDeviceKind.mouse,
              ui.PointerDeviceKind.trackpad,
              ui.PointerDeviceKind.stylus,
            },
          ),
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: widget.group.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) => _buildPillItem(theme, widget.group[idx]),
          ),
        ),
      ),
    );
  }
}
